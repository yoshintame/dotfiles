#!/usr/bin/env bash
set -euo pipefail
umask 077

module=modules/home/agent-github
secrets=$module/secrets.yaml
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"; [ ! -t 0 ] || stty echo' EXIT
export TMPDIR=$tmp

decrypt() { sops decrypt --extract "[\"$1\"]" "$2"; }

accepted() {
  [[ $1 =~ ^github_pat_[A-Za-z0-9_]+$ ]] || return 1
  [ "$(printf 'header = "Authorization: Bearer %s"\n' "$1" |
    curl -sS -o /dev/null -w '%{http_code}' -K - https://api.github.com/user)" = 200 ]
}

owners=$(decrypt OWNERS "$module/owners.secrets.yaml")
excluded=$(decrypt EXCLUDED "$module/owners.secrets.yaml")
tokens=
choice=all
if [ -f "$secrets" ]; then
  decrypt SIGNING_KEY "$secrets" >"$tmp/key"
  tokens=$(decrypt TOKENS "$secrets")
  choice=
  PS3="Replace which value? "
  select choice in "signing key" $(printf '%s\n' "$owners" | cut -d' ' -f1); do
    [ -z "$choice" ] || break
  done
  [ -n "$choice" ] || exit 1
fi

case "$choice" in
  all | "signing key")
    rm -f "$tmp/key"
    ssh-keygen -q -t ed25519 -N '' -C agents -f "$tmp/key"
    ;;
esac

[ ! -t 0 ] || stty -echo
while read -r owner permissions <&3; do
  [ "$choice" = all ] || [ "$choice" = "$owner" ] || continue
  printf '\nCreate a token for %s:\n%s\n' "$owner" \
    "https://github.com/settings/personal-access-tokens/new?name=agents-$owner&target_name=$owner&expires_in=365&$permissions"
  while :; do
    read -rsp "Token (empty to skip): " token
    echo
    if [ -z "$token" ] || accepted "$token"; then break; fi
    echo "GitHub did not accept it: paste a valid fine-grained token" >&2
  done
  [ -n "$token" ] || continue
  tokens=$(
    printf '%s\n' "$tokens" | awk -v owner="$owner" 'NF && $1 != owner'
    printf '%s %s\n' "$owner" "$token"
  )
done 3< <(printf '%s\n' "$owners")

sections() {
  printf '%s\n' "$tokens" "$excluded" | awk -v bare="$1" '
    function rewrite(to, path) {
      printf "[url \"%s\"]\n", to path
      for (i = split("git@github.com: ssh://git@github.com/ https://github.com/", from, " "); i; i--)
        printf "\tinsteadOf = %s\n\tpushInsteadOf = %s\n", from[i] path, from[i] path
    }
    bare && NF == 1 { rewrite("git@github.com:", $1) }
    bare || !NF { next }
    NF == 1 {
      rewrite("git@github.com:", $1 ".git")
      printf "[includeIf \"hasconfig:remote.*.url:git@github.com:%s\"]\n\tpath = ~/.config/agent-github/excluded\n", $1
      printf "[includeIf \"hasconfig:remote.*.url:*//*github.com/%s\"]\n\tpath = ~/.config/agent-github/excluded\n", $1
      next
    }
    {
      rewrite("https://github.com/", $1 "/")
      printf "[credential \"https://github.com/%s\"]\n\thelper =\n", $1
      printf "\thelper = !~/.config/agent-github/credential-helper\n\tuseHttpPath = true\n"
    }'
}

jq -n --rawfile key "$tmp/key" --rawfile tokens <(printf '%s' "$tokens") \
  --rawfile excluded <(printf '%s' "$excluded") --rawfile owners <(sections '') --rawfile bare <(sections 1) \
  '{SIGNING_KEY: $key, TOKENS: $tokens, EXCLUDED: $excluded, OWNER_SECTIONS: $owners, EXCLUDED_SECTIONS: $bare}' |
  sops encrypt --filename-override "$secrets" --input-type json --output-type yaml /dev/stdin >"$tmp/secrets.yaml"
mv "$tmp/secrets.yaml" "$secrets"

printf '\nPublic signing key, add it with the type Signing Key at https://github.com/settings/ssh/new:\n'
ssh-keygen -y -f "$tmp/key"
printf '\nSaved encrypted to %s. Then commit it and run: mise run dot:rebuild\n' "$secrets"
