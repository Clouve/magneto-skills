#!/bin/bash
# ============================================================================
# The gibbon and moodle skills' scripts/verify-health.sh against the stand-in
# ============================================================================
# While Gibbon's or Moodle's start is stopped at its install gate for Clouve
# support, or its first install runs, a stand-in answers on port 80 instead of
# the app (magneto's apps/<app>/image/standin, WORDS 34): GET of / and of the
# health check's paths get 200 and the page "<App> needs Clouve support" or
# "<App> is being set up", anything else 503 and the page's title as text, and
# every answer has the header X-Clouve-Standin: <app>. A stop leaves its note,
# /var/www/html/.clouve-state/needs-attention, with a reason= line.
# Before D503-350 gibbon's check took the stand-in's 200 on /index.php for
# Gibbon serving, and moodle's read its 503 on the login page as "maintenance
# mode?". For each app this checks, against a real HTTP server that answers as
# the stand-in does (tests/lib/standin-http/serve.py) and through the real curl:
#
#   - stopped, note readable: the check says "<App> is stopped, not starting:
#     <the note's reason>" (WORDS 32), fails, leaves the note as it was, and
#     prints none of the note's control characters and at most 1,000 of the
#     reason's characters, and hands the ssh that reads the note none of its
#     own stdin; moodle's runs no Moodle code (admin/cli/checks.php);
#   - stopped, no note: it says the app is stopped and how to read the note;
#   - being set up: it says so, reads no note and runs no Moodle code, and with
#     the schema still empty and no code copied yet, as early in a first
#     install, it reads none of the site's tables and ends AMBER (Moodle) or
#     with the set-up line its only failure (Gibbon) (D503-494);
#   - serving (no header): the checks as before;
#   - Gibbon serving with an empty gibbonLog (D504-31) or an old one (D504-40):
#     a note and exit 0, because nobody signs in on a new site or at a weekend;
#     no account at all, an install cut after its admin, or a table that can't
#     be read, fails;
#   - Gibbon's scheduled tasks that wait for the school's yes (D504-33): a note
#     with what the image's own command says of each, exit 0. An image without
#     that command is left alone: its gibbon-cron.sh starts tasks.
#
# Fakes, first on PATH: mysql (the scripts' queries, each recorded; with
# FAKE_SCHEMA=empty every query fails as on a schema with no table yet; FAKE_LOG
# is what gibbonLog's age reads as, and FAKE_PEOPLE the counts of accounts, of those
# that have signed in and of a cut install's sign, or "broken": that query fails)
# and mysqladmin, sshpass
# (plays the sibling: runs the remote command in a real bash with
# /var/www/html mapped to a temp folder, and records how many bytes of stdin
# it was handed), sudo (drops -n and -u), php (records
# the call) and clv-secret (records a call it shouldn't get). No Gibbon, Moodle,
# MySQL or ssh; python3 for the stand-in.
#
# Usage: bash tests/verify-health-standin.test.sh   (exit 0 = all pass)
# ============================================================================

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugins="$(cd "${here}/../plugins" && pwd)"
gibbon_script="${plugins}/gibbon/skills/gibbon/scripts/verify-health.sh"
moodle_script="${plugins}/moodle/skills/moodle/scripts/verify-health.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/verify-health-standin-test.XXXXXX")"
server_pid=""
stop_server() {
  if [ -n "${server_pid}" ]; then kill "${server_pid}" 2>/dev/null; wait "${server_pid}" 2>/dev/null; fi
  server_pid=""
}
trap 'stop_server; rm -rf "${work}"' EXIT

pass=0
fail=0
ok()  { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/       | /'; }
has()  { if grep -qF -- "$2" <<< "$3"; then ok "$1"; else bad "$1" "$3"; fi; }
lacks() { if grep -qF -- "$2" <<< "$3"; then bad "$1" "$3"; else ok "$1"; fi; }
same() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected: $2"$'\n'"actual:   $3"; fi; }

# The check for pipes into a grep that stops early (D501-415, D501-431): tests/lib/early-grep.sh says why.
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"
early_grep_check ok bad "${here}/verify-health-standin.test.sh" "${gibbon_script}" "${moodle_script}" ||
  bad "tests/lib/early-grep.sh is there and runs"

command -v python3 > /dev/null || { echo "python3 is needed for the stand-in" >&2; exit 2; }

bin="${work}/bin"
mkdir -p "${bin}"
cat > "${bin}/mysql" <<'FAKE'
#!/bin/bash
q=""
while [ "$#" -gt 0 ]; do
  case "$1" in --help) exit 0 ;; -e) shift; q="$1" ;; esac
  shift
