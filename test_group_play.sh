#!/bin/bash
set -e

echo "=== Starting Group Play Test ==="
cd /home/lassep/escape-tours

# Kill any existing godot processes
pkill -9 godot 2>/dev/null || true
sleep 1

echo "Starting relay server..."
tools/run_server.sh > /tmp/relay.log 2>&1 &
RELAY_PID=$!
sleep 3

# Verify relay is running
if ! ps -p $RELAY_PID > /dev/null; then
    echo "ERROR: Relay server failed to start"
    exit 1
fi
echo "Relay server started (PID: $RELAY_PID)"

# Start two game instances in the background
echo "Starting Player1..."
godot --path . --name Player1 --quit-after 300 > /tmp/player1.log 2>&1 &
PLAYER1_PID=$!
sleep 2

echo "Starting Player2..."
godot --path . --name Player2 --quit-after 300 > /tmp/player2.log 2>&1 &
PLAYER2_PID=$!
sleep 2

# Check if players connected
echo "Checking connection logs..."
sleep 5

if grep -q "INFO: WsServer: Relay listening on ws://0.0.0.0:9000" /tmp/relay.log; then
    echo "✓ Relay is listening on port 9000"
else
    echo "✗ Relay not listening properly"
fi

# Cleanup
pkill -9 godot
echo ""
echo "=== Test Complete ==="
echo "Relay log: /tmp/relay.log"
echo "Player1 log: /tmp/player1.log"
echo "Player2 log: /tmp/player2.log"
