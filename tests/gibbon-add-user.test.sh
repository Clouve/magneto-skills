#!/usr/bin/env bash
# The gibbon skill has an "add a user" playbook, and it starts with Gibbon's own form
# (#39, release 4.5.3, 2026-11-02).
#
# On the Education Kit shoot the assistant had no playbook for adding a person, so it
# wrote a raw gibbonPerson insert: about 50 NOT NULL columns set to '', a password hash
# made by hand and a status-log row guessed from the schema. Gibbon's own form (User
# Admin, Manage Users, Add) fills every column, hashes the password and writes the
# log itself. A SQL path ships only once it has been checked against Gibbon 30's own
# add script, which this release couldn't read, so the playbook has none.
#
# Fails when:
#   - playbooks/add-a-user.md is missing, or SKILL.md or reference/README.md doesn't
#     link it;
#   - the playbook's first path isn't Gibbon's form;
#   - the playbook writes to gibbonPerson or sets a password hash (an unchecked SQL path);
#   - a SQL write in the playbook comes before its backup step;
#   - a mysql command gets the password any way but MYSQL_PWD in the two-part form;
#   - the playbook doesn't keep passwords out of the chat;
#   - it doesn't tell an Education Kit admin that Moodle's sync is off there, with a
#     pointer to the moodle skill.
#
# And, from the 4.5.3 reviews:
#   - a username typed by the admin goes into SQL as a quoted string, where a quote,
#     a backslash or a `;` in it could change the query: it goes in as a hex literal
#     (CONVERT(X'...' USING utf8mb3));
#   - a write to gibbonPerson spread over two lines of a code block (INSERT INTO on one,
#     the table on the next; UPDATE gibbonPerson, then SET) slips past: each code
#     block's lines are joined before the scan, and the backup step is a fenced
#     invocation of scripts/backup.sh, not a link in the prose;
#   - the Education Kit section sends the new person's Moodle password through a flow
#     that makes the assistant generate and pass on a password (the moodle skill's
#     rotate-admin-credentials playbook or its principle 12), says that Moodle replaces a
#     password set "any other way", or doesn't say that only students and staff with
#     status Full get a Moodle account (never a parent);
#   - the Education Kit section loses its "Never set, ask for or show" sentence about the
#     Moodle password, or has the assistant make a password (openssl rand, pwgen,
#     /dev/urandom, "generate") or say what one is (re-review N4b);
#   - the playbook says a SQL path is still to come.
#
# And, from release 5.0.5 (D505-10): Moodle's sync script prints a deprecation notice on every run and then syncs. In a
# rehearsal the assistant read the notice as "it did nothing" and synced a second time. So this fails when the
# playbook's Education Kit section or the moodle skill's line on the sync (reference/changes-in-5.3.md):
#   - doesn't quote the notice in Moodle's own words, say that it is expected, and say that exit 0 means the sync ran;
#   - doesn't rule out a second sync, by the script or the scheduled task;
#   - doesn't say that on any other exit the sync didn't run or didn't finish, with two of the messages as examples.
# Exit 0 doesn't mean that the new person has an account: the sync passes over a username that it can't use and says
# nothing. So it also fails when the Education Kit section:
#   - doesn't say to run the script once, or says anywhere to run it again;
#   - says "done" before it has read the account's `auth` and `suspended` in Moodle, or doesn't say what each result means;
#   - reads that account with a comparison that MySQL refuses on some of Moodle's collations (CONVERT ... USING);
#   - doesn't look first whether Moodle's own scheduled sync is switched on, as it is in kits made from release 5.0.5 on
#     (D505-60), where the script only refuses (exit 1); doesn't give the time of its next run, or that task as the way
#     to have the account now; or has the task switched off. The task exits 0 when the plugin is off, so it says that too;
#   - doesn't say, before the person is added, which characters Moodle takes in a username. A kit from before release
#     5.0.5 hands a capital letter on and Moodle refuses it, a newer one gives it in lower case (D505-56), so the text has
#     to be right on both.
#
# Run: bash tests/gibbon-add-user.test.sh

set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
SKILL_DIR="$ROOT/plugins/gibbon/skills/gibbon"
PLAYBOOK="$SKILL_DIR/playbooks/add-a-user.md"
MOODLE_53="$ROOT/plugins/moodle/skills/moodle/reference/changes-in-5.3.md"

