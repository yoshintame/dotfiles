#!/usr/bin/env bash
set -euo pipefail
KEY_DIR="$HOME/.config/sops/age"
KEY_FILE="$KEY_DIR/keys.txt"
if [ -f "$KEY_FILE" ]; then
    echo "Age key already exists at $KEY_FILE, skipping."
else
    mkdir -p "$KEY_DIR"
    tmp="$(mktemp "$KEY_DIR/keys.XXXXXX")"
    trap 'rm -f "$tmp"' EXIT
    /opt/homebrew/bin/op read 'op://Private/sops-age-key/private key' > "$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$KEY_FILE"
    echo "Age key restored to $KEY_FILE"
fi
