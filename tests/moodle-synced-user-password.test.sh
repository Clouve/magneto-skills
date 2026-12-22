#!/usr/bin/env bash
# One rule, in both skills, for the Moodle password of an account synced from Gibbon (the Education Kit, D503-4).
#
# The External Database sync (auth_db, passtype=internal) tags every user it creates with the create_password
# preference (public/auth/db/auth.php), and Moodle's "Send new user passwords" task then makes that user a password and
# emails it. Moodle's own form (Site administration > Users > Edit profile) clears the preference when an admin sets a
# password there (public/user/editadvanced.php: "Prevent cron from generating the password"), so a password set there
# holds at any time. Until 5.0.3 the two skills disagreed: the gibbon playbook said never to set that password and that
# the task, "every five minutes", could replace one set too early; the moodle skill said to set it with
# scripts/temp-password.sh (2026-10-20: on the rig the assistant set Maya Patel's password 24 s after the sync, and the
# task replaced it 40 s later, which the temp-password script's create_password clearing then fixed). The rule now:
# the admin sets it in Moodle's form, the assistant never sets, asks for or shows it and never runs temp-password.sh for
# such an account (the script refuses one), and without a form-set password the task emails one.
#
# Fails when:
#   - a moodle skill file sets a password with update_internal_user_password() without also clearing create_password;
#   - the moodle skill's SKILL.md (principle 12 and its gates table) or the gibbon skill's add-a-user playbook doesn't
#     give the rule (Moodle's own form, kept at any time, never set by the assistant, temp-password.sh refuses), or
#     doesn't name the other skill;
#   - rotate-admin-credentials.md still offers its steps for a synced (db) account;
#   - any sentence in either skill (.md prose, or a script's comments and messages) speaks of a synced (db) account
#     where a password is set (temp-password.sh, update_internal_user_password, unset_user_preference, "sets the
#     password") without giving the rule or the refusal; a negation counts as the rule only next to set, ask or show
#     ("doesn't set"), and the scan first checks itself on two probe sentences (an offer worded with a negation, which
#     it must flag, and the rule worded with one, which it must pass);
#   - a search stops before it has read every file (the sentence scan at a file that isn't UTF-8, a folder it can't
#     open or any other error, grep with exit 2): its answer then ends with a line that says so, with the error output
#     (whole), so no check passes on the part it read, and four probes check whole itself every run.
#   - either skill says the task runs every five minutes, or that it will (or can) replace a password the admin set.
#
# Run: bash tests/moodle-synced-user-password.test.sh

set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
MOODLE="$ROOT/plugins/moodle/skills/moodle"
GIBBON="$ROOT/plugins/gibbon/skills/gibbon"

FAILED=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=1; }
# check LABEL TEXT ERE...: TEXT matches every ERE (case ignored)
check() {
  local label="$1" text="$2" re
  shift 2
  for re in "$@"; do
    if ! grep -qiE -- "$re" <<< "$text"; then
      fail "$label"
      printf '       missing: %s\n' "$re"
      return
    fi
  done
  pass "$label"
}
# paragraph FILE ERE: the paragraph (or list item) of FILE whose first line matches ERE, joined into one line
paragraph() {
  awk -v re="$2" 'p && (/^[[:space:]]*$/ || /^[0-9]+\. / || /^## /) { exit } $0 ~ re { p = 1 } p' "$1" | tr '\n' ' '
}

PROBE="$(mktemp -d)"
trap 'rm -rf -- "$PROBE"' EXIT
STOPPED="(stopped before it had read every file)"
# whole MAX CMD...: CMD's output. When CMD exits above MAX, it stopped before it had read every file, so one more line
# says so, then CMD's error output: an answer cut short is never empty, so no check that passes on an empty answer
# passes on part of one. MAX is 1 for grep (1: nothing found; 2: an error) and 0 for the sentence scan.
whole() {
  local max="$1" rc
  shift
  "$@" 2> "$PROBE/whole.err"
  rc=$?
  if [ "$rc" -gt "$max" ]; then
    printf '%s %s exited %s:\n' "$STOPPED" "$1" "$rc"
    sed 's/^/  /' "$PROBE/whole.err"
  fi
  return 0
}

missing=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if [ ! -f "$f" ] || ! grep -q "unset_user_preference('create_password'" "$f"; then
    missing+="  ${f#"$ROOT"/}"$'\n'
  fi