FAILED=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=1; }

if [ ! -f "$PLAYBOOK" ]; then
  fail "playbooks/add-a-user.md exists"
  echo
  exit 1
fi
pass "playbooks/add-a-user.md exists"

if grep -qF '](playbooks/add-a-user.md)' "$SKILL_DIR/SKILL.md"; then
  pass "SKILL.md links the playbook"
else
  fail "SKILL.md links the playbook"
fi
if grep -qF '](../playbooks/add-a-user.md)' "$SKILL_DIR/reference/README.md"; then
  pass "reference/README.md links the playbook"
else
  fail "reference/README.md links the playbook"
fi

first_path="$(grep -m1 -E '^## Path' "$PLAYBOOK" || true)"
if [ -n "$first_path" ] && grep -qi 'form' <<< "$first_path"; then
  pass "the first path is Gibbon's own form ($first_path)"
else
  fail "the first path is Gibbon's own form (first path heading: ${first_path:-none})"
fi

# code_blocks: each fenced code block of the playbook on one line, as "<first line>: <text>", with
# the block's lines joined by spaces. Only code counts: the prose may warn against an insert.
code_blocks() {
  awk '/^[[:space:]]*```/ {
         if (fence && text != "") print start ": " text
         fence = !fence; text = ""; next
       }
       fence { if (text == "") start = NR; text = text " " $0 }' "$PLAYBOOK"
}

