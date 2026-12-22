#!/usr/bin/env bash
# Moodle DevOps Skill — verify-health.sh
#
# Reports the health of a Moodle instance from the AI Studio container's
# perspective. Combines:
#   - HTTP probe (login page returns 200)
#   - DB connectivity
#   - Code-version vs. DB-version invariant (pending upgrade?)
#   - Maintenance mode state
#   - Cron freshness (last cron run timestamp)
#   - admin/cli/checks.php exit code
#
# While Moodle's start is stopped for Clouve support, or its first install
# runs, a stand-in answers on port 80 instead of Moodle: 503 on the login page,
# with the header X-Clouve-Standin: moodle and the text "Moodle needs Clouve
# support" or "Moodle is being set up". The login-page probe reads both and
# says which, never "maintenance mode". For a stop it reads the reason from the
# stop note, /var/www/html/.clouve-state/needs-attention (root's, read with sudo
# over the clouve-ops channel), and never changes or removes the note. While a
# stand-in answers, Moodle's own checks (step 7) don't run: they run the site's
# code.
#
# Read-only: this script does not change anything.
#
# Env vars read:
#   MOODLE_HOST          — pod-internal hostname of moodle container
#   MOODLE_DB_HOST       — pod-internal hostname of moodle-mysql container
#   MOODLE_DB_USER, MOODLE_DB_PASSWORD, MOODLE_DB_NAME
#   MOODLE_DBTYPE        — 'mariadb' | 'mysqli' | 'pgsql' (default: 'mariadb')
#   MOODLE_URL           — the site's public URL (wwwroot); optional, gives the
#                          login-page probe its Host header
#   CLOUVE_OPS_PASSWORD  — for sshpass -e
#
# Exit codes:
#   0 — all green
#   1 — required env missing
#   2 — at least one check returned WARN
#   3 — at least one check returned FAIL
#   64 — an argument it doesn't take; nothing was done

set -uo pipefail

usage() {
    cat <<EOF
Usage: $(basename "$0") [-h|--help]

Reports the health of the Moodle instance via several independent probes.
Read-only; does not mutate state.
EOF
}

case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help) usage; exit 0 ;;
    *) echo "ERROR: this script takes no arguments; nothing was done" >&2; usage >&2; exit 64 ;;
esac

: "${MOODLE_DB_PASSWORD:=$(clv-secret MOODLE_DB_PASSWORD)}"
: "${CLOUVE_OPS_PASSWORD:=$(clv-secret CLOUVE_OPS_PASSWORD)}"

: "${MOODLE_HOST:?MOODLE_HOST not set}"
: "${MOODLE_DB_HOST:?MOODLE_DB_HOST not set}"
: "${MOODLE_DB_PASSWORD:?MOODLE_DB_PASSWORD not set}"
: "${MOODLE_DB_USER:=moodle}"
: "${MOODLE_DB_NAME:=moodle}"
: "${MOODLE_DBTYPE:=mariadb}"
: "${CLOUVE_OPS_PASSWORD:?CLOUVE_OPS_PASSWORD not set}"

worst=0
report=()

check() {
    # check <label> <status: OK|WARN|FAIL> <detail>
    local label="$1" status="$2" detail="$3"
    case "${status}" in
        OK)   ;;
        WARN) (( worst < 2 )) && worst=2 ;;
        FAIL) worst=3 ;;
    esac
    report+=("$(printf '%-32s %-4s %s' "${label}" "${status}" "${detail}")")
}

