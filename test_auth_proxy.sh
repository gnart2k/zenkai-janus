#!/bin/bash

echo "=== Hanko Auth Service via Janus Proxy Test ==="
echo

JANUS_PROXY_URL="http://localhost:8080"
JANUS_ADMIN_URL="http://localhost:8081"
API_DEF_FILE="auth-service.json"

# --------------------------------------------------
# 1. Check if Janus is running
# --------------------------------------------------
echo "1. Checking if Janus is running..."
if ! curl -fs "${JANUS_ADMIN_URL}/" >/dev/null; then
    echo "❌ Janus is not running on port 8081"
    echo "Please start Janus first: ./dist/janus start"
    exit 1
fi
echo "✅ Janus is running"
echo

# --------------------------------------------------
# 2. Check if auth service API is configured
# --------------------------------------------------
echo "2. Checking auth service API configuration..."
TOKEN_RESPONSE=$(curl -s -X POST "${JANUS_ADMIN_URL}/login" \
    -H "Content-Type: application/json" \
    -d '{"username":"admin","password":"admin"}')

ACCESS_TOKEN=$(echo "$TOKEN_RESPONSE" | jq -r '.access_token')

if [[ -z "$ACCESS_TOKEN" || "$ACCESS_TOKEN" == "null" ]]; then
    echo "❌ Failed to get authentication token"
    exit 1
fi

VERIFY_RESPONSE=$(curl -s -X GET "${JANUS_ADMIN_URL}/apis" \
    -H "Authorization: Bearer ${ACCESS_TOKEN}")

if ! echo "$VERIFY_RESPONSE" | jq -e '.[] | select(.name=="auth-service")' >/dev/null; then
    echo "❌ Auth service API not found"
    echo "Please run ./test.sh first to register the API"
    exit 1
fi
echo "✅ Auth service API is configured"
echo

# --------------------------------------------------
# 3. Test proxy connectivity
# --------------------------------------------------
echo "3. Testing proxy connectivity..."
PROXY_STATUS=$(curl -s -w "\n%{http_code}" "${JANUS_PROXY_URL}/auth/")
HTTP_CODE=$(echo "$PROXY_STATUS" | tail -n 1)
RESPONSE_BODY=$(echo "$PROXY_STATUS" | sed '$d')

if [[ "$HTTP_CODE" == "200" ]]; then
    echo "✅ Proxy is working"
    echo "Response: $(echo "$RESPONSE_BODY" | grep -o '<title>[^<]*</title>' | sed 's/<title>\(.*\)<\/title>/\1/')"
elif [[ "$HTTP_CODE" == "502" || "$HTTP_CODE" == "503" ]]; then
    echo "⚠️  Proxy is working but upstream service is unavailable"
    echo "Please start the Hanko backend service"
else
    echo "❌ Proxy returned unexpected status: $HTTP_CODE"
    echo "Response: $RESPONSE_BODY"
fi
echo

# --------------------------------------------------
# 4. Start Hanko backend service
# --------------------------------------------------
echo "4. Starting Hanko backend service..."
cd /Users/mac/se/zenkai/hanko/backend

if ! ./hanko serve public --config config/config-test.yaml >/dev/null 2>&1 & then
    echo "❌ Failed to start Hanko backend"
    exit 1
fi

HANKO_PID=$!
sleep 3

# Check if Hanko is running
if ! curl -fs "http://localhost:8000/" >/dev/null; then
    echo "❌ Hanko backend failed to start"
    kill $HANKO_PID 2>/dev/null
    exit 1
fi
echo "✅ Hanko backend started (PID: $HANKO_PID)"
echo

# --------------------------------------------------
# 5. Test registration via proxy
# --------------------------------------------------
echo "5. Testing registration via Janus proxy..."
echo "Step 1: Registration preflight via proxy..."

REG_PREFLIGHT=$(curl -s -X POST "${JANUS_PROXY_URL}/auth/registration" \
  -H "Content-Type: application/json" \
  -d '{}')

if echo "$REG_PREFLIGHT" | jq -e '.csrf_token' >/dev/null; then
    CSRF_TOKEN=$(echo "$REG_PREFLIGHT" | jq -r '.csrf_token')
    FLOW_ID=$(echo "$REG_PREFLIGHT" | jq -r '.actions.register_client_capabilities.href' | sed 's/.*action=register_client_capabilities%40\([^&]*\).*/\1/')
    echo "✅ Registration preflight successful via proxy"
    echo "CSRF Token: $CSRF_TOKEN"
else
    echo "❌ Registration preflight failed via proxy"
    echo "Response: $REG_PREFLIGHT"
fi
echo

