#!/usr/bin/env bash
# CAPE sandbox lab - full setup. Run inside the cape-lab VM, in tmux:
#   sudo bash setup.sh
# If it stops, fix the problem shown and run it again: finished parts are skipped.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo."; exit 1; }
cd "$(dirname "$(readlink -f "$0")")"

echo "##### Part 1 of 2: CAPE #####"
bash scripts/setup-host.sh

echo "##### Part 2 of 2: Windows guest #####"
if virsh snapshot-info cuckoo1 clean >/dev/null 2>&1; then
  echo "The guest is already installed, skipping."
  bash scripts/setup-network.sh
else
  bash scripts/setup-guest.sh
fi

if [[ $(systemctl is-active cape) == active ]]; then
  echo
  echo "Setup complete. Open the CAPE web interface: Web Preview, port 8080."
else
  echo "CAPE is not running. Check: sudo journalctl -u cape -n 40"; exit 1
fi
