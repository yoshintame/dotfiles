#!/usr/bin/env bash
set -euo pipefail
case "$usage_tool" in
  hs)
    rel=.hammerspoon
    sub=
    agent="gui/$(id -u)/org.nix-community.home.hammerspoon"
    build() { :; }
    precheck() { launchctl print "$agent" >/dev/null 2>&1 || { echo "no launchd agent $agent, run: dot rebuild" >&2; exit 1; }; }
    reload() {
      if pgrep -x Hammerspoon >/dev/null; then
        osascript -e 'tell application "Hammerspoon" to quit' >/dev/null 2>&1 || true
        for _ in $(seq 50); do pgrep -x Hammerspoon >/dev/null || break; sleep 0.2; done
        if pgrep -x Hammerspoon >/dev/null; then pkill -x Hammerspoon; sleep 0.5; fi
      fi
      launchctl kickstart -k "$agent"
    }
    ;;
  kar)
    rel=.config/karabiner/karabiner.json
    sub=build/karabiner.json
    build() { bun run build; }
    precheck() { :; }
    reload() { launchctl kickstart -k "gui/$(id -u)/org.pqrs.service.agent.Karabiner-Console-User-Server-v3"; }
    ;;
  *) echo "unknown tool $usage_tool: use hs or kar" >&2; exit 2 ;;
esac
hm=$(readlink "$HOME/.local/state/home-manager/gcroots/current-home/home-files")
live="$HOME/$rel"
managed="$hm/$rel"
[ -e "$managed" ] || { echo "no home-manager link at $managed" >&2; exit 1; }
repo=$(readlink -f "$managed")
repo=${repo%/"$sub"}

relink() {
  [ ! -e "$live" ] || [ -L "$live" ] || { echo "$live is not a symlink, leaving it alone" >&2; exit 1; }
  precheck
  ln -sfn "$1" "$live"
  reload
}

worktree() {
  local found
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || { echo "$repo is not a git checkout (home-manager links the pinned copy from flake.lock): clone the repo and run: dot link" >&2; return 1; }
  found=$(git -C "$repo" worktree list --porcelain | awk -v b="branch refs/heads/$1" '/^worktree /{p=substr($0,10)} $0==b{print p; exit}')
  [ -n "$found" ] || found=$(cd "${MISE_ORIGINAL_CWD:-$PWD}" && cd "$1" 2>/dev/null && pwd) || { echo "no worktree for $1 in $repo" >&2; return 1; }
  [ "$(git -C "$found" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" = "$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)" ] || { echo "$found is not a worktree of $repo" >&2; return 1; }
  echo "$found"
}

case "${usage_target:-}" in
  "")
    current=$(readlink "$live" || true)
    if [ "$current" = "$managed" ]; then
      echo "home-manager: $(readlink -f "$live")"
    elif [ -n "$current" ] && [ -e "$live" ]; then
      echo "dev: $current"
    else
      echo "dev: ${current:-$live} is not usable, run: dot dev $usage_tool off" >&2
      exit 1
    fi
    ;;
  off)
    relink "$managed"
    echo "$usage_tool: home-manager ($(readlink -f "$live"))"
    ;;
  *)
    tree=$(worktree "$usage_target")
    (cd "$tree" && build >/dev/null)
    dest=$tree${sub:+/$sub}
    [ -e "$dest" ] || { echo "no $dest" >&2; exit 1; }
    relink "$dest"
    echo "$usage_tool: dev ($dest)"
    ;;
esac
