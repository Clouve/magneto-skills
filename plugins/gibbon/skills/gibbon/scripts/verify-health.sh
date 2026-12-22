#!/bin/bash
# Gibbon DevOps Skill — verify-health.sh
#
# Non-destructive health check. Runs the six checks the skill uses to answer
# "is Gibbon healthy?" and prints a short pass/fail per check. Exits non-zero
# if any check fails, so the skill can chain this after a playbook step.
#
# Env vars read:
#   GIBBON_HOST, GIBBON_DB_HOST, GIBBON_DB_USER, GIBBON_DB_PASSWORD, GIBBON_DB_NAME,
#   CLOUVE_OPS_PASSWORD (only to read a stop's note)
#
# While Gibbon's start is stopped for Clouve support, or its first install
# runs, a stand-in answers on port 80 instead of Gibbon: 200 on / and
# /index.php, with the header X-Clouve-Standin: gibbon and the page "Gibbon
# needs Clouve support" or "Gibbon is being set up". The first check reads
# both and says which. For a stop it reads the reason from the stop note,
# /var/www/html/.clouve-state/needs-attention (root's, read with sudo over the
# clouve-ops channel), and never changes or removes the note.
#
# What it does NOT check (look over the clouve-ops SSH channel, see
# ../reference/shell-access.md):
#   - `service cron status` inside the gibbon container
#   - /var/log/gibbon-cron.log
#   - ownership of /var/www/html/uploads/
# Apache's error log is the container's own output, which nothing in the pod
# can read. It prints reminders at the end.

set -u

usage() {
    cat <<EOF
Usage: verify-health.sh [-h|--help]

Runs the health checks of the Gibbon site and prints one line for each.
Read-only. Exits non-zero when a check fails.
EOF
}

case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help) usage; exit 0 ;;
    *) echo "ERROR: this script takes no arguments; nothing was done" >&2; usage >&2; exit 64 ;;
esac

: "${GIBBON_DB_PASSWORD:=$(clv-secret GIBBON_DB_PASSWORD)}"
: "${CLOUVE_OPS_PASSWORD:=$(clv-secret CLOUVE_OPS_PASSWORD)}"

. "$(dirname "${BASH_SOURCE[0]}")/lib/mysql-tls.sh"

: "${GIBBON_HOST:=gibbon}"
: "${GIBBON_DB_HOST:?GIBBON_DB_HOST not set}"
: "${GIBBON_DB_USER:=gibbon}"
: "${GIBBON_DB_PASSWORD:?GIBBON_DB_PASSWORD not set}"
: "${GIBBON_DB_NAME:=gibbon}"

# TLS off, in whichever dialect the installed client speaks (lib/mysql-tls.sh).
read -r -a no_tls <<< "$(mysql_no_tls_args mysql)"
read -r -a admin_no_tls <<< "$(mysql_no_tls_args mysqladmin)"

pass=0
fail=0
skipped=0

check() {
  local label="$1"
  local ok="$2"
  if [ "$ok" = "pass" ]; then
    printf "  \u2713 %s\n" "$label"
    pass=$((pass + 1))
  elif [ "$ok" = "skip" ]; then
    printf "  - %s: not checked, the first install is running\n" "$label"
    skipped=$((skipped + 1))
  else
    printf "  \u2717 %s\n" "$label"
    fail=$((fail + 1))
  fi
}

echo "Gibbon health check @ $(date +%H:%M:%S)"
echo

# 1. HTTP reachability, and the stand-in (see the top of this file)
probe="$(mktemp -d)"
status=$(curl -s --max-time 10 -D "$probe/headers" -o "$probe/body" -w "%{http_code}" "http://${GIBBON_HOST}/index.php")
standin=""
if grep -qiE '^X-Clouve-Standin:' "$probe/headers" 2>/dev/null; then
  if grep -qF 'is being set up' "$probe/body" 2>/dev/null; then standin=setup; else standin=stopped; fi
fi
rm -rf "$probe"
if [ "$standin" = setup ]; then
  check "Gibbon is being set up: its first install is running, and a stand-in answers until it ends" fail
elif [ "$standin" = stopped ]; then
  note=""
  if [ -n "${CLOUVE_OPS_PASSWORD:-}" ]; then
    note=$(SSHPASS="${CLOUVE_OPS_PASSWORD}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o BatchMode=no -o ConnectTimeout=10 "clouve-ops@${GIBBON_HOST}" 'sudo -n cat /var/www/html/.clouve-state/needs-attention' < /dev/null 2>/dev/null)
  fi
  reason=""
  while IFS= read -r line; do
    case "$line" in reason=*) reason="${line#reason=}"; break ;; esac
  done <<< "$note"
  reason="${reason//[$'\001'-$'\037'$'\177']/}"
  if [ -n "$reason" ]; then
    check "Gibbon is stopped, not starting: ${reason:0:1000}" fail
  else
    check "Gibbon is stopped, not starting: a stand-in answers for it, and its note couldn't be read here. Read it with 'sudo cat /var/www/html/.clouve-state/needs-attention' over the clouve-ops channel" fail
  fi
