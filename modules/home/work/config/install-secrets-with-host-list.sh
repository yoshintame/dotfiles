"$SOPS_INSTALL_SECRETS" "$@"

if [[ ${1:-} == -check-mode=* || ! -s $HOST_LIST_PATH_FILE ]]; then
  exit 0
fi

link_host_list() {
  local target
  target="$(<"$HOST_LIST_PATH_FILE")" || return
  if [[ $target == \~/* ]]; then
    target="$HOME/${target#\~/}"
  fi

  if [[ -e $HOST_LIST_LINK && ! -L $HOST_LIST_LINK ]]; then
    echo "$HOST_LIST_LINK is not a symbolic link, leaving it as is" >&2
    return
  fi

  if [[ ! -f $target ]]; then
    echo "the work host list does not exist yet, $HOST_LIST_LINK is not linked" >&2
    rm -f "$HOST_LIST_LINK"
    return
  fi

  mkdir -p "$(dirname "$HOST_LIST_LINK")" && ln -sfnT "$target" "$HOST_LIST_LINK"
}

link_host_list || echo "could not link $HOST_LIST_LINK, the secrets themselves are installed" >&2