unchecked="$(code_blocks | awk '{ t = tolower($0) }
  t ~ /(insert|replace)[[:space:]]+(into[[:space:]]+)?`?gibbonperson`?([[:space:](]|$)|update[[:space:]]+`?gibbonperson`?([[:space:]]|$)|passwordstrong/ { print }')"
if [ -z "$unchecked" ]; then
  pass "no unchecked SQL path: nothing writes to gibbonPerson or sets a password hash"
else
  fail "no unchecked SQL path: nothing writes to gibbonPerson or sets a password hash"
  printf '%s\n' "$unchecked" | cut -c1-200 | sed 's/^/       /'
fi

# SQL writes in code blocks, by the block's first line; the backup step is the first code
# block that runs scripts/backup.sh (a link to it in the prose doesn't count).
writes="$(code_blocks | awk 'toupper($0) ~ /(^|[^A-Z_])(INSERT|UPDATE|DELETE|REPLACE|ALTER|DROP|TRUNCATE|CREATE)[[:space:]]/ { print $1 + 0 }')"
backup_line="$(code_blocks | awk -F': ' 'index($0, "scripts/backup.sh") { print $1 + 0; exit }')"
early=""
for n in $writes; do
  if [ -z "$backup_line" ] || [ "$n" -lt "$backup_line" ]; then early+=" $n"; fi
done
if [ -z "$early" ]; then
  pass "every SQL write comes after the backup step ($(wc -w <<< "$writes") writes)"
else
  fail "every SQL write comes after the backup step (lines:$early)"
fi

mysql_lines="$(grep -nE '(^|[[:space:]])mysql[[:space:]]' "$PLAYBOOK" || true)"
bad_pwd="$(grep -vE 'MYSQL_PWD="\$\{(GIBBON|MOODLE)_DB_PASSWORD:-\$\(clv-secret \1_DB_PASSWORD\)\}" mysql -h "\$\1_DB_HOST"' <<< "$mysql_lines" | grep -E '^[0-9]+:[[:space:]]*(MYSQL_PWD|mysql)' || true)"
argv_pwd="$(grep -nE 'mysql[^|]*[[:space:]](-p[^[:space:]]|--password)' "$PLAYBOOK" || true)"
if [ -n "$mysql_lines" ] && [ -z "$bad_pwd" ] && [ -z "$argv_pwd" ]; then
  pass "each mysql command gets the password in MYSQL_PWD, in the two-part form"
else
  fail "each mysql command gets the password in MYSQL_PWD, in the two-part form"
  printf '%s\n' "${bad_pwd}${argv_pwd}" | sed '/^$/d; s/^/       /'
fi

if grep -qiE "password[^.]*(never|not|isn't)[^.]*chat|chat[^.]*(never|not)[^.]*password" "$PLAYBOOK"; then
  pass "the playbook keeps passwords out of the chat"
else
  fail "the playbook keeps passwords out of the chat"
fi

if grep -qF 'Education Kit' "$PLAYBOOK" && grep -qiE 'moodle skill|plugins/moodle' "$PLAYBOOK" \
  && grep -qiE 'sync' "$PLAYBOOK"; then
  pass "the playbook tells an Education Kit admin about Moodle's sync and points to the moodle skill"
else
  fail "the playbook tells an Education Kit admin about Moodle's sync and points to the moodle skill"
fi

# A username the admin typed reaches SQL only as a hex literal.
quoted="$(code_blocks | grep -iE "username[[:space:]]*(=|like)[[:space:]]*'" || true)"
hexed="$(code_blocks | grep -cE "username[[:space:]]*=[[:space:]]*CONVERT\(X'" || true)"
if [ -z "$quoted" ] && [ "$hexed" -ge 2 ]; then
  pass "a typed username reaches SQL only as a hex literal ($hexed queries)"
else
  fail "a typed username reaches SQL only as a hex literal (hex: $hexed)"
  printf '%s\n' "$quoted" | cut -c1-200 | sed '/^$/d; s/^/       /'
fi

# The Education Kit section, from its heading to the next one.
kit="$(awk '/^## / { inkit = ($0 ~ /Education Kit/) } inkit' "$PLAYBOOK")"
if grep -qiE 'rotate-admin-credentials|principle 12|set it the way' <<< "$kit"; then
  fail "the Education Kit section doesn't hand the Moodle password to a flow that makes the assistant set one"
else
  pass "the Education Kit section doesn't hand the Moodle password to a flow that makes the assistant set one"
fi
if grep -qiE 'any other way' <<< "$kit"; then
  fail "the Education Kit section doesn't claim Moodle replaces a password set any other way"
else
  pass "the Education Kit section doesn't claim Moodle replaces a password set any other way"
fi
if grep -qiE "never set, ask for or show[^.]*moodle password" <<< "$kit"; then
  pass "the Education Kit section says never to set, ask for or show the new person's Moodle password"
else
  fail "the Education Kit section says never to set, ask for or show the new person's Moodle password"
fi
made="$(grep -oiE "openssl[[:space:]]+rand|pwgen|/dev/urandom|\bgenerat(e|es|ed|ing)\b[^.]*password|what (it|the password) is" <<< "$kit" || true)"
if [ -z "$made" ]; then
  pass "the Education Kit section never has the assistant make a password or say what one is"
else
  fail "the Education Kit section never has the assistant make a password or say what one is"
  printf '%s\n' "$made" | sed 's/^/       /'
fi
if grep -qF 'Full' <<< "$kit" && grep -qiE 'parent' <<< "$kit" && grep -qiE 'Expected' <<< "$kit"; then
  pass "the Education Kit section says only Full students and staff get Moodle (parents never; Expected once Full)"
else
  fail "the Education Kit section says only Full students and staff get Moodle (parents never; Expected once Full)"
fi

# The sync script's notice, word for word as public/auth/db/cli/sync_users.php prints it (Moodle 5.2 and 5.3).
NOTICE='[AUTH DB] The sync users cron has been deprecated. Please use the scheduled task instead.'
# says_synced WHERE TEXT: TEXT tells the assistant what the notice means
says_synced() {
  if grep -qF -- "$NOTICE" <<< "$2" && grep -qiE 'notice is expected' <<< "$2" \
    && grep -qiE 'exits 0,? the sync ran' <<< "$2"; then
    pass "$1 quotes the sync's deprecation notice, and says it is expected and the sync ran"
  else
    fail "$1 quotes the sync's deprecation notice, and says it is expected and the sync ran"
  fi
  if grep -qiE "(don't run|second one, with)[^.]*scheduled task" <<< "$2"; then
    pass "$1 rules out a second sync, by the scheduled task too"
  else
    fail "$1 rules out a second sync, by the scheduled task too"
  fi
  if grep -qiE "on any other exit the sync didn't run or didn't finish" <<< "$2" \
    && grep -qE '"the cron execution has been aborted" \(exit 1\)' <<< "$2" \
    && grep -qE '"auth_db plugin is disabled" \(exit 2\)' <<< "$2" && ! grep -qiE 'only when it says' <<< "$2"; then
    pass "$1 says that any other exit means no full sync, with two messages as examples"
  else
    fail "$1 says that any other exit means no full sync, with two messages as examples"
  fi
}
says_synced "the Education Kit section" "$kit"
moodle_sync="$(grep -F 'sync_users.php' "$MOODLE_53" || true)"
says_synced "the moodle skill's text on the sync" "$moodle_sync"
if grep -qiE 'look for the account before you call it done' <<< "$moodle_sync"; then
  pass "the moodle skill's text on the sync has the account looked up before \"done\""
else
  fail "the moodle skill's text on the sync has the account looked up before \"done\""
fi
if grep -qF "Moodle's own form clears \`create_password\`" <<< "$moodle_sync"; then
  pass "the moodle skill's text names what the password form clears"
else
  fail "the moodle skill's text names what the password form clears"
fi

# check WHAT COMMAND...: pass when the command succeeds
check() { local what="$1"; shift; if "$@"; then pass "the Education Kit section $what"; else fail "the Education Kit section $what"; fi; }
in_kit() { grep -qE -- "$1" <<< "$kit"; }
# The first line of the section that has TEXT, or nothing
kit_line() { grep -nE -m1 -- "$1" <<< "$kit" | cut -d: -f1; }

check "says to run the script once" in_kit 'Run the script once\.'
# "Don't run it again" is the rule; any other "run ... again" or "sync again" breaks it.
again="$(sed -E "s/[Dd]on't (run it|sync) again//g" <<< "$kit" | grep -oiE '(run|sync|start)[^.]{0,40} (again|a second time|once more)' || true)"
no_again() { [ -z "$again" ] && in_kit "Don't run it again"; }
check "never says to run the sync again" no_again

LOOK="SELECT username, auth, suspended FROM mdl_user WHERE username = _utf8mb4 X'"
# "Done" comes after the look-up, and only for the synced account that isn't suspended
done_last() {
  local look first
  look="$(kit_line "$LOOK")"; first="$(kit_line "(it's|is) done")"
  [ -n "$look" ] && [ -n "$first" ] && [ "$first" -gt "$look" ] \
    && [ "$(grep -cE "(it's|is) done" <<< "$kit")" -eq 1 ] \
    && grep -qE "^- \*\*\`auth\` is \`db\` and \`suspended\` is \`0\`:\*\*.*it's done" <<< "$kit"
}
check "looks the account up in Moodle, with its auth and suspended, before it says \"done\"" done_last
check "says that exit 0 doesn't mean the person has an account" in_kit "Exit 0 doesn't mean that the new person has an account"
no_convert() { ! grep -qE 'mdl_user.*CONVERT\(' <<< "$kit"; }
check "reads the account in a way every collation of Moodle's takes" no_convert
results() {
  in_kit '^- \*\*`auth` is anything else:\*\*.*(another|different) username' \
    && in_kit "^- \*\*\`auth\` is \`db\` and \`suspended\` is \`1\`:\*\*.*isn't in Gibbon's" \
    && in_kit '^- \*\*No row:\*\*.*on some kits one capital letter is enough'
}
check "says what each other result means" results
check "knows an account in lower case for a username with capitals" \
  in_kit '^- \*\*`auth` is `db` and `suspended` is `0`:\*\*.*lower case here and have capitals in Gibbon'
# The rule for the username is among the preconditions, so it is read before the form is filled in.
before="$(awk '/^## / { on = /^## Preconditions/ } on' "$PLAYBOOK")"
username_rule() {
  grep -qF "In the Education Kit, use only lowercase letters, digits, \`-\`, \`_\`, \`.\` and \`@\` in a" <<< "$before" \
    && grep -qF 'and on some kits a capital letter too' <<< "$before"
}
if username_rule; then pass "the preconditions name the characters Moodle takes in a username"; else
  fail "the preconditions name the characters Moodle takes in a username"; fi
looks_first() {
  local list script; list="$(kit_line '^php admin/cli/scheduled_task.php --list$')"; script="$(kit_line 'sync_users\.php')"
  [ -n "$list" ] && [ -n "$script" ] && [ "$list" -lt "$script" ]
}
check "looks whether Moodle runs the sync by itself, before it names the script" looks_first
on="$(grep -E '^- \*\*A date and time:\*\*' <<< "$kit")"
off="$(grep -E '^- \*\*`Task disabled`:\*\*' <<< "$kit")"
task_on() {
  grep -qF 'Tell the admin when.' <<< "$on" && ! grep -qF 'sync_users.php' <<< "$on" \
    && grep -qF "with their go-ahead, run that task once now: \`php admin/cli/scheduled_task.php --execute='\\auth_db\\task\\sync_users'\`" <<< "$on" \
    && grep -qF '"auth_db plugin is disabled", it did nothing, though it exits 0' <<< "$on"
}
check "with the sync on, gives the time, and runs the task itself only when the admin wants it sooner" task_on
task_off() { grep -qF 'With their go-ahead' <<< "$off" && grep -qF 'public/auth/db/cli/sync_users.php' <<< "$off" && ! grep -qF -- '--execute' <<< "$off"; }
check "with the sync off, runs the script with the admin's go-ahead" task_off
due="$(grep -E '^- \*\*`ASAP`, inside an HTML tag:\*\*' <<< "$kit")"
task_due() { grep -qF 'within about five minutes' <<< "$due" && grep -qF 'run nothing, and look the person up after that' <<< "$due" && ! grep -qE -- '--execute|sync_users\.php' <<< "$due"; }
check "with the sync due (ASAP), waits for Moodle's cron and runs nothing" task_due
gone="$(grep -E '^- \*\*`Plugin disabled`:\*\*' <<< "$kit")"
plugin_off() {
  grep -qF 'Run nothing, and tell the admin.' <<< "$gone" && grep -qF 'They can switch it on again under **Site administration > Plugins > Authentication > Manage authentication**' <<< "$gone" \
    && ! grep -qE -- '--execute|sync_users\.php' <<< "$gone"
}
check "with External Database off (Plugin disabled), runs nothing and leaves it to the admin" plugin_off
never_off() { ! grep -qiE 'switch(es)? (it|the task|the sync) off|--(disable|enable)' <<< "$kit" && grep -E 'has been aborted' <<< "$kit" | grep -qF 'Leave the script'; }
check "never switches the scheduled sync off or on, and leaves the script when it refuses" never_off
warns() { [ "$(kit_line 'also suspends the synced Moodle accounts')" -lt "$(kit_line 'Run the script once')" ] && in_kit '^As the task or as the script, the sync makes .*say that before you run it'; }
check "says of both ways whom the sync suspends, before it is run" warns

# What the kit's views look like is Clouve's: Moodle reads moodleShortName from moodleCourse (D505-60), so a page that has
# the assistant make that view again without it would stop Moodle from making courses.
TROUBLE="$SKILL_DIR/reference/troubleshooting.md"
check "and the troubleshooting page says what the list can say" grep -qF 'That is a time, or `ASAP` for one that is due. `Task disabled` means that nothing runs by itself, and `Plugin disabled` that somebody switched External Database off' "$TROUBLE"
no_views() { ! grep -rqiE 'CREATE (OR REPLACE )?VIEW' "$SKILL_DIR" --include='*.md'; }
if no_views; then pass "no page of the skill has the assistant make one of the kit's views"; else fail "no page of the skill has the assistant make one of the kit's views"; fi
last_year="$(awk "/^## 11\. / { on = 1; next } /^## / { on = 0 } on" "$TROUBLE")"
says_year() {
  grep -qF "Don't replace the views." <<< "$last_year" && grep -qF 'SELECT name, status FROM gibbonSchoolYear' <<< "$last_year" \
    && grep -qF "SHOW COLUMNS FROM moodleCourse LIKE 'moodleShortName'" <<< "$last_year" && grep -qF 'support ticket' <<< "$last_year"
}
if says_year; then pass "troubleshooting.md looks at the year, the syncs and the short name when Moodle shows last year's courses"; else
  fail "troubleshooting.md looks at the year, the syncs and the short name when Moodle shows last year's courses"; fi

if grep -qiE "hasn't been done yet|ships only after" "$PLAYBOOK"; then
  fail "the playbook doesn't say a SQL path is still to come"
else
  pass "the playbook doesn't say a SQL path is still to come"
fi

echo
if [ "$FAILED" -eq 0 ]; then echo "All gibbon add-a-user checks passed."; else exit 1; fi
