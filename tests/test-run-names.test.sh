#!/usr/bin/env bash
# Every test here that starts containers names them for one run (D503-1182, as magneto's tests/test-run-names.test.sh and
# D503-149): the default of each name prefix holds the run's PID ($$), so two runs at once on one machine don't remove
# each other's containers, networks or volumes.
#
# In every script under tests/, comments left out, it fails on:
#   prefix  a variable P, PREFIX, prefix or *_PREFIX set to a fixed name, or to ${NAME:-a fixed name}, without $$. An
#           *IMAGE_PREFIX may be fixed: those images are built once and shared;
#   name    docker run or create --name, docker network create or docker volume create with a fixed name.
# A variable set inside a command's own words (-e WORDPRESS_TABLE_PREFIX=wp_) isn't one of these. The rules are first
# tried on made-up lines, and the prefixes known today have to be found. No Docker needed.
#
# Usage: bash tests/test-run-names.test.sh [tests folder]   (exit 0 = all pass)
set -uo pipefail
dir="$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")}" && pwd)" || exit 2
passed=0 failed=0
ok() { passed=$((passed + 1)); printf '  ok   %s\n' "$1"; }
bad() { failed=$((failed + 1)); printf '  FAIL %s\n' "$1"; if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/       | /'; fi; }

# names FILE...: "KIND FILE:LINE own|fixed TEXT" for each prefix, and for each docker name written out in the command.
names() {
  awk 'FNR == 1 { held = "" }
    { l = held $0; held = ""; if (l ~ /^[ \t]*#/) next }
    l ~ /\\$/ { sub(/\\$/, "", l); held = l; next }
    match(l, /^[ \t]*((local|export|readonly|declare)[ \t]+(-[a-z]+[ \t]+)*)?(P|PREFIX|prefix|[A-Za-z_]+_(PREFIX|prefix))=/) {
      name = substr(l, 1, RLENGTH - 1); sub(/^.*[ \t]/, "", name); value = substr(l, RLENGTH + 1)
      sub(/^["\047]/, "", value)
      if (sub(/^\$\{[A-Za-z_]+:?-/, "", value)) sub(/\}.*/, "", value); else sub(/["\047 \t;].*/, "", value)
      if (name !~ /IMAGE_PREFIX$/ && value ~ /^[A-Za-z0-9]/ && l !~ /^[ \t]*[A-Za-z_]+=[^ \t]*[ \t]+[A-Za-z.]/)
        print "prefix", FILENAME ":" FNR, (index(value, "$$") ? "own" : "fixed"), name "=" value
    }
    l ~ /(^|[^[:alnum:]_-])docker[ \t]+(run|create)[ \t].*[ \t]--name[ =]["\047]?[A-Za-z0-9]/ ||
    l ~ /(^|[^[:alnum:]_-])docker[ \t]+(network|volume)[ \t]+create[ \t]+(-[^ \t]+[ \t]+)*["\047]?[A-Za-z0-9]/ {
      sub(/^[ \t]+/, "", l); print "name", FILENAME ":" FNR, "fixed", substr(l, 1, 120)
    }' "$@"
}

echo "The rules, on made-up lines"
made="$(mktemp)" || exit 2
trap 'rm -f -- "$made"' EXIT
while IFS='|' read -r want line; do
  printf '%b\n' "$line" > "$made"
  got="$(names "$made" | awk '{ print $1, $3 }')"
  if [ "$got" = "$want" ]; then ok "${want:-no name}: $line"; else bad "${want:-no name}: $line" "got: ${got:-nothing}"; fi
done << 'LINES'
prefix fixed|P="${KIT_TEST_PREFIX:-ck-skills-}"
prefix own|P="${KIT_TEST_PREFIX:-ck-skills-$$-}"
prefix fixed|prefix="dfv-test-"
prefix fixed|  local prefix=dfv-test-   # a comment
prefix fixed|SC_STACK_PREFIX="${SC_STACK_PREFIX:-lsb-scs}"
prefix own|SC_STACK_PREFIX="${SC_STACK_PREFIX:-lsb-scs-$$}"
|LS_TEST_IMAGE_PREFIX="${LS_TEST_IMAGE_PREFIX:-lss-test-}"
|    WORDPRESS_DB_PASSWORD=x WORDPRESS_TABLE_PREFIX=wp_ run
|LS_TEST_PREFIX=kit-given- names
|# P="ck-skills-"
name fixed|docker run -d --name my-app alpine
name fixed|docker run -d --memory 1g \\\\\n  --name "my-app" alpine
|docker run -d --name "${box}" alpine
|docker run --rm alpine true
name fixed|docker network create --internal my-net
|docker network create --internal "${net}"
name fixed|docker volume create my-data
|occ user:auth-tokens:add --name=clouve-token
LINES

echo "The tests"
mapfile -t files < <(find "$dir" -type f -name '*.sh' ! -name test-run-names.test.sh | sort)
found="$(names "${files[@]}")"
fixed="$(awk '$3 == "fixed"' <<< "$found" | sed "s#$dir/##")"
if [ -z "$fixed" ]; then ok "no fixed name in ${#files[@]} scripts"; else bad "no fixed name in ${#files[@]} scripts" "$fixed"; fi
for f in customer-kit-skills.test.sh df-volume.test.sh lib/limesurvey-stack.sh lib/suitecrm-stack/stack.sh; do
  own="$(awk -v at="$dir/$f:" '$1 == "prefix" && $3 == "own" && index($2, at) == 1 { print $4 }' <<< "$found")"
  if [ -n "$own" ]; then ok "$f: its default prefix holds the run's PID ($own)"; else bad "$f: its default prefix holds the run's PID"; fi
done
echo
echo "test-run-names: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
