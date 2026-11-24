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
# for, or when no entry makes the claim; and when CLAUDE.md's section on the hook leaves one out.
#
# Run: bash tests/changelog-image-packages.test.sh

set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"

FAILED=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=1; }

CLAIM='the image carries every package the hooks ask for ('
hooks="$(sed -n 's/^REQUIRED_PACKAGES=(\(.*\))$/\1/p' "$ROOT"/plugins/*/install.sh | tr ' ' '\n' | grep -v '^$' | sort -u)"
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
