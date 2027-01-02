autoload -Uz add-zsh-hook
_sync_tz() {
  local tz
  tz=$(command git config --get user.timezone 2>/dev/null)
  if [ -n "$tz" ]; then export TZ=$tz; else unset TZ; fi
}
add-zsh-hook chpwd _sync_tz
_sync_tz