# --- 1. HTTP probe on /login/index.php
# Moodle answers 303 to any host but its wwwroot's, so the probe of the sibling
# sends the host of MOODLE_URL (the site's public address). With an https URL
# the image sets $CFG->sslproxy, so Moodle takes this plain-http request for
# https and checks only the host. Without MOODLE_URL the probe goes out bare.
site_host=""
site_path=""
if [[ "${MOODLE_URL:-}" =~ ^[A-Za-z][A-Za-z0-9+.-]*://([^/?#]+)([^?#]*) ]]; then
    site_host="${BASH_REMATCH[1]##*@}"
    site_path="${BASH_REMATCH[2]%/}"
fi
host_header=()
[[ -n "${site_host}" ]] && host_header=(-H "Host: ${site_host}")
probe="$(mktemp -d)"
http_code=$(curl -s -D "${probe}/headers" -o "${probe}/body" -w '%{http_code}' --max-time 10 \
    ${host_header[@]+"${host_header[@]}"} \
    "http://${MOODLE_HOST}${site_path}/login/index.php" || echo "000")
standin=""
if grep -qiE '^X-Clouve-Standin:' "${probe}/headers" 2>/dev/null; then
    if grep -qF 'is being set up' "${probe}/body" 2>/dev/null; then standin="setup"; else standin="stopped"; fi
fi
rm -rf "${probe}"
if [[ "${standin}" == "setup" ]]; then
    check "http_login_page" "WARN" "Moodle is being set up: its first install is running, and a stand-in answers until it ends"
elif [[ "${standin}" == "stopped" ]]; then
    export SSHPASS="${CLOUVE_OPS_PASSWORD}"
    note=$(sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o BatchMode=no -o ConnectTimeout=10 "clouve-ops@${MOODLE_HOST}" \
        'sudo -n cat /var/www/html/.clouve-state/needs-attention' < /dev/null 2>/dev/null || true)
    unset SSHPASS
    reason=""
    while IFS= read -r line; do
        case "${line}" in reason=*) reason="${line#reason=}"; break ;; esac
    done <<< "${note}"
    reason="${reason//[$'\001'-$'\037'$'\177']/}"
    if [[ -n "${reason}" ]]; then
        check "http_login_page" "FAIL" "Moodle is stopped, not starting: ${reason:0:1000}"
    else
        check "http_login_page" "FAIL" "Moodle is stopped, not starting: a stand-in answers for it, and its note couldn't be read here. Read it with 'sudo cat /var/www/html/.clouve-state/needs-attention' over the clouve-ops channel"
    fi
else
    case "${http_code}" in
        200) check "http_login_page" "OK"   "200" ;;
        503) check "http_login_page" "WARN" "503 (maintenance mode?)" ;;
        000) check "http_login_page" "FAIL" "no response (host unreachable)" ;;
        *)   check "http_login_page" "FAIL" "${http_code}" ;;
    esac
fi

# While the first install runs (a set-up stand-in answers), the site's tables and its code are still being
# written: install.sh copies the code after the set-up page starts, and mdl_config has no version row until the
# install makes it. Steps 2 to 6 would read that half-made site as broken, so they don't run, and each says so as a
# WARN: set-up's verdict is AMBER, as step 1 gives it (D503-494).
ssh_opts=(-o BatchMode=no -o ConnectTimeout=10)
if [[ "${standin}" == "setup" ]]; then
    for c in db_connect code_version version_invariant maintenance_mode cron_freshness; do
        check "${c}" "WARN" "not checked: the first install is running"
    done
