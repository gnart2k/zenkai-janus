#!/bin/bash
set -euo pipefail

echo "=== Janus Auth Service with Circuit Breaker Test ==="
echo

JANUS_ADMIN_URL="http://localhost:8081"
JANUS_PROXY_URL="http://localhost:8080"
API_DEF_FILE="auth-service.json"

# --------------------------------------------------
# 1. Check if Janus is running
# --------------------------------------------------
echo "1. Checking if Janus is running..."
if ! curl -fs "${JANUS_ADMIN_URL}/" >/dev/null; then
    echo "❌ Janus is not running on port 8081"
    exit 1
fi
echo "✅ Janus is running"
echo

# --------------------------------------------------
# 2. Get admin authentication token
# --------------------------------------------------
echo "2. Getting authentication token..."
TOKEN_RESPONSE=$(curl -s -X POST "${JANUS_ADMIN_URL}/login" \
    -H "Content-Type: application/json" \
    -d '{"username":"admin","password":"admin"}')

ACCESS_TOKEN=$(echo "$TOKEN_RESPONSE" | jq -r '.access_token')

if [[ -z "$ACCESS_TOKEN" || "$ACCESS_TOKEN" == "null" ]]; then
    echo "❌ Failed to get authentication token"
    echo "Response: $TOKEN_RESPONSE"
    exit 1
fi

echo "✅ Got authentication token"
echo

# --------------------------------------------------
# 3. Add auth-service API definition
# --------------------------------------------------
echo "3. Adding auth-service API with circuit breaker..."

API_RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "${JANUS_ADMIN_URL}/apis" \
    -H "Authorization: Bearer ${ACCESS_TOKEN}" \
    -H "Content-Type: application/json" \
    -d @"${API_DEF_FILE}")

HTTP_CODE=$(echo "$API_RESPONSE" | tail -n 1)
RESPONSE_BODY=$(echo "$API_RESPONSE" | sed '$d')

if [[ "$HTTP_CODE" == "200" || "$HTTP_CODE" == "201" ]]; then
    echo "✅ Auth service API added successfully"
    [[ -n "$RESPONSE_BODY" ]] && echo "Response: $RESPONSE_BODY"
else
    echo "❌ Failed to add auth service API"
    echo "HTTP Code: $HTTP_CODE"
    echo "Response: $RESPONSE_BODY"
    # exit 1
fi
echo

# --------------------------------------------------
# 4. Verify API configuration
# --------------------------------------------------
echo "4. Verifying API configuration..."
echo "token: $ACCESS_TOKEN"
VERIFY_RESPONSE=$(curl -s -X GET "${JANUS_ADMIN_URL}/apis" \
    -H "Authorization: Bearer ${ACCESS_TOKEN}")

if echo "$VERIFY_RESPONSE" | jq -e '.[] | select(.name=="auth-service")' >/dev/null; then
    echo "✅ Auth service API is configured"
    echo
    echo "$VERIFY_RESPONSE" | jq '.[] | select(.name=="auth-service")'
else
    echo "❌ Auth service API not found"
    exit 1
fi
echo

# --------------------------------------------------
# 5. Test proxy routing
# --------------------------------------------------
echo "5. Testing proxy endpoint..."
echo "Requesting: ${JANUS_PROXY_URL}/auth/"

PROXY_RESPONSE=$(curl -s -w "\n%{http_code}" "${JANUS_PROXY_URL}/auth/")
PROXY_HTTP_CODE=$(echo "$PROXY_RESPONSE" | tail -n 1)
PROXY_BODY=$(echo "$PROXY_RESPONSE" | sed '$d')

echo "HTTP Code: $PROXY_HTTP_CODE"
[[ -n "$PROXY_BODY" ]] && echo "Response: $PROXY_BODY"

case "$PROXY_HTTP_CODE" in
    200)
        echo "✅ Proxy is working and upstream service is responding"
        ;;
    502|503)
        echo "⚠️  Proxy is working but upstream service is unavailable"
        ;;
    *)
        echo "ℹ️  Proxy returned status: $PROXY_HTTP_CODE"
        ;;
esac

echo
echo "=== Test Complete ==="