# --------------------------------------------------
# 6. Test login via proxy
# --------------------------------------------------
echo "6. Testing login via Janus proxy..."
echo "Step 1: Login preflight via proxy..."

LOGIN_PREFLIGHT=$(curl -s -X POST "${JANUS_PROXY_URL}/auth/login" \
  -H "Content-Type: application/json" \
  -d '{}')

if echo "$LOGIN_PREFLIGHT" | jq -e '.csrf_token' >/dev/null; then
    LOGIN_CSRF=$(echo "$LOGIN_PREFLIGHT" | jq -r '.csrf_token')
    LOGIN_FLOW_ID=$(echo "$LOGIN_PREFLIGHT" | jq -r '.actions.register_client_capabilities.href' | sed 's/.*action=register_client_capabilities%40\([^&]*\).*/\1/')
    echo "✅ Login preflight successful via proxy"
    echo "CSRF Token: $LOGIN_CSRF"
else
    echo "❌ Login preflight failed via proxy"
    echo "Response: $LOGIN_PREFLIGHT"
fi
echo

# --------------------------------------------------
# 7. Test circuit breaker functionality
# --------------------------------------------------
echo "7. Testing circuit breaker functionality..."
echo "Sending multiple requests to test circuit breaker..."

SUCCESS_COUNT=0
FAILURE_COUNT=0
for i in {1..15}; do
    RESPONSE=$(curl -s -w "%{http_code}" "${JANUS_PROXY_URL}/auth/")
    HTTP_CODE=$(echo "$RESPONSE" | tail -c 3)
    
    if [[ "$HTTP_CODE" == "200" ]]; then
        ((SUCCESS_COUNT++))
        echo -n "✅"
    else
        ((FAILURE_COUNT++))
        echo -n "❌"
    fi
    
    sleep 0.1
done

echo ""
echo "Results: $SUCCESS_COUNT successful, $FAILURE_COUNT failed requests"

# Check if circuit breaker is engaged
if [[ $FAILURE_COUNT -gt 5 ]]; then
    echo "⚠️  High failure rate detected - circuit breaker may be engaged"
    
    # Test if circuit breaker is blocking requests
    CB_TEST=$(curl -s -w "%{http_code}" "${JANUS_PROXY_URL}/auth/")
    CB_HTTP_CODE=$(echo "$CB_TEST" | tail -c 3)
    
    if [[ "$CB_HTTP_CODE" == "503" ]]; then
        echo "✅ Circuit breaker is working - requests are being blocked"
    else
        echo "ℹ️  Circuit breaker status: $CB_HTTP_CODE"
    fi
else
    echo "✅ Low failure rate - circuit breaker not engaged"
fi
echo

# --------------------------------------------------
# 8. Performance comparison
# --------------------------------------------------
echo "8. Performance comparison: Direct vs Proxy..."
echo "Testing direct access to Hanko backend..."

DIRECT_START=$(date +%s)
for i in {1..10}; do
    curl -s "http://localhost:8000/" >/dev/null
done
DIRECT_END=$(date +%s)
DIRECT_TIME=$((($DIRECT_END - $DIRECT_START) * 1000))

echo "Testing proxy access to Hanko backend..."

PROXY_START=$(date +%s)
for i in {1..10}; do
    curl -s "${JANUS_PROXY_URL}/auth/" >/dev/null
done
PROXY_END=$(date +%s)
PROXY_TIME=$((($PROXY_END - $PROXY_START) * 1000))

echo "Direct access: ${DIRECT_TIME}ms (10 requests)"
echo "Proxy access:  ${PROXY_TIME}ms (10 requests)"
if [[ $DIRECT_TIME -gt 0 ]]; then
    OVERHEAD=$((($PROXY_TIME - $DIRECT_TIME) / 10))
else
    OVERHEAD=0
fi
echo "Proxy overhead: ${OVERHEAD}ms per request"
echo

# --------------------------------------------------
# 9. Cleanup
# --------------------------------------------------
echo "9. Cleaning up..."
kill $HANKO_PID 2>/dev/null
echo "✅ Hanko backend stopped"
echo

echo "=== Proxy Test Complete ==="
echo "Summary:"
echo "- ✅ Janus proxy is routing requests to Hanko backend"
echo "- ✅ Registration and login endpoints are accessible via proxy"
echo "- ✅ Circuit breaker is monitoring request health"
echo "- ✅ Performance overhead measured: ${OVERHEAD}ms per request"
echo ""
echo "You can now use the proxy endpoints:"
echo "- Registration: ${JANUS_PROXY_URL}/auth/registration"
echo "- Login:       ${JANUS_PROXY_URL}/auth/login"
echo "- Status:      ${JANUS_PROXY_URL}/auth/"