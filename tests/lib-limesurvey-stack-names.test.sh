#!/usr/bin/env bash
# lib-limesurvey-stack-names.test.sh: two runs of the limesurvey skill's tests at once keep apart (D503-149).
# tests/lib/limesurvey-stack.sh names every container, volume and network it makes from LS_TEST_PREFIX. With one fixed
# default, two runs on one machine made the same names, and each run's ls_stack_down removed the other's containers
# (2026-12-18, 9:57 and 10:10 PM PT). Now the default holds the PID of the test that sources the file, and the images,
# which runs share, keep a prefix of their own. This test sources the file in two shells and checks the names; then it
# makes stand-in containers, volumes and a network under both runs' names (created, never started, on no network) and
# checks that each run's ls_stack_down removes its own and leaves the other's.
#
# Docker: needs ubuntu:24.04 locally (or TEST_STUB_IMAGE). Nothing is started or built.
# Usage: bash tests/lib-limesurvey-stack-names.test.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lib="${here}/lib/limesurvey-stack.sh"
stub_image="${TEST_STUB_IMAGE:-ubuntu:24.04}"

passed=0
failed=0
ok() { passed=$((passed + 1)); printf '  ok   %s\n' "$1"; }
bad() { failed=$((failed + 1)); printf '  FAIL %s\n' "$1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1"; printf '       | got:  [%s]\n       | want: [%s]\n' "$2" "$3"; fi; }
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"
early_grep_check ok bad "${BASH_SOURCE[0]}"

# names: sources the stack in a new bash, with no LS_TEST_PREFIX unless the caller's environment sets one, and prints
# that shell's PID, the prefix, the app image, app 1's name and the network, one per line.
names() {
  # shellcheck disable=SC2016  # expanded by the inner bash
  env -u LS_TEST_PREFIX -u LS_TEST_APP_IMAGE -u LS_TEST_DB_IMAGE -u LS_TEST_AGENT_IMAGE "$@" bash -c '
    . "$1" || exit 1
    printf "%s\n%s\n%s\n%s\n%s\n%s\n" "$$" "$LS_TEST_PREFIX" "$ls_app_image" "$ls_agent_image" "$(ls_app 1)" "$ls_net"' _ "$lib"
}

echo "1. Each run gets names of its own; the images stay shared"
mapfile -t a < <(names)
mapfile -t b < <(names)
check "the first run's prefix holds its PID" "${a[1]}" "lss-test-${a[0]}-"
check "the second run's prefix holds its PID" "${b[1]}" "lss-test-${b[0]}-"
if [ "${a[1]}" != "${b[1]}" ]; then ok "the two runs' prefixes differ"; else bad "the two runs' prefixes differ"; fi
check "app 1's name and the network come from the run's prefix" "${a[4]} ${a[5]}" "${a[1]}app-1 ${a[1]}net"
check "both runs use the same app image" "${a[2]}" "${b[2]}"
check "and the same agent image" "${a[3]}" "${b[3]}"
case "${a[2]}${a[3]}" in
  *"${a[0]}"*) bad "no image name holds a run's PID" ;;
  *) ok "no image name holds a run's PID" ;;
esac
check "the shared images keep today's names" "${a[2]} ${a[3]}" "lss-test-ls:7.10.0 lss-test-agent:1"
mapfile -t c < <(names LS_TEST_PREFIX=kit-given-)
check "a prefix the caller gives is kept as it is" "${c[1]} ${c[4]}" "kit-given- kit-given-app-1"
check "and names that run's images too, as before, so its images are its own" "${c[2]} ${c[3]}" \
  "kit-given-ls:7.10.0 kit-given-agent:1"
mapfile -t c < <(names LS_TEST_PREFIX=kit-given- LS_TEST_IMAGE_PREFIX=kit-img-)
check "unless the caller gives the images a prefix of their own" "${c[2]} ${c[3]}" "kit-img-ls:7.10.0 kit-img-agent:1"

echo
echo "2. A run's ls_stack_down removes its own names and nothing of another run's"
if ! docker image inspect "${stub_image}" > /dev/null 2>&1; then
  bad "the stand-in image ${stub_image} is here (docker pull ${stub_image}, or set TEST_STUB_IMAGE)"
else
  run_a="lss-test-${a[0]}-"
  run_b="lss-test-${b[0]}-"
  # A third run whose PID begins with the first's (its prefix extends the first's): the first's cleanup must not take it.
  run_c="lss-test-${a[0]}0-"
  made=()
  cleanup() {
    local n
    # docker rm -f succeeds for a name no container has, so each kind is tried on its own.
    for n in "${made[@]}"; do
      docker rm -f -v "$n" > /dev/null 2>&1
      docker volume rm "$n" > /dev/null 2>&1
      docker network rm "$n" > /dev/null 2>&1
    done
    return 0
  }
  trap cleanup EXIT
  # make_run PREFIX: the containers, volumes and network ls_stack_up would make for stack 1, and the mail sink.
  make_run() {
    local p=$1 n
    for n in app-1 db-1 agent-1 smtp; do
      docker create --network none --name "${p}${n}" "${stub_image}" true > /dev/null && made+=("${p}${n}")
    done
    for n in dbdata-1 html-1 upload-1; do docker volume create "${p}${n}" > /dev/null && made+=("${p}${n}"); done
    docker network create --internal "${p}net" > /dev/null && made+=("${p}net")
  }
  # left PREFIX: what is left of a run, as "containers volumes networks", counted by exact names, not by a pattern.
  left() {
    local c=0 v=0 w=0 n
    for n in app-1 db-1 agent-1 smtp; do docker container inspect "$1$n" > /dev/null 2>&1 && c=$((c + 1)); done
    for n in dbdata-1 html-1 upload-1; do docker volume inspect "$1$n" > /dev/null 2>&1 && v=$((v + 1)); done
    docker network inspect "$1net" > /dev/null 2>&1 && w=1
    printf '%s %s %s' "$c" "$v" "$w"
  }
  make_run "$run_a"
  make_run "$run_b"
  make_run "$run_c"
  check "both runs' stand-ins are there" "$(left "$run_a") $(left "$run_b")" "4 3 1 4 3 1"
  LS_TEST_PREFIX="$run_a" bash -c '. "$1" && ls_stack_down' _ "$lib"
  check "the first run's ls_stack_down removed its containers, volumes and network" "$(left "$run_a")" "0 0 0"
  check "and left the second run's" "$(left "$run_b")" "4 3 1"
  check "and the run whose prefix extends the first's" "$(left "$run_c")" "4 3 1"
  LS_TEST_PREFIX="$run_b" bash -c '. "$1" && ls_stack_down' _ "$lib"
  check "the second run's own ls_stack_down then removes its own" "$(left "$run_b")" "0 0 0"
  # A prefix with a character that a regular expression reads (the dot) matches itself only.
  make_run "kit.dot-"
  make_run "kitxdot-"
  LS_TEST_PREFIX="kit.dot-" bash -c '. "$1" && ls_stack_down' _ "$lib"
  check "a given prefix with a dot removes its own names" "$(left "kit.dot-")" "0 0 0"
  check "and not those of a prefix the dot would match as a pattern" "$(left "kitxdot-")" "4 3 1"
fi

echo
echo "lib-limesurvey-stack-names: ${passed} passed, ${failed} failed"
[ "$failed" -eq 0 ]