else
    # --- 2. DB connectivity + DB version row
    db_version=""
    case "${MOODLE_DBTYPE}" in
        mariadb|mysqli|auroramysql)
            db_version=$(MYSQL_PWD="${MOODLE_DB_PASSWORD}" mysql \
                -h "${MOODLE_DB_HOST}" -u "${MOODLE_DB_USER}" "${MOODLE_DB_NAME}" \
                -sN --connect-timeout=5 \
                -e "SELECT value FROM mdl_config WHERE name='version'" 2>/dev/null || echo "")
            ;;
        pgsql)
            db_version=$(PGPASSWORD="${MOODLE_DB_PASSWORD}" psql \
                -h "${MOODLE_DB_HOST}" -U "${MOODLE_DB_USER}" -d "${MOODLE_DB_NAME}" \
                -tAc "SELECT value FROM mdl_config WHERE name='version'" 2>/dev/null || echo "")
            ;;
        *)
            check "db_connect" "FAIL" "unsupported MOODLE_DBTYPE=${MOODLE_DBTYPE}"
            ;;
    esac
    db_version="${db_version// /}"
    db_version="${db_version//$'\n'/}"
    if [[ -z "${db_version}" ]]; then
        check "db_connect" "FAIL" "no version row (DB down or schema empty)"
    else
        check "db_connect" "OK" "version=${db_version}"
    fi

    # --- 3. Code version (via SSH to moodle container)
    # The code's $version from version.php on the sibling: public/version.php on
    # Moodle 5.1+, else version.php at the code root, as the image itself reads it.
    # ($CFG->version would be the database's version, which step 2 already read.)
    # The commands go to `bash -s` on stdin, so the remote shell expands nothing.
    # The Moodle image makes a new SSH host key at every container start, so ssh
    # saves no key (UserKnownHostsFile=/dev/null) and takes the one it is shown. Both
    # host-key options are written out on each ssh line, where
    # tests/lib/ssh-host-key-check.py reads them.
    export SSHPASS="${CLOUVE_OPS_PASSWORD}"
    code_version=$(sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null "${ssh_opts[@]}" "clouve-ops@${MOODLE_HOST}" 'bash -s' 2>/dev/null <<'REMOTE' || true
for vf in /var/www/html/public/version.php /var/www/html/version.php; do
    if sudo -n -u www-data test -f "$vf"; then
        sudo -n -u www-data sed -nE 's/^[[:space:]]*\$version[[:space:]]*=[[:space:]]*([0-9]+(\.[0-9]+)?).*/\1/p' "$vf" | head -n 1
        break
    fi
done
REMOTE
    )
    unset SSHPASS
    # version.php says 2026100500.00 where mdl_config says 2026100500 (Moodle 5.3;
    # 2026042000 on 5.2); a weekly build's 2024100700.01 stays as it is.
    code_version="${code_version//[[:space:]]/}"
    [[ "${code_version}" =~ ^([0-9]+)\.0+$ ]] && code_version="${BASH_REMATCH[1]}"

    if [[ -z "${code_version}" ]]; then
        check "code_version" "FAIL" "could not read \$version from version.php"
    else
        check "code_version" "OK" "version=${code_version}"
    fi

    # --- 4. Code vs. DB invariant
    if [[ -n "${code_version}" && -n "${db_version}" ]]; then
        # Compared as numbers: Moodle versions are decimals like 2024100700.01.
        cmp=$(awk -v a="${code_version}" -v b="${db_version}" 'BEGIN{ if (a+0 > b+0) print "code_newer"; else if (a+0 < b+0) print "code_older"; else print "equal"; }')
        case "${cmp}" in
            equal)
                check "version_invariant" "OK" "code matches DB"
                ;;
            code_newer)
                check "version_invariant" "WARN" "code=${code_version} > db=${db_version} (upgrade pending)"
                ;;
            code_older)
                check "version_invariant" "FAIL" "code=${code_version} < db=${db_version} (DB AHEAD of code — site refuses to bootstrap)"
                ;;
        esac
    fi

    # --- 5. Maintenance mode
    maint=""
    case "${MOODLE_DBTYPE}" in
        mariadb|mysqli|auroramysql)
            maint=$(MYSQL_PWD="${MOODLE_DB_PASSWORD}" mysql \
                -h "${MOODLE_DB_HOST}" -u "${MOODLE_DB_USER}" "${MOODLE_DB_NAME}" \
                -sN -e "SELECT value FROM mdl_config WHERE name='maintenance_enabled'" 2>/dev/null || echo "")
            ;;
        pgsql)
            maint=$(PGPASSWORD="${MOODLE_DB_PASSWORD}" psql \
                -h "${MOODLE_DB_HOST}" -U "${MOODLE_DB_USER}" -d "${MOODLE_DB_NAME}" \
                -tAc "SELECT value FROM mdl_config WHERE name='maintenance_enabled'" 2>/dev/null || echo "")
            ;;
    esac
    maint="${maint// /}"
    case "${maint}" in
        1) check "maintenance_mode" "WARN" "ENABLED" ;;
        0|"") check "maintenance_mode" "OK" "off" ;;
        *) check "maintenance_mode" "WARN" "value=${maint}" ;;
    esac

    # --- 6. Cron freshness (most recent timestart in mdl_task_log)
    # timestart is a decimal column (1792790161.4598000000): keep whole seconds,
    # since shell arithmetic takes integers only.
    last_cron=""
    case "${MOODLE_DBTYPE}" in
        mariadb|mysqli|auroramysql)
            last_cron=$(MYSQL_PWD="${MOODLE_DB_PASSWORD}" mysql \
                -h "${MOODLE_DB_HOST}" -u "${MOODLE_DB_USER}" "${MOODLE_DB_NAME}" \
                -sN -e "SELECT FLOOR(MAX(timestart)) FROM mdl_task_log" 2>/dev/null || echo "")
            ;;
        pgsql)
            last_cron=$(PGPASSWORD="${MOODLE_DB_PASSWORD}" psql \
                -h "${MOODLE_DB_HOST}" -U "${MOODLE_DB_USER}" -d "${MOODLE_DB_NAME}" \
                -tAc "SELECT FLOOR(MAX(timestart)) FROM mdl_task_log" 2>/dev/null || echo "")
            ;;
    esac
    last_cron="${last_cron// /}"
    last_cron="${last_cron%%.*}"
    if [[ -z "${last_cron}" || "${last_cron}" == "NULL" ]]; then
        check "cron_freshness" "WARN" "no rows in mdl_task_log yet"
    elif [[ ! "${last_cron}" =~ ^[0-9]+$ ]]; then
        check "cron_freshness" "WARN" "unreadable MAX(timestart): ${last_cron:0:40}"
    else
        now=$(date +%s)
        age=$(( now - last_cron ))
        if (( age < 120 )); then
            check "cron_freshness" "OK" "${age}s ago"
        elif (( age < 600 )); then
            check "cron_freshness" "WARN" "${age}s ago (cron lagging)"
        else
            check "cron_freshness" "FAIL" "${age}s ago (cron stalled)"
        fi
    fi
