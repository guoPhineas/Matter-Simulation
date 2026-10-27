#!/bin/sh
set -eu

CONFIG_PATH="${MATTER_DEVICE_CONFIG:-/etc/matter-device/config.json}"
STATE_PATH="${MATTER_DEVICE_STATE:-/var/lib/matter-device/state.json}"
exec python3 /opt/matter-device-agent/matter-device-agent.py \
  --config "$CONFIG_PATH" \
  --state "$STATE_PATH"