done < <(whole 1 grep -rl 'update_internal_user_password' "$MOODLE" --include='*.md' --include='*.sh' --include='*.php')
if [ -z "$missing" ]; then
  pass "every moodle file that sets a password with update_internal_user_password also clears create_password"
else
  fail "every moodle file that sets a password with update_internal_user_password also clears create_password"
  printf '%s' "$missing"
fi

FORM="Site administration > Users > Browse list of users, the person, Edit profile"
rule="$(paragraph "$MOODLE/SKILL.md" '^12\. ')"
check "the moodle skill's principle 12 gives the rule and names the gibbon skill's playbook" "$rule" \
  "synced from Gibbon \(\`auth = 'db'\`\)" "$FORM" "keeps a password set there at any time" \
  "never set, ask for or show" "temp-password\.sh[^.]*refuses" "Send new user passwords" \
  "gibbon skill's \`playbooks/add-a-user\.md\`"
gate="$(grep -E '^\| Set or reset a user.s password \|' "$MOODLE/SKILL.md" || true)"
check "its gates table sends a synced account to the admin and Moodle's own form" "$gate" \
  "synced from Gibbon" "Moodle's own form" "principle 12"
step1="$(paragraph "$MOODLE/playbooks/rotate-admin-credentials.md" '^There should be exactly one row')"
check "rotate-admin-credentials.md sends a synced (db) account to the admin's form, not to its steps" "$step1" \
  "\`db\` account[^.]*doesn't" "Moodle's own form" "SKILL\.md, principle 12" "gibbon skill"

kit="$(awk '/^## / { inkit = ($0 ~ /Education Kit/) } inkit' "$GIBBON/playbooks/add-a-user.md" | tr '\n' ' ')"
check "the gibbon playbook gives the rule and names the moodle skill" "$kit" \
  "never set, ask for or show the new person's Moodle password" "$FORM" "keeps a password set there at any time" \
  "Send new user passwords" "moodle skill gives the same rule" "temp-password\.sh[^.]*refuses"

# Anywhere in either skill, not just the paragraphs above: a sentence about a synced (db) account, in a paragraph or
# script comment that sets a password (temp-password.sh, update_internal_user_password, unset_user_preference, "sets
# the password"...), states the rule or the refusal. Prose in .md files; comments and printed messages in scripts.
# offers_in ROOT SKILL...: one line per such sentence in the skills' folders
offers_in() {
  python3 - "$@" <<'PY'
import os, pathlib, re, sys
SYNCED = re.compile(r"\bsynced\b|auth\s*={1,3}\s*'?db'?|`db` account", re.I)
SETS = re.compile(r"temp-password|update_internal_user_password|reset_password\.php|unset_user_preference"
                  r"|password (?:is |was )?set\b|\bsets? (?:a|the|its|their|that) (?:new |temporary )?password"
                  r"|setting (?:a|the|its) password", re.I)
# A negation counts only as part of the rule itself ("doesn't set", "don't ask for", "not show"): a sentence such as
# "It doesn't matter whether the account was synced: run it for those too" offers the password, and must fail.
RULE = re.compile(r"\bnever\b|(?:n't|\bnot)\s+(?:set|ask|show)\b|\brefus|Moodle's own form|Edit profile"
                  r"|Send new user passwords|same rule|principle 12", re.I)
def units(path):
    text = path.read_text(encoding="utf-8")    # a file that isn't UTF-8 stops the scan, and the test fails
    if path.suffix == ".md":
        return [(u, False) for u in re.split(r"\n\s*\n|\n(?=\s*(?:[-*]|\d+\.) )|\n(?=\|)", text)]
    out, block = [], []
    for line in text.splitlines():
        s = line.strip()
        m = re.match(r"(?:#(?!!)|//|/?\*+/?)\s?(.*)", s)
        if m:
            block.append(m.group(1))
            continue
        if block:
            out.append((" ".join(block), False))
            block = []
        if re.search(r"\b(?:die|echo|printf|fwrite|warn)\b", s):
            out.append((s, True))
    return out + ([(" ".join(block), False)] if block else [])
def stop(err):
    raise err
def files(skill):
    # A folder it can't open, or a skill folder that isn't there, stops the scan as an unreadable file does: rglob
    # passes over both and says nothing. The probe below can only use the missing folder: root opens any folder
    for top, dirs, names in os.walk(skill, onerror=stop):
        dirs.sort()
        yield from (pathlib.Path(top, n) for n in sorted(names))
root = pathlib.Path(sys.argv[1])
for skill in sys.argv[2:]:
    for f in files(skill):
        if f.suffix not in (".md", ".sh", ".php"):
            continue
        for unit, whole in units(f):    # a printed message is read whole: it is one reply
            flat = " ".join(unit.split())
            for s in [flat] if whole else re.split(r"(?<=[.!?])\s+(?=[A-Z`\"(*])", flat):
                if SYNCED.search(s) and SETS.search(flat) and not RULE.search(s):
                    print(f"{f.relative_to(root)}: {s[:200]}")
PY
}
mkdir -p "$PROBE/offer" "$PROBE/rule" "$PROBE/unreadable"
printf '%s\n' "Run scripts/temp-password.sh for the user. It doesn't matter whether the account was synced" \
  "from Gibbon: run it for those too." > "$PROBE/offer/probe.md"
