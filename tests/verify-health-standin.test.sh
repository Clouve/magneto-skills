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
#   - serving (no header): the checks as before.
#
# Fakes, first on PATH: mysql (the scripts' queries, each recorded; with
# FAKE_SCHEMA=empty every query fails as on a schema with no table yet) and
# mysqladmin, sshpass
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
  *gibbonLog*)                          echo "1" ;;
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
map() { sed "s#/var/www/html#${FAKE_WWW}#g"; }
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
  local before; before="$({ md5sum < "${work}/www/.clouve-state/needs-attention"; } 2>/dev/null)"
  python3 -I "${here}/lib/standin-http/serve.py" "${work}/port" "${mode}" "${app}" "${title}" ${paths[@]+"${paths[@]}"} &
  server_pid=$!
  for ((i = 0; i < 200; i++)); do [ -s "${work}/port" ] && break; sleep 0.1; done
  local port; port="$(cat "${work}/port" 2>/dev/null)"
  local common=(PATH="${bin}:${PATH}" FAKE_BIN="${bin}" FAKE_CALLS="${work}/calls" FAKE_WWW="${work}/www"
    FAKE_SCHEMA="${SCHEMA:-full}"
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