done
printf 'mysql %s\n' "${q}" >> "${FAKE_CALLS}"
if [ "${FAKE_SCHEMA:-full}" = empty ]; then
  echo "ERROR 1146 (42S02): Table doesn't exist" >&2
  exit 1
fi
case "${q}" in
  *gibbonSetting*"name='version'"*)     echo "30.0.01" ;;
  *gibbonSetting*absoluteURL*)          echo "https://school.example" ;;
  *gibbonSchoolYear*)                   echo "1" ;;
  *gibbonLog*)                          [ "${FAKE_LOG:-1}" = broken ] && exit 1; echo "${FAKE_LOG:-1}" ;;
  *gibbonPerson*)                       [ "${FAKE_PEOPLE-5 3 0}" = broken ] && exit 1; echo "${FAKE_PEOPLE-5 3 0}" ;;
  *mdl_config*"name='version'"*)        echo "2026100500" ;;
  *maintenance_enabled*)                echo "0" ;;
  *timestart*)                          echo "$(( $(date +%s) - 30 ))" ;;
  *) echo "fake mysql: unexpected query: ${q}" >&2; exit 1 ;;
esac
FAKE
cat > "${bin}/mysqladmin" <<'FAKE'
#!/bin/bash
exit 0
FAKE
cat > "${bin}/sshpass" <<'FAKE'
#!/bin/bash
printf 'sshpass %s\n' "$*" >> "${FAKE_CALLS}"
[ "$1" = "-e" ] && shift
[ "$1" = "ssh" ] && shift
while [ "$#" -gt 0 ]; do
  case "$1" in -o) shift 2 ;; -*) shift ;; *) break ;; esac
done
shift
cmd="$*"
in="$(cat)"
printf 'sshpass-stdin %s %s\n' "${#in}" "${cmd}" >> "${FAKE_CALLS}"
map() { sed "s#/var/www/html#${FAKE_WWW}#g; s#/clouve/gibbon/installer#${FAKE_INSTALLER}#g"; }
printf '%s' "${in}" | map | env -i PATH="${FAKE_BIN}:/usr/bin:/bin" FAKE_CALLS="${FAKE_CALLS}" bash -c "$(printf '%s' "${cmd}" | map)"
FAKE
cat > "${bin}/sudo" <<'FAKE'
#!/bin/bash
while [ "$#" -gt 0 ]; do
  case "$1" in -n) shift ;; -u) shift 2 ;; *) break ;; esac
