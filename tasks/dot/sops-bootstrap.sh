#!/usr/bin/env bash
set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
    echo "dot:sops-bootstrap is darwin-only — skipping on $(uname -s)"
    exit 0
fi

PLIST="$HOME/Library/LaunchAgents/org.nix-community.home.sops-nix.plist"
LABEL="org.nix-community.home.sops-nix"

if [ ! -f "$HOME/.config/sops/age/keys.txt" ] || [ ! -f "$PLIST" ]; then
    echo "dot:sops-bootstrap: no age key or sops-nix plist yet — skipping"
    exit 0
fi

# Bootout silently if loaded (returns 3 if not loaded — that is fine and expected on first install).
launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true

# Bootstrap with explicit plist path. First call after a fresh switch sometimes fails with
# `Bootstrap failed: 5: Input/output error` due to sops-nix#910 — the bootout above clears
# the half-loaded state so this call succeeds.
launchctl bootstrap "gui/$UID" "$PLIST"

# RunAtLoad fires automatically on bootstrap but kickstart is a defensive nudge in case
# launchd debounced it (e.g. when plist hash matched a previously-loaded version).
launchctl kickstart -k "gui/$UID/$LABEL"
sleep 1

for _ in $(seq 1 60); do
    state="$(launchctl print "gui/$UID/$LABEL" 2>/dev/null || true)"
    if printf '%s' "$state" | grep -q 'state = not running'; then
        if printf '%s' "$state" | grep -q 'last exit code = 0'; then
            echo "sops-nix decrypted secrets under ~/.config/sops-nix/secrets/."
            exit 0
        fi
        echo "!! sops-nix agent exited with an error — see: launchctl print gui/$UID/$LABEL"
        exit 1
    fi
    sleep 0.5
done
echo "!! sops-nix agent still running after 30s — check: launchctl print gui/$UID/$LABEL"
exit 1