printf '%s\n' "Run scripts/temp-password.sh for the user. The assistant doesn't set a synced account's password." \
  > "$PROBE/rule/probe.md"
printf 'caf\xe9: a Latin-1 file about a synced account\n' > "$PROBE/unreadable/probe.md"
offer_hits="$(whole 0 offers_in "$PROBE" "$PROBE/offer")"
rule_hits="$(whole 0 offers_in "$PROBE" "$PROBE/rule")"
label="the scan flags an offer worded with a negation and passes the rule worded with one (two probe sentences)"
if [ -n "$offer_hits" ] && ! grep -qF "$STOPPED" <<< "$offer_hits" && [ -z "$rule_hits" ]; then
  pass "$label"
else
  fail "$label"
  printf '%s\n' "$offer_hits" "$rule_hits" | sed '/^$/d; s/^/       /'
fi
cut_scan="$(whole 0 offers_in "$PROBE" "$PROBE/unreadable")"
cut_walk="$(whole 0 offers_in "$PROBE" "$PROBE/rule" "$PROBE/no-such-skill")"
cut_grep="$(whole 1 grep -rl synced "$PROBE/no-such-folder")"
none_grep="$(whole 1 grep -rl no-such-text "$PROBE/rule")"
label="an answer cut short says so (the scan on a Latin-1 file and on a missing folder, grep on a missing folder);"
label+=" grep finding nothing: empty"
if grep -qF "$STOPPED offers_in exited 1:" <<< "$cut_scan" && grep -qF UnicodeDecodeError <<< "$cut_scan" &&
    grep -qF "$STOPPED offers_in exited 1:" <<< "$cut_walk" && grep -qF FileNotFoundError <<< "$cut_walk" &&
    grep -qF "$STOPPED grep exited 2:" <<< "$cut_grep" && [ -z "$none_grep" ]; then
  pass "$label"
else
  fail "$label"
  printf '%s\n' "$cut_scan" "$cut_walk" "$cut_grep" "$none_grep" | sed '/^$/d; s/^/       /'
fi
offers="$(whole 0 offers_in "$ROOT" "$MOODLE" "$GIBBON")"
if [ -z "$offers" ]; then
  pass "no sentence in either skill sets, or offers to set, a synced (db) account's password"
else
  fail "no sentence in either skill sets, or offers to set, a synced (db) account's password"
  printf '%s\n' "$offers" | sed 's/^/       /'
fi

said="$(whole 1 grep -rniE "(every|within) (five|5) minutes|will replace|can replace|replace any password" \
  "$MOODLE" "$GIBBON" --include='*.md' --include='*.sh' --include='*.php')"
# The matches that name a password or cron, and whole's lines when grep stopped part way (those start with "(" or two
# spaces; a match starts with its path)
claims="$(grep -iE '^[(]|^  |password|cron' <<< "$said")"
if [ -z "$claims" ]; then
  pass "neither skill says the task runs every five minutes or will replace a password the admin set"
else
  fail "neither skill says the task runs every five minutes or will replace a password the admin set"
  printf '%s\n' "$claims" | sed "s#^$ROOT/##; s/^/       /" | cut -c1-220
fi

echo
if [ "$FAILED" -eq 0 ]; then echo "All synced-user password checks passed."; else exit 1; fi