done
exec "$@"
FAKE
cat > "${bin}/php" <<'FAKE'
#!/bin/bash
printf 'php %s\n' "$*" >> "${FAKE_CALLS}"
exit 0
FAKE
cat > "${bin}/clv-secret" <<'FAKE'
#!/bin/bash
printf 'clv-secret %s\n' "$*" >> "${FAKE_CALLS}"
exit 2
FAKE
chmod 755 "${bin}"/*

REASON="config.php is gone, but this volume already holds a site, so it isn't installed again. An install would run \
the site's own files with the owner's password. Nothing was changed. Clouve support puts the missing piece back from \
the image, which keeps everything on the site."
ESC=$'\033'
LONG="${REASON} ${REASON} ${REASON} ${REASON} ${REASON}"

# run APP MODE NOTE [STDIN]: serves the stand-in in MODE (stopped, setup or serving), with NOTE (plain, ctl: its
# reason has control characters, long: its reason is over 1,000 characters, or none), runs APP's verify-health.sh
# with STDIN (default: nothing) on its stdin and sets OUT, RC, CALLS and NOTE_AFTER. With SCHEMA=empty set for the
# call, the site's database has no table yet and its code isn't copied (no version.php), as early in a first install.
run() {
  local app="$1" mode="$2" note="$3" title paths=() i
  case "${app}" in gibbon) title=Gibbon; paths=(/index.php) ;; moodle) title=Moodle ;; esac
  rm -rf "${work}/www" "${work}/port"; : > "${work}/calls"
  mkdir -p "${work}/www/public"
  [ "${SCHEMA:-full}" = empty ] || echo '$version  = 2026100500.00;' > "${work}/www/public/version.php"
  if [ "${note}" != none ]; then
    mkdir -m 700 "${work}/www/.clouve-state"
    local r="${REASON}"
    [ "${note}" = ctl ] && r="${ESC}[31m${REASON}${ESC}[0m"$'\r'
    [ "${note}" = long ] && r="${LONG}"
    printf 'reason=%s\nsince=2026-12-20T15:00:00Z\nfrom=\nto=\nkind=repair\nlast_good=2026-12-19T15:00:00Z\n' "${r}" \
      > "${work}/www/.clouve-state/needs-attention"
    chmod 600 "${work}/www/.clouve-state/needs-attention"
  fi
  # The image's installer folder. TASKS: what its gibbon-cron.sh prints, and TASKS_RC its status; "old" is an image from
  # before 5.0.4, whose gibbon-cron.sh takes no commands and starts tasks.
  rm -rf "${work}/installer"; mkdir "${work}/installer"
  printf '%s\n' '#!/bin/bash' 'printf "gibbon-cron.sh %s\n" "$*" >> "${FAKE_CALLS}"' \
    'cat "${0%/*}/tasks"; exit "$(cat "${0%/*}/tasks-rc")"' > "${work}/installer/gibbon-cron.sh"
  chmod 755 "${work}/installer/gibbon-cron.sh"
  printf '%s' "${TASKS-${QUIET}}" > "${work}/installer/tasks"; echo "${TASKS_RC:-0}" > "${work}/installer/tasks-rc"
  [ "${TASKS:-}" = old ] || : > "${work}/installer/gibbon-tasks.php"
  local before; before="$({ md5sum < "${work}/www/.clouve-state/needs-attention"; } 2>/dev/null)"
  python3 -I "${here}/lib/standin-http/serve.py" "${work}/port" "${mode}" "${app}" "${title}" ${paths[@]+"${paths[@]}"} &
  server_pid=$!
  for ((i = 0; i < 200; i++)); do [ -s "${work}/port" ] && break; sleep 0.1; done
  local port; port="$(cat "${work}/port" 2>/dev/null)"
  local common=(PATH="${bin}:${PATH}" FAKE_BIN="${bin}" FAKE_CALLS="${work}/calls" FAKE_WWW="${work}/www" FAKE_INSTALLER="${work}/installer"
    FAKE_SCHEMA="${SCHEMA:-full}" FAKE_LOG="${LOG_AGE:-1}" FAKE_PEOPLE="${PEOPLE-5 3 0}"
    NO_PROXY=127.0.0.1 no_proxy=127.0.0.1 http_proxy= HTTP_PROXY= CLOUVE_OPS_PASSWORD=test-ops-password)
  RC=0
  if [ "${app}" = gibbon ]; then
    OUT="$(env "${common[@]}" GIBBON_HOST="127.0.0.1:${port}" GIBBON_DB_HOST=db GIBBON_DB_PASSWORD=test-db-password \
      bash "${gibbon_script}" < <(printf '%s' "${4:-}") 2>&1)" || RC=$?
  else
    OUT="$(env "${common[@]}" MOODLE_HOST="127.0.0.1:${port}" MOODLE_DB_HOST=db MOODLE_DB_PASSWORD=test-db-password \
      MOODLE_DBTYPE=mariadb bash "${moodle_script}" < <(printf '%s' "${4:-}") 2>&1)" || RC=$?
  fi
  stop_server
  CALLS="$(cat "${work}/calls")"
  NOTE_AFTER="$({ md5sum < "${work}/www/.clouve-state/needs-attention"; } 2>/dev/null)"
  [ "${NOTE_AFTER}" = "${before}" ] && NOTE_AFTER=same
}

# What the image's command prints on a site where nothing waits, and on others.
QUIET="The site's time zone is Europe/London, where it is 09:05 now
The site has its own mail server, so what these tasks write reaches people
"
READ_TASKS="gibbon-cron.sh waiting"
READ_NOTE="sudo -n cat /var/www/html/.clouve-state/needs-attention"
HOWTO="a stand-in answers for it, and its note couldn't be read here. Read it with 'sudo cat \
/var/www/html/.clouve-state/needs-attention' over the clouve-ops channel"

echo "gibbon: stopped, with a note"
run gibbon stopped plain
has "it says Gibbon is stopped, with the note's reason (WORDS 32), as a failed check" \
  "✗ Gibbon is stopped, not starting: ${REASON}" "${OUT}"
lacks "... never that /index.php serves" "HTTP /index.php returns 200" "${OUT}"
same "... exits 1" 1 "${RC}"
has "... read the note over the clouve-ops channel with sudo" "${READ_NOTE}" "${CALLS}"
same "... and left it as it was" same "${NOTE_AFTER}"
lacks "... asked clv-secret for nothing (the deployment's settings were there)" "clv-secret" "${CALLS}"
run gibbon stopped ctl
has "a reason with control characters: printed without them" "✗ Gibbon is stopped, not starting: [31m${REASON}[0m" \
  "${OUT}"
lacks "... no escape character reaches the output" "${ESC}" "${OUT}"
run gibbon stopped long
has "a reason over 1,000 characters: its first 1,000" "✗ Gibbon is stopped, not starting: ${LONG:0:1000}" "${OUT}"
lacks "... and no more" "not starting: ${LONG:0:1001}" "${OUT}"
run gibbon stopped plain "text the caller left on stdin"
has "with text on the script's stdin: the ssh that reads the note gets none of it" \
  "sshpass-stdin 0 ${READ_NOTE}" "${CALLS}"
has "... and the check still says why" "✗ Gibbon is stopped, not starting: ${REASON}" "${OUT}"

echo "gibbon: stopped, no note"
run gibbon stopped none
has "it says Gibbon is stopped and how to read the note" "✗ Gibbon is stopped, not starting: ${HOWTO}" "${OUT}"
same "... exits 1" 1 "${RC}"

echo "gibbon: being set up"
run gibbon setup none
has "it says Gibbon is being set up" \
  "✗ Gibbon is being set up: its first install is running, and a stand-in answers until it ends" "${OUT}"
lacks "... never that /index.php serves" "HTTP /index.php returns 200" "${OUT}"
lacks "... reads no note" "needs-attention" "${CALLS}"
same "... exits 1" 1 "${RC}"
SCHEMA=empty run gibbon setup none
same "with the schema still empty (D503-494): the set-up line is the only failure" \
  "1|  ✗ Gibbon is being set up" "$(grep -c '✗' <<< "${OUT}")|$(grep '✗' <<< "${OUT}" | sed 's/:.*//')"
