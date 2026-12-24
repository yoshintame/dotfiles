#!/usr/bin/env bash
set -eu
export LC_ALL=C
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
for dev in ~/.claude/skills/dev-* ~/.agents/skills/dev-*; do
  name="${dev##*/dev-}"
  installed="${dev%/*}/$name"
  [ -d "$installed" ] || continue
  rm -rf "${tmp:?}"/*
  cp -R "$dev" "$tmp/dev"
  cp -R "$installed" "$tmp/installed"
  find "$tmp" -type f -exec sed -i '' "s/dev-$name/$name/g" {} +
  diff -rq "$tmp/dev" "$tmp/installed" >/dev/null || continue
  rm -rf "$dev"
  echo "Removed $dev: same as installed $name"
done