elif [ "$status" = "200" ]; then
  check "HTTP /index.php returns 200 (got $status)" pass
else
  check "HTTP /index.php returns 200 (got $status)" fail
fi

# 2. DB reachable
if MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysqladmin \
     -h "${GIBBON_DB_HOST}" -u "${GIBBON_DB_USER}" "${admin_no_tls[@]}" ping >/dev/null 2>&1; then
  check "MySQL ping responds on ${GIBBON_DB_HOST}" pass
else
  check "MySQL ping responds on ${GIBBON_DB_HOST}" fail
fi

# While the first install runs (a set-up stand-in answers), Gibbon's tables are still being written: checks 3 to 6
# would read the half-made site as broken, so they don't run, and each says so (D503-494). The ping above still runs.
if [ "$standin" = setup ]; then
  for c in "gibbonSetting(version)" "absoluteURL" "exactly one gibbonSchoolYear is Current" \
      "gibbonLog has activity within last 24h"; do
    check "$c" skip
  done
else
  # 3. gibbonSetting(version) retrievable, and record it
  db_version=$(MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysql \
    -h "${GIBBON_DB_HOST}" -u "${GIBBON_DB_USER}" "${GIBBON_DB_NAME}" "${no_tls[@]}" -sN -e \
    "SELECT value FROM gibbonSetting WHERE scope='System' AND name='version';" 2>/dev/null)
  if [ -n "$db_version" ]; then
    check "gibbonSetting(version) = ${db_version}" pass
  else
    check "gibbonSetting(version) retrievable" fail
  fi

  # 4. absoluteURL setting retrievable
  abs_url=$(MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysql \
    -h "${GIBBON_DB_HOST}" -u "${GIBBON_DB_USER}" "${GIBBON_DB_NAME}" "${no_tls[@]}" -sN -e \
    "SELECT value FROM gibbonSetting WHERE scope='System' AND name='absoluteURL';" 2>/dev/null)
  if [ -n "$abs_url" ]; then
    check "absoluteURL = ${abs_url}" pass
  else
    check "absoluteURL retrievable" fail
  fi

  # 5. Exactly one current school year
  current_year_count=$(MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysql \
    -h "${GIBBON_DB_HOST}" -u "${GIBBON_DB_USER}" "${GIBBON_DB_NAME}" "${no_tls[@]}" -sN -e \
    "SELECT COUNT(*) FROM gibbonSchoolYear WHERE status='Current';" 2>/dev/null)
  if [ "$current_year_count" = "1" ]; then
    check "exactly one gibbonSchoolYear is Current" pass
  else
    check "exactly one gibbonSchoolYear is Current (found ${current_year_count})" fail
  fi

  # 6. gibbonLog activity — if the last log entry is >24h old, something's wrong
  last_log_age=$(MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysql \
    -h "${GIBBON_DB_HOST}" -u "${GIBBON_DB_USER}" "${GIBBON_DB_NAME}" "${no_tls[@]}" -sN -e \
    "SELECT TIMESTAMPDIFF(HOUR, MAX(timestamp), NOW()) FROM gibbonLog;" 2>/dev/null)
  if [ -n "$last_log_age" ] && [ "$last_log_age" -lt 24 ] 2>/dev/null; then
    check "gibbonLog has activity within last 24h (last: ${last_log_age}h ago)" pass
  else
    check "gibbonLog has activity within last 24h (last: ${last_log_age}h ago)" fail
  fi
fi

unset MYSQL_PWD

echo
if [ "$skipped" -gt 0 ]; then
  echo "${pass} passed, ${fail} failed, ${skipped} not checked"
else
  echo "${pass} passed, ${fail} failed"
fi
echo
echo "Not checked here (look in the gibbon container over the clouve-ops SSH channel,"
echo "see reference/shell-access.md):"
echo "  - 'sudo service cron status'"
echo "  - /var/log/gibbon-cron.log"
echo "  - File permissions on /var/www/html/uploads/"
echo "Apache's error log is the container's own output; nothing in this pod can read it."

if [ $fail -gt 0 ]; then
  exit 1
fi
exit 0