same "... checks 3 to 6 say they weren't run" 4 "$(grep -c 'not checked, the first install is running' <<< "${OUT}")"
has "... and the count says so" "1 passed, 1 failed, 4 not checked" "${OUT}"
lacks "... it reads none of the site's tables" "mysql SELECT" "${CALLS}"
same "... exits 1" 1 "${RC}"

echo "gibbon: serving"
run gibbon serving none
has "the probe passes as before" "✓ HTTP /index.php returns 200 (got 200)" "${OUT}"
lacks "... with no word of a stop" "stopped" "${OUT}"
lacks "... reads no note" "needs-attention" "${CALLS}"
same "... exits 0" 0 "${RC}"
has "... all six checks pass" "6 passed, 0 failed" "${OUT}"

has "... it asked the image which scheduled tasks wait" "${READ_TASKS}" "${CALLS}"
lacks "... none does, and the zone is the school's: it says nothing of them" "scheduled" "${OUT}"

echo "gibbon: serving, with scheduled tasks that wait for the school's yes (D504-33)"
LIBRARY="library_overdueNotification, daily at 7 AM: it would write to 30 people about 45 overdue library items, every day until they are back, weekends too"
STALE="userAdmin_removeStaleNotifications, daily at 1 AM: it would delete 391 notices older than 3 months for good, 391 of them unread"
TASKS="${QUIET}${STALE}
${LIBRARY}" run gibbon serving none
has "a note says how many wait, that it's the school's choice, and where the steps are" \
  "- 2 scheduled tasks wait for the school's yes. That is a choice, not a fault: playbooks/scheduled-tasks.md says how to ask, and never turn one on to clear this note" "${OUT}"
