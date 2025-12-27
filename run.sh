#!/bin/bash

# Janus API Gateway Runner
# This script builds and runs the Janus API Gateway

set -e

echo "🚀 Building and starting Janus API Gateway..."

# Check if Go is installed
if ! command -v go &> /dev/null; then
    echo "❌ Go is not installed. Please install Go 1.15 or later."
    exit 1
fi

# Create dist directory if it doesn't exist
mkdir -p dist

# Build the binary
echo "📦 Building Janus binary..."
CGO_ENABLED=0 go build -ldflags="-s -w" -o "dist/janus"

# Check if build was successful
if [ ! -f "dist/janus" ]; then
    echo "❌ Build failed. Binary not found."
    exit 1
fi

echo "✅ Build successful!"
echo "🎯 Starting Janus API Gateway..."

# Run Janus with default configuration
# You can pass additional arguments to Janus, e.g.:
# ./run.sh --config janus.toml
./dist/janus "$@"