#!/bin/bash
# Builds Notch Prompter and installs it to ~/Applications (shows up in Spotlight and Launchpad). No admin needed.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
mkdir -p "$HOME/Applications"
pkill -x NotchPrompter 2>/dev/null || true; sleep 0.5
rm -rf "$HOME/Applications/Notch Prompter.app"
cp -R "build/Notch Prompter.app" "$HOME/Applications/"
echo "Installed to ~/Applications/Notch Prompter.app"
[[ "${1:-}" == "--open" ]] && open "$HOME/Applications/Notch Prompter.app"
exit 0
