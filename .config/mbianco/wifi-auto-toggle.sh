#!/usr/bin/env bash
set -euo pipefail

# Turn Wi-Fi (en0) off when wired Ethernet (en7/en8) has an IPv4 address,
# and turn Wi-Fi back on when Ethernet disconnects.

WIFI_DEV="en0"
ETH_DEVS=(en7 en8)
STATE_FILE="/tmp/wifi-auto-toggle.state"

eth_connected=0
for dev in "${ETH_DEVS[@]}"; do
  ip=$(/usr/sbin/ipconfig getifaddr "$dev" 2>/dev/null || true)
  if [[ -n "$ip" && "$ip" != 169.254.* ]]; then
    eth_connected=1
    break
  fi
done

prev_eth=""
if [[ -f "$STATE_FILE" ]]; then
  prev_eth=$(<"$STATE_FILE")
fi

if [[ "$eth_connected" == "$prev_eth" ]]; then
  exit 0
fi

wifi_state=$(/usr/sbin/networksetup -getairportpower "$WIFI_DEV")

if (( eth_connected == 1 )); then
  if [[ "$wifi_state" == *"On" ]]; then
    /usr/sbin/networksetup -setairportpower "$WIFI_DEV" off
  fi
elif [[ "$prev_eth" == "1" ]]; then
  if [[ "$wifi_state" == *"Off" ]]; then
    /usr/sbin/networksetup -setairportpower "$WIFI_DEV" on
  fi
fi

printf '%d\n' "$eth_connected" > "$STATE_FILE"