fi

# --- 7. Moodle's own checks framework (via SSH); not while a stand-in answers
if [[ -n "${standin}" ]]; then
    check "admin_cli_checks_status" "WARN" "not run: a stand-in answers instead of Moodle"
else
    export SSHPASS="${CLOUVE_OPS_PASSWORD}"
    checks_rc=0
    sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null "${ssh_opts[@]}" "clouve-ops@${MOODLE_HOST}" \
        'sudo -u www-data php /var/www/html/admin/cli/checks.php --filter=status' \
        > /tmp/moodle-checks.out 2> /tmp/moodle-checks.err || checks_rc=$?
    unset SSHPASS

    case "${checks_rc}" in
        0) check "admin_cli_checks_status" "OK" "all checks pass" ;;
        *) check "admin_cli_checks_status" "WARN" "exit=${checks_rc} — see Site administration → Reports → System status" ;;
    esac
fi

# --- Output
printf '\nMoodle health report — %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf 'host: %s\n' "${MOODLE_HOST}"
printf 'db:   %s@%s\n\n' "${MOODLE_DB_NAME}" "${MOODLE_DB_HOST}"
for line in "${report[@]}"; do
    printf '%s\n' "${line}"
done
printf '\n'

case "${worst}" in
    0) printf 'Overall: GREEN\n' ;;
    2) printf 'Overall: AMBER (one or more WARN)\n' ;;
    3) printf 'Overall: RED (one or more FAIL)\n' ;;
esac
exit "${worst}"
