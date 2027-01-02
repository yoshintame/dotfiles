#!/usr/bin/env bash
set -euo pipefail
umask 077

module=modules/home/agent-github
secrets=$module/secrets.yaml
signers=modules/home/git/config/allowed_signers
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"; [ ! -t 0 ] || stty echo' EXIT
export TMPDIR=$tmp

decrypt() { sops decrypt --extract "[\"$1\"]" "$2"; }

accepted() {
  [[ $1 =~ ^github_pat_[A-Za-z0-9_]+$ ]] || { echo "This is not a fine-grained token" >&2 && return 1; }
  case "$(printf 'header = "Authorization: Bearer %s"\n' "$1" |
    curl -sS -K - 'https://api.github.com/user/repos?visibility=private&per_page=1' |
    jq -r --arg owner "$2" 'if type != "array" then "invalid" elif . == [] then "unknown"
      else .[0].owner.login | ascii_downcase == ($owner | ascii_downcase) end')" in
    true) ;;
    false) echo "This token belongs to another owner, not $2" >&2 && return 1 ;;
    unknown) echo "Saved, but the token sees no private repositories, so its owner is not confirmed" >&2 ;;
    *) echo "GitHub did not accept this token" >&2 && return 1 ;;
  esac
}

owners=$(decrypt OWNERS "$module/owners.secrets.yaml")
excluded=$(decrypt EXCLUDED "$module/owners.secrets.yaml")
tokens=
choice=all
if [ -f "$secrets" ]; then
  decrypt SIGNING_KEY "$secrets" >"$tmp/key"
  tokens=$(decrypt TOKENS "$secrets" |
    awk 'NR == FNR { listed[$1]; next } NF == 2 && $1 in listed' <(printf '%s\n' "$owners") -)
  choice=
  PS3="Replace or apply what? "
  select choice in "signing key" $(printf '%s\n' "$owners" | cut -d' ' -f1) "only the owners and exclusions"; do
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
    if [ -z "$token" ] || accepted "$token" "$owner"; then break; fi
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
      for (i = split("git@github.com: ssh://git@github.com/ https://github.com/ gh:", from, " "); i; i--)
        printf "\tinsteadOf = %s\n\tpushInsteadOf = %s\n", from[i] path, from[i] path
    }
    bare && NF == 1 { rewrite("git@github.com:", $1) }
    bare || !NF { next }
    NF == 1 {
      rewrite("git@github.com:", $1 ".git")
      printf "[includeIf \"hasconfig:remote.*.url:*:%s\"]\n\tpath = ~/.config/agent-github/excluded\n", $1
      printf "[includeIf \"hasconfig:remote.*.url:*//*github.com/%s\"]\n\tpath = ~/.config/agent-github/excluded\n", $1
      next
    }
    {
      rewrite("https://github.com/", $1 "/")
      printf "[credential \"https://github.com/%s\"]\n\thelper =\n", $1
      printf "\thelper = !~/.config/agent-github/credential-helper\n\tuseHttpPath = true\n"
    }'
}

jq -n --rawfile key "$tmp/key" --rawfile tokens <(printf '%s\n' "$tokens" "$excluded") \
  --rawfile owners <(echo && sections '') --rawfile bare <(echo && sections 1) \
  '{SIGNING_KEY: $key, TOKENS: $tokens, OWNER_SECTIONS: $owners, EXCLUDED_SECTIONS: $bare}' |
  sops encrypt --filename-override "$secrets" --input-type json --output-type yaml /dev/stdin >"$tmp/secrets.yaml"
mv "$tmp/secrets.yaml" "$secrets"

public=$(ssh-keygen -y -f "$tmp/key" | cut -d' ' -f1,2)
grep -qF "$public" "$signers" ||
  printf '%s %s agents\n' "$(awk 'NF && !/^#/ { print $1; exit }' "$signers")" "$public" >>"$signers"

printf '\nPublic signing key, add it with the type Signing Key at https://github.com/settings/ssh/new:\n'
printf '%s agents\n' "$public"
printf '\nSaved the secrets encrypted to %s and the public key to %s.\nThen commit both files and run: mise run dot:rebuild\n' "$secrets" "$signers"
