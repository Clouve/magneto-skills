#!/bin/bash
# Where the LimeSurvey stack tests keep the downloaded zip (ls_cache_dir in tests/lib/limesurvey-stack.sh):
#   1. $CLOUVE_LOCAL/cache/skill-tests when CLOUVE_LOCAL is set;
#   2. else devenv/.local/cache/skill-tests when devenv/.local is beside the clone;
#   3. else clouve-skill-tests in $XDG_CACHE_HOME (or ~/.cache), for developers with only this repository.
# Each case runs on a copy of the library inside a temp folder. No Docker, no network. bash 3.2 safe.
#
# Usage: bash tests/limesurvey-cache-dir.test.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FAILED=0

assert_eq() {
  if [ "$3" = "$2" ]; then echo "  PASS $1"; else
    echo "  FAIL $1"; printf '       expected: %s\n       actual:   %s\n' "$2" "$3"; FAILED=1; fi
}
make_clone() {
  mkdir -p "$WORK/$1/clone/tests/lib"
  cp "$REPO/tests/lib/limesurvey-stack.sh" "$WORK/$1/clone/tests/lib/"
  printf '%s\n' "$WORK/$1/clone"
}
cache_dir() {
  local clone="$1"
  shift
  env -i PATH="$PATH" HOME="$WORK/home" "$@" bash -c '. "$1/tests/lib/limesurvey-stack.sh" && ls_cache_dir' _ "$clone"
}

echo "limesurvey test cache folder"
c="$(make_clone one)"
mkdir -p "$WORK/one/devenv/.local"
assert_eq "CLOUVE_LOCAL set (and beats devenv/.local beside the clone)" "/l/cache/skill-tests" "$(cache_dir "$c" CLOUVE_LOCAL=/l)"
c="$(make_clone two)"
mkdir -p "$WORK/two/devenv/.local"
assert_eq "devenv/.local beside the clone" "$WORK/two/devenv/.local/cache/skill-tests" \
  "$(cache_dir "$c" XDG_CACHE_HOME="$WORK/xdg")"
c="$(make_clone three)"
assert_eq "neither: XDG_CACHE_HOME" "$WORK/xdg/clouve-skill-tests" "$(cache_dir "$c" XDG_CACHE_HOME="$WORK/xdg")"
assert_eq "neither, no XDG_CACHE_HOME: the home cache" "$WORK/home/.cache/clouve-skill-tests" "$(cache_dir "$c")"

[ "$FAILED" -eq 0 ] && echo "All checks passed" || echo "Some checks failed"
exit "$FAILED"