has "... with what each would do today" "    ${STALE}" "${OUT}"
has "... the last line too, though no newline ends it" "    ${LIBRARY}" "${OUT}"
has "... and whether mail leaves the site" "    The site has its own mail server, so what these tasks write reaches people" "${OUT}"
lacks "... a zone that somebody chose gets no note" "time zone" "${OUT}"
has "... the count has one note" "6 passed, 0 failed, 1 note" "${OUT}"
same "... exits 0" 0 "${RC}"
has "... the ssh that asks gets none of the script's stdin" "sshpass-stdin 0 " "${CALLS}"
lacks "... and it turned nothing on" "gibbon-cron.sh on" "${CALLS}"
TASKS="${QUIET}${LIBRARY}" LOG_AGE=72 run gibbon serving none
has "one task: the note's words fit it" "- 1 scheduled task waits for the school's yes." "${OUT}"
has "with an old gibbonLog too: two notes" "5 passed, 0 failed, 2 notes" "${OUT}"
ZONE_NOTE="The site's time zone is America/Los_Angeles, where it is 01:05 now. A site has it when nobody chose one. If the school is somewhere else, its scheduled mail goes out at the wrong hour: an administrator changes it in Gibbon, under Admin, System Admin, System Settings"
TASKS="${ZONE_NOTE}
The site has its own mail server, so what these tasks write reaches people
" run gibbon serving none
has "a zone that nobody chose: a note (D504-50)" "- ${ZONE_NOTE}" "${OUT}"
has "... as the only one" "6 passed, 0 failed, 1 note" "${OUT}"
COPY_NOTE="This site is a copy of org-2-tkt-1 and has its people, so every scheduled task waits here until it is turned on"
TASKS="${QUIET}${COPY_NOTE}
${LIBRARY}" run gibbon serving none
has "a copy of another site: a note says of which (D504-47)" "- ${COPY_NOTE}" "${OUT}"
has "... beside the one for the tasks" "6 passed, 0 failed, 2 notes" "${OUT}"
# Inside each kind of line: a line that starts with one fits none of the script's patterns, so it would prove nothing.
TASKS="The site has ${ESC}[31mits own mail server
This site is a copy of ${ESC}[31morg-2-tkt-1
${LIBRARY/: /: ${ESC}[31m}" run gibbon serving none
lacks "control characters in the answer: no escape character reaches the output" "${ESC}" "${OUT}"
has "... a task's line is printed without them" "    ${LIBRARY/: /: [31m}" "${OUT}"
has "... the line on mail" "    The site has [31mits own mail server" "${OUT}"
has "... and the copy's note" "- This site is a copy of [31morg-2-tkt-1" "${OUT}"
TASKS=old run gibbon serving none
lacks "an image from before 5.0.4, whose script starts tasks: it is never run" "gibbon-cron.sh" "$(grep -v '^sshpass' <<< "${CALLS}")"
has "... and the check says nothing of it" "6 passed, 0 failed" "${OUT}"
lacks "... as a note either" "note" "${OUT}"
TASKS="" TASKS_RC=1 run gibbon serving none
has "the command can't answer: a note says so" "- which scheduled tasks wait couldn't be read over the clouve-ops channel" "${OUT}"
same "... exits 0" 0 "${RC}"
TASKS="${QUIET}${LIBRARY}" run gibbon stopped plain
lacks "a stopped site isn't asked for its tasks" "${READ_TASKS}" "${CALLS}"
TASKS="${QUIET}${LIBRARY}" run gibbon setup none
lacks "nor is one being set up" "${READ_TASKS}" "${CALLS}"

echo "gibbon: serving, with an empty gibbonLog (D504-31)"
LOG_AGE=NULL PEOPLE="1 0 0" run gibbon serving none
has "nobody has signed in yet: a note says so" \
  "- gibbonLog is empty: nobody has signed in yet, which is normal on a new site" "${OUT}"
lacks "... no check fails" "✗" "${OUT}"
has "... the count has the note" "5 passed, 0 failed, 1 note" "${OUT}"
same "... exits 0" 0 "${RC}"
# Accounts are gibbonPerson's rows, and Gibbon sets lastTimestamp at a sign-in and never clears it. The third number is
# the image's own sign of a cut first install (install-record.sh, gibbon_finish_cut_install).
has "... it asked for the accounts, for those that have signed in and for a cut install's sign, at once" \
  "SELECT CONCAT(COUNT(*), ' ', COUNT(lastTimestamp), ' ', (SELECT COUNT(*) FROM gibbonSetting WHERE scope='System' AND name='registerGibbonSupport' AND value='')) FROM gibbonPerson;" "${CALLS}"
LOG_AGE=NULL PEOPLE="25 3 0" run gibbon serving none
has "people have signed in: a note says that an admin can clear the log" \
  "- gibbonLog is empty although people have signed in. An admin can clear it in Gibbon, under System Admin, View Logs. If the school is open, check that people can sign in" "${OUT}"
has "... the count has the note" "5 passed, 0 failed, 1 note" "${OUT}"
same "... exits 0" 0 "${RC}"

echo "gibbon: serving, with an old gibbonLog (D504-40)"
for age in "24 24 hours" "47 47 hours" "48 2 days" "72 3 days" "9999 416 days"; do
  LOG_AGE="${age%% *}" run gibbon serving none
  has "last entry ${age%% *} hours ago: a note with its age" \
    "- gibbonLog's last entry is ${age#* } old. Most of its entries are sign-ins, so a weekend or a holiday looks like this. If the school is open, check that people can sign in" "${OUT}"
  has "... the count has the note" "5 passed, 0 failed, 1 note" "${OUT}"
  same "... exits 0" 0 "${RC}"
done
# In a shell with no locale printf writes \u2713 as it stands.
LC_ALL=C LOG_AGE=72 run gibbon serving none
has "with no locale set: the marks are still marks" "✓ exactly one gibbonSchoolYear is Current" "${OUT}"
for age in 0 23; do
  LOG_AGE="${age}" run gibbon serving none
  has "last entry ${age} hours ago: the check passes" "✓ gibbonLog has activity within last 24h (last: ${age}h ago)" "${OUT}"
  has "... with no note" "6 passed, 0 failed" "${OUT}"
done

# A first install that was cut before it made the admin, on an image from before 5.0.3: Gibbon serves its sign-in page,
# and nobody can ever sign in.
echo "gibbon: serving, with no accounts"
for age in NULL 2 72; do
  LOG_AGE="${age}" PEOPLE="0 0 1" run gibbon serving none
  has "log ${age}: the check fails and says why" \
    "✗ Gibbon has no accounts, so nobody can sign in. Its first install didn't finish, or its accounts were deleted. Ask Clouve support" "${OUT}"
  has "... as the only failure" "5 passed, 1 failed" "${OUT}"
  lacks "... with no note" "note" "${OUT}"
  same "... exits 1" 1 "${RC}"
done

LOG_AGE=9999 PEOPLE="0 0 0" run gibbon serving none
has "a finished site whose accounts are gone: the same line" "✗ Gibbon has no accounts, so nobody can sign in." "${OUT}"
same "... exits 1" 1 "${RC}"

# A first install that was cut after it made the admin and before its last settings, on an image from before 5.0.3: the
# admin can sign in, and the school's name, country and time zone are gibbon.sql's. No log entry makes it whole.
echo "gibbon: serving, with a first install cut after its admin"
for state in "NULL 1 0" "2 1 1" "72 1 1" "NULL 4 2"; do
  LOG_AGE="${state%% *}" PEOPLE="${state#* } 1" run gibbon serving none
  has "log ${state%% *}, accounts and sign-ins ${state#* }: the check fails and says why" \
    "✗ Gibbon's first install was cut before it wrote all of its settings. Clouve support can finish it" "${OUT}"
  has "... as the only failure" "5 passed, 1 failed" "${OUT}"
  lacks "... with no note" "note" "${OUT}"
  same "... exits 1" 1 "${RC}"
done

echo "gibbon: serving, with a table that can't be read"
for people in broken "" "1" "5 3"; do
  LOG_AGE=NULL PEOPLE="${people}" run gibbon serving none
  has "gibbonPerson (${people:-nothing}): the check fails" "✗ gibbonPerson can be read" "${OUT}"
  has "... as the only failure" "5 passed, 1 failed" "${OUT}"
  same "... exits 1" 1 "${RC}"
done
LOG_AGE=broken run gibbon serving none
has "gibbonLog: the check fails" "✗ gibbonLog can be read" "${OUT}"
has "... as the only failure" "5 passed, 1 failed" "${OUT}"
same "... exits 1" 1 "${RC}"

echo "moodle: stopped, with a note"
run moodle stopped plain
has "it says Moodle is stopped, with the note's reason (WORDS 32), as a FAIL" \
  "FAIL Moodle is stopped, not starting: ${REASON}" "${OUT}"
lacks "... never maintenance mode" "maintenance mode?" "${OUT}"
lacks "... runs none of Moodle's code (admin/cli/checks.php)" "checks.php" "${CALLS}"
has "... and says why that check didn't run" "WARN not run: a stand-in answers instead of Moodle" "${OUT}"
same "... exits 3 (RED)" 3 "${RC}"
has "... read the note over the clouve-ops channel with sudo" "${READ_NOTE}" "${CALLS}"
same "... and left it as it was" same "${NOTE_AFTER}"
lacks "... asked clv-secret for nothing (the deployment's settings were there)" "clv-secret" "${CALLS}"
run moodle stopped ctl
lacks "a reason with control characters: no escape character reaches the output" "${ESC}" "${OUT}"
run moodle stopped long
has "a reason over 1,000 characters: its first 1,000" "FAIL Moodle is stopped, not starting: ${LONG:0:1000}" "${OUT}"
lacks "... and no more" "not starting: ${LONG:0:1001}" "${OUT}"
run moodle stopped plain "text the caller left on stdin"
has "with text on the script's stdin: the ssh that reads the note gets none of it" \
  "sshpass-stdin 0 ${READ_NOTE}" "${CALLS}"
has "... and the check still says why" "FAIL Moodle is stopped, not starting: ${REASON}" "${OUT}"

echo "moodle: stopped, no note"
run moodle stopped none
has "it says Moodle is stopped and how to read the note" "FAIL Moodle is stopped, not starting: ${HOWTO}" "${OUT}"
same "... exits 3 (RED)" 3 "${RC}"

echo "moodle: being set up"
run moodle setup none
has "it says Moodle is being set up, as a WARN" \
  "WARN Moodle is being set up: its first install is running, and a stand-in answers until it ends" "${OUT}"
lacks "... never maintenance mode" "maintenance mode?" "${OUT}"
lacks "... runs none of Moodle's code" "checks.php" "${CALLS}"
lacks "... reads no note" "needs-attention" "${CALLS}"
same "... exits 2 (AMBER)" 2 "${RC}"
SCHEMA=empty run moodle setup none
lacks "with the schema still empty and no code yet (D503-494): no FAIL" "FAIL" "${OUT}"
same "... steps 2 to 6 say they weren't run" 5 "$(grep -c 'WARN not checked: the first install is running' <<< "${OUT}")"
has "... Overall: AMBER" "Overall: AMBER (one or more WARN)" "${OUT}"
lacks "... it reads none of the site's tables" "mysql SELECT" "${CALLS}"
lacks "... nor the code over ssh" "bash -s" "${CALLS}"
same "... exits 2 (AMBER)" 2 "${RC}"

echo "moodle: serving"
run moodle serving none
has "the probe passes as before" "OK   200" "${OUT}"
has "... and Moodle's own checks run" "checks.php" "${CALLS}"
lacks "... reads no note" "needs-attention" "${CALLS}"
same "... exits 0 (GREEN)" 0 "${RC}"

echo
echo "verify-health-standin: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
