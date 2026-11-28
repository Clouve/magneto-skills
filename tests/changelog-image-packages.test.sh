#!/usr/bin/env bash
# The CHANGELOG's list of the packages the Magneto Agent image carries for the hooks names every one of them (release
# 5.0.0 review, 2026-11-23).
#
# Since release 5.0.0 the image installs every package the plugins' install.sh hooks ask for (their REQUIRED_PACKAGES),
# and the CHANGELOG entry that says so lists them in brackets after "the image carries every package the hooks ask
# for". Whoever checks the image against that list misses any package it leaves out: the review found unzip, which
# suitecrm's hook asks for, missing from it. magneto-agent's tests/dockerfile.test.sh checks the image itself against
# the hooks.
#
# Fails when the newest entry that makes that claim leaves out a package some hook asks for, or names one no hook asks
# for, or when no entry makes the claim; and when CLAUDE.md's section on the hook leaves one out. Each hook's
# REQUIRED_PACKAGES is read by bash itself (the assignment alone, never the hook), so an array written over several
# lines or quoted reads the same; a hook whose array can't be read, or reads empty, fails the test rather than going
# unchecked (R-FINAL-3b).
#
# Run: bash tests/changelog-image-packages.test.sh   (SKILLS_ROOT=<a copy of the repo> checks that copy instead)

set -uo pipefail
ROOT="${SKILLS_ROOT:-$(cd "$(dirname "$0")/.." && pwd -P)}"

FAILED=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=1; }

CLAIM='the image carries every package the hooks ask for ('

# required_packages <hook>: the packages the hook's REQUIRED_PACKAGES=( ... ) names, one a line. bash evaluates the
# assignment alone, from its first line to the line that closes it, with nothing on its PATH.
required_packages() {
  awk '/^REQUIRED_PACKAGES=\(/ { on = 1 } on { print; if (/\)/) exit }' "$1" |
    PATH=/nonexistent "$BASH" -c 'eval "$(</dev/stdin)" 2>/dev/null; printf "%s\n" "${REQUIRED_PACKAGES[@]}"' 2>/dev/null
}

echo "every hook's REQUIRED_PACKAGES is read"
hooks=""
unread=""
hook_count=0
for hook in "$ROOT"/plugins/*/install.sh; do
  hook_count=$((hook_count + 1))
  packages="$(required_packages "$hook" | grep -v '^$')"
  if [[ -z "$packages" ]]; then unread="$unread $(basename "$(dirname "$hook")")"; fi
  hooks="$hooks"$'\n'"$packages"
done
hooks="$(grep -v '^$' <<<"$hooks" | sort -u)"
if [[ $hook_count -gt 0 && -z "$unread" ]]; then pass "each of the $hook_count hooks names its packages"; else
  fail "no REQUIRED_PACKAGES read from:${unread:- (no hook found)}"; fi
line="$(grep -F -m 1 -- "$CLAIM" "$ROOT/CHANGELOG.md")"
rest="${line#*"$CLAIM"}"
listed="$(tr ',' '\n' <<<"${rest%%)*}" | tr -d ' ' | grep -v '^$' | sort -u)"

echo "the CHANGELOG names every package the image carries for the hooks"
if [[ -n "$line" ]]; then pass "an entry says the image carries the hooks' packages"; else fail "no entry says the image carries the hooks' packages"; fi
if [[ -n "$hooks" ]]; then pass "the hooks ask for $(wc -l <<<"$hooks" | tr -d ' ') packages"; else fail "no hook's REQUIRED_PACKAGES was read"; fi
missing="$(comm -23 <(echo "$hooks") <(echo "$listed") | tr '\n' ' ')"
extra="$(comm -13 <(echo "$hooks") <(echo "$listed") | tr '\n' ' ')"
if [[ -z "${missing// /}" ]]; then pass "it leaves out none of them"; else fail "it leaves out: ${missing% }"; fi
if [[ -z "${extra// /}" ]]; then pass "it names none that no hook asks for"; else fail "it names packages no hook asks for: ${extra% }"; fi

echo "CLAUDE.md's account of the hooks names every package too"
para="$(grep -F -m 1 -- 'Every DevOps plugin' "$ROOT/CLAUDE.md")"
unnamed=""
for p in $hooks; do grep -qF -- "\`$p\`" <<<"$para" || unnamed="$unnamed $p"; done
if [[ -n "$para" && -z "$unnamed" ]]; then pass "the hook section names each one"; else fail "the hook section leaves out:${unnamed:- (no section found)}"; fi

if [[ $FAILED -eq 0 ]]; then echo "All CHANGELOG package-list tests passed."; else echo "CHANGELOG package-list tests FAILED."; exit 1; fi
