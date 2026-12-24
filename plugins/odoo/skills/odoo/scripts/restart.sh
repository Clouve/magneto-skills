#!/bin/bash
# Odoo DevOps Skill — restart.sh
#
# Restarts Odoo in its container and waits until Odoo itself answers again.
#
# A SIGHUP makes Odoo re-execute itself in place. tini, PID 1, passes it on;
# Odoo images built before 2026-11-02 have no tini, and Odoo gets it. While Odoo's
# start is stopped for Clouve support, or its first install runs, the start
# script is there instead of Odoo, and the same signal ends it. So this sends
# the signal only when no stand-in answers and Odoo itself runs, and it never
# takes a stand-in's answer for Odoo's (D503-1346). It prints no command line:
# an older image has the database password on Odoo's.
#
# Env vars read: ODOO_HOST, CLOUVE_OPS_PASSWORD
#
# Exit: 0 Odoo is back; 1 nothing was restarted, or Odoo isn't back within
# 60 seconds (the line says which); 64 wrong usage.

set -u

usage() {
    cat <<EOF
Usage: restart.sh [-h|--help]

Restarts Odoo in its container and waits, up to 60 seconds, until it answers.
Restarts nothing while Odoo is stopped or being set up, and says so.
EOF
}

case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help) usage; exit 0 ;;
    *) echo "ERROR: this script takes no arguments; nothing was done" >&2; usage >&2; exit 64 ;;
esac

: "${ODOO_HOST:=odoo}"
: "${CLOUVE_OPS_PASSWORD:=$(clv-secret CLOUVE_OPS_PASSWORD)}"
if [ -z "${CLOUVE_OPS_PASSWORD}" ]; then
  echo "ERROR: CLOUVE_OPS_PASSWORD isn't set, so nothing was restarted" >&2
  exit 1
fi
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
health="http://${ODOO_HOST}:8069/web/health"

standin_answers() { curl -s --max-time 5 -D - -o /dev/null "$health" | grep -ciE '^X-Clouve-Standin:' > /dev/null; }
refuse() { echo "Nothing was restarted. $(bash "$here/verify-health.sh")" >&2; exit 1; }

if standin_answers; then refuse; fi

# In the container: signals only when Odoo is the child of tini, PID 1, or stands in its place (no tini). Else exit 3.
SSHPASS="${CLOUVE_OPS_PASSWORD}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 "clouve-ops@${ODOO_HOST}" \
  'for p in 1 $(pgrep -P 1); do grep -qa /usr/bin/odoo "/proc/$p/cmdline" 2>/dev/null && { sudo -n kill -HUP 1; exit; }; done; exit 3' < /dev/null
rc=$?
if [ "$rc" -eq 3 ]; then
  if standin_answers; then refuse; fi
  echo "Nothing was restarted: Odoo isn't running in its container. It may still be starting; check again in a minute with verify-health.sh" >&2
  exit 1
elif [ "$rc" -ne 0 ]; then
  echo "Nothing was restarted: the command in the Odoo container failed (exit $rc)" >&2
  exit 1
fi

end=$((SECONDS + 60))
said=""
while [ "$SECONDS" -lt "$end" ]; do
  sleep 2
  if said="$(bash "$here/verify-health.sh")"; then echo "Odoo is back"; exit 0; fi
done
echo "Odoo isn't back after 60 seconds. ${said}" >&2
exit 1
