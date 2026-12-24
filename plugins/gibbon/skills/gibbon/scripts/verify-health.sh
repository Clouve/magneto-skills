#!/bin/bash
# Gibbon DevOps Skill — verify-health.sh
#
# Non-destructive health check. Runs the six checks the skill uses to answer
# "is Gibbon healthy?" and prints a short pass/fail per check. Exits non-zero
# if any check fails, so the skill can chain this after a playbook step. An
# empty or old gibbonLog is a note, not a failure: Gibbon writes to it mostly
# when somebody signs in, so a new site or a school holiday looks like that.
# So are the scheduled tasks that wait for the school's yes, each with what it
# would do today, a time zone that nobody chose, and a site that is a copy of
# another one. The image's own command says all three (gibbon-cron.sh waiting,
# release 5.0.4), and ../playbooks/scheduled-tasks.md what to do. An older
# image's gibbon-cron.sh takes no commands and starts tasks, so this looks for
# the file that came with them first.
#
# Env vars read:
#   GIBBON_HOST, GIBBON_DB_HOST, GIBBON_DB_USER, GIBBON_DB_PASSWORD, GIBBON_DB_NAME,
#   CLOUVE_OPS_PASSWORD (only to read a stop's note and to ask for the scheduled tasks)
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
notes=0

check() {
  local label="$1"
  local ok="$2"
  if [ "$ok" = "pass" ]; then
    printf "  ✓ %s\n" "$label"
    pass=$((pass + 1))
  elif [ "$ok" = "skip" ]; then
    printf "  - %s: not checked, the first install is running\n" "$label"
    skipped=$((skipped + 1))
  elif [ "$ok" = "note" ]; then
    printf "  - %s\n" "$label"
    notes=$((notes + 1))
  else
    printf "  ✗ %s\n" "$label"
    fail=$((fail + 1))
  fi
}

# on_sibling COMMAND: runs COMMAND in the gibbon container over the clouve-ops channel, with nothing on its stdin.
on_sibling() {
  [ -n "${CLOUVE_OPS_PASSWORD:-}" ] || return 1
  SSHPASS="${CLOUVE_OPS_PASSWORD}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o BatchMode=no -o ConnectTimeout=10 "clouve-ops@${GIBBON_HOST}" "$1" < /dev/null 2>/dev/null
}
# clean TEXT: TEXT without control characters.
clean() { printf '%s' "${1//[$'\001'-$'\037'$'\177']/}"; }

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
  note=$(on_sibling 'sudo -n cat /var/www/html/.clouve-state/needs-attention')
  reason=""
  while IFS= read -r line; do
    case "$line" in reason=*) reason="${line#reason=}"; break ;; esac
  done <<< "$note"
  reason="$(clean "$reason")"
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
      "accounts and gibbonLog"; do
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

  # 6. The accounts, and gibbonLog's last entry. With no account at all nobody can ever sign in: the first install was cut
  # before it made the admin, on an image from before 5.0.3 (a later one's start stops for that), or the accounts were
  # deleted. An install cut after the admin leaves System's registerGibbonSupport empty: only the installer writes it,
  # after nearly all the other settings, and a start on 5.0.3 or later finishes such an install (install-record.sh in the
  # image). The log can't say that a site is broken: most of its entries are sign-ins, and an admin can clear it. So an
  # empty or old one is a note.
  people=$(MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysql \
    -h "${GIBBON_DB_HOST}" -u "${GIBBON_DB_USER}" "${GIBBON_DB_NAME}" "${no_tls[@]}" -sN -e \
    "SELECT CONCAT(COUNT(*), ' ', COUNT(lastTimestamp), ' ', (SELECT COUNT(*) FROM gibbonSetting WHERE scope='System' AND name='registerGibbonSupport' AND value='')) FROM gibbonPerson;" 2>/dev/null)
  read -r accounts signed_in cut <<< "$people"
  log_age=$(MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysql \
    -h "${GIBBON_DB_HOST}" -u "${GIBBON_DB_USER}" "${GIBBON_DB_NAME}" "${no_tls[@]}" -sN -e \
    "SELECT TIMESTAMPDIFF(HOUR, MAX(timestamp), NOW()) FROM gibbonLog;" 2>/dev/null)
  if [[ ! "$people" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]]; then
    check "gibbonPerson can be read" fail
  elif [ "$accounts" = 0 ]; then
    check "Gibbon has no accounts, so nobody can sign in. Its first install didn't finish, or its accounts were deleted. Ask Clouve support" fail
  elif [ "$cut" != 0 ]; then
    check "Gibbon's first install was cut before it wrote all of its settings. Clouve support can finish it" fail
  elif [ "$log_age" = NULL ] && [ "$signed_in" = 0 ]; then
    check "gibbonLog is empty: nobody has signed in yet, which is normal on a new site" note
  elif [ "$log_age" = NULL ]; then
    check "gibbonLog is empty although people have signed in. An admin can clear it in Gibbon, under System Admin, View Logs. If the school is open, check that people can sign in" note
  elif [[ ! "$log_age" =~ ^-?[0-9]+$ ]]; then
    check "gibbonLog can be read" fail
  elif [ "$log_age" -lt 24 ]; then
    check "gibbonLog has activity within last 24h (last: ${log_age}h ago)" pass
  else
    if [ "$log_age" -lt 48 ]; then old="${log_age} hours"; else old="$((log_age / 24)) days"; fi
    check "gibbonLog's last entry is ${old} old. Most of its entries are sign-ins, so a weekend or a holiday looks like this. If the school is open, check that people can sign in" note
  fi
fi

unset MYSQL_PWD

# The scheduled tasks, on a site that serves: notes only (see the top of this file).
if [ -z "$standin" ]; then
  if tasks=$(on_sibling 'if [ -f /clouve/gibbon/installer/gibbon-tasks.php ]; then sudo -n /clouve/gibbon/installer/gibbon-cron.sh waiting; fi'); then
    waiting=()
    mail=""
    while IFS= read -r line; do
      line="$(clean "$line")"
      case "$line" in
        *"when nobody chose one"* | "This site is a copy of "*) check "$line" note ;;
        "The site has "*) mail="$line" ;;
        [a-zA-Z]*_*", "*": "*) waiting+=("$line") ;;
      esac
    done <<< "$tasks"
    if [ "${#waiting[@]}" -gt 0 ]; then
      what="${#waiting[@]} scheduled tasks wait"
      [ "${#waiting[@]}" -gt 1 ] || what="1 scheduled task waits"
      check "${what} for the school's yes. That is a choice, not a fault: playbooks/scheduled-tasks.md says how to ask, and never turn one on to clear this note" note
      printf '    %s\n' ${mail:+"$mail"} "${waiting[@]}"
    fi
  else
    check "which scheduled tasks wait couldn't be read over the clouve-ops channel" note
  fi
fi

echo
if [ "$skipped" -gt 0 ]; then
  echo "${pass} passed, ${fail} failed, ${skipped} not checked"
elif [ "$notes" -gt 0 ]; then
  [ "$notes" -eq 1 ] && word=note || word=notes
  echo "${pass} passed, ${fail} failed, ${notes} ${word}"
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
