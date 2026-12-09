#!/usr/bin/env bash
# lib-early-grep.test.sh: no pipe into a grep that stops early in the test libraries (D501-566). The tests source
# tests/lib/limesurvey-stack.sh and tests/lib/suitecrm-stack/stack.sh, and run the scripts of limesurvey-standin/,
# suitecrm-stack/, customer-kit/ and df-volume in their containers. Each test checks its own lines with
# early_grep_check; this one checks every shell file under tests/lib/, found by its name (.sh) or its first line (a #!
# line that runs sh or bash, or "# shellcheck shell=..."). early-grep.sh holds such pipes on purpose, so it's left out.
# No Docker.
#
# Usage: bash tests/lib-early-grep.test.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"

passed=0
failed=0
ok() { passed=$((passed + 1)); printf '  ok   %s\n' "$1"; }
bad() { failed=$((failed + 1)); printf '  FAIL %s\n' "$1"; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# lib_shell_files DIR: every shell file under DIR, one path a line, sorted; never DIR/early-grep.sh.
lib_shell_files() {
  local f first
  while IFS= read -r f; do
    [[ "$f" == "$1/early-grep.sh" ]] && continue
    if [[ "$f" == *.sh ]]; then
      printf '%s\n' "$f"
      continue
    fi
    IFS= read -r first < "$f" || true
    if [[ "$first" =~ ^#!.*[/[:space:]](ba)?sh([[:space:]]|$) || "$first" =~ ^#[[:space:]]*shellcheck[[:space:]]+shell= ]]; then
      printf '%s\n' "$f"
    fi
  done < <(find "$1" -type f | LC_ALL=C sort)
}

echo "1. Which files are checked"
# Discovery on a made-up folder: a .sh file, files without a suffix that start with each kind of #! line, a sourced
# file named by a shellcheck line, and files that aren't shell (PHP, a Dockerfile, sh named only in a comment).
mkdir -p "$WORK/probe/sub"
printf 'echo a\n' > "$WORK/probe/a.sh"
printf '#!/bin/sh\necho b\n' > "$WORK/probe/b"
printf '#!/bin/bash\necho c\n' > "$WORK/probe/sub/c"
printf '#!/usr/bin/env bash\necho d\n' > "$WORK/probe/d"
printf '# shellcheck shell=bash\necho e\n' > "$WORK/probe/sub/e.lib"
printf '<?php\necho "f";\n' > "$WORK/probe/f.php"
printf '# A Dockerfile, run by sh\nFROM scratch\n' > "$WORK/probe/g.Dockerfile"
printf '#!/usr/bin/env python3\nprint("h")\n' > "$WORK/probe/h"
printf '#!/bin/bashful\n' > "$WORK/probe/i"
printf 'controls\n' > "$WORK/probe/early-grep.sh"
want="$(printf '%s\n' a.sh b d sub/c sub/e.lib | sed "s|^|$WORK/probe/|")"
got="$(lib_shell_files "$WORK/probe")"
if [[ "$got" == "$want" ]]; then ok "the shell files of a made-up folder, and nothing else"
else bad "the shell files of a made-up folder, and nothing else"; diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/       /'; fi

files=()
while IFS= read -r f; do files+=("$f"); done < <(lib_shell_files "${here}/lib")
list="$(printf '%s\n' "${files[@]}")"
# The libraries the tests source by name, and at least one script from each folder of stand-ins and df-volume.
for need in limesurvey-stack.sh suitecrm-stack/stack.sh limesurvey-standin/app-entrypoint.sh \
  limesurvey-standin/clv-secret suitecrm-stack/app-entrypoint.sh customer-kit/admin-web.sh df-volume; do
  if grep -qxF -- "${here}/lib/${need}" <<< "$list"; then ok "tests/lib/${need} is checked"
  else bad "tests/lib/${need} is checked"; fi
done
if grep -qxF -- "${here}/lib/early-grep.sh" <<< "$list"; then bad "tests/lib/early-grep.sh (its controls) isn't checked"
else ok "tests/lib/early-grep.sh (its controls) isn't checked"; fi
echo "  (${#files[@]} files)"

echo "2. A planted pipe is caught in each kind of file"
said_yes() { printf 'yes: %s\n' "$1"; }
said_no() { printf 'no: %s\n' "$1"; }
# A copy of one checked file per kind, each with a pipe into grep -q added at its end, must fail the check.
for rel in limesurvey-stack.sh suitecrm-stack/stack.sh limesurvey-standin/app-entrypoint.sh df-volume; do
  copy="$WORK/planted/${rel}"
  mkdir -p "$(dirname "$copy")"
  cp "${here}/lib/${rel}" "$copy"
  printf '\ndocker exec planted cat /x %s grep -q planted\n' '|' >> "$copy"
  if ! grep -qxF -- "$copy" < <(lib_shell_files "$WORK/planted"); then bad "planted ${rel}: its copy is found"; continue; fi
  out="$(early_grep_check said_yes said_no "$copy" 2>&1)"
  if grep -qxF "no: no line of ${rel##*/} pipes into a grep that stops early" <<< "$out" &&
    grep -qF "| docker exec planted cat /x" <<< "$out"; then ok "planted ${rel}: caught, with its line"
  else bad "planted ${rel}: caught, with its line"; printf '%s\n' "$out" | sed 's/^/       /'; fi
done

echo "3. The libraries"
# Each answer of the check counts, so a run that reads fewer files than it was given shows.
answers=0
said_ok() { answers=$((answers + 1)); ok "$1"; }
said_bad() { answers=$((answers + 1)); bad "$1"; }
early_grep_check said_ok said_bad "${here}/lib-early-grep.test.sh" "${files[@]}" || bad "tests/lib/early-grep.sh is there and runs"
if [[ "${answers}" -eq $((${#files[@]} + 2)) ]]; then ok "the check answered for its own samples, this file and the ${#files[@]} libraries"
else bad "the check answered for its own samples, this file and the ${#files[@]} libraries (${answers} answers)"; fi

echo
echo "lib-early-grep: ${passed} passed, ${failed} failed"
[[ "$failed" -eq 0 ]]
