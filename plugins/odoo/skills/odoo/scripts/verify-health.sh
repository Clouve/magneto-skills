#!/bin/bash
# Odoo DevOps Skill — verify-health.sh
#
# Says whether Odoo itself answers. Read-only.
#
# While Odoo's start is stopped for Clouve support, or its first install runs,
# a stand-in answers on port 8069 instead of Odoo: 200 on / and on /web/health,
# with the header X-Clouve-Standin: odoo and the page "Odoo needs Clouve
# support" or "Odoo is being set up". So a 200 alone says nothing about Odoo.
# For a stop, this reads the reason from the stop note,
# /var/lib/odoo/.clouve-state/needs-attention (root's, read with sudo over the
# clouve-ops channel), and never changes or removes the note.
#
# Env vars read: ODOO_HOST, CLOUVE_OPS_PASSWORD (only to read a stop's note)
#
# Exit: 0 Odoo answers; 1 it doesn't (the line says why); 64 wrong usage.

set -u

usage() {
    cat <<EOF
Usage: verify-health.sh [-h|--help]

Says whether Odoo itself answers, is being set up, or is stopped and why.
Read-only. Exits non-zero when Odoo doesn't answer.
EOF
}

case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help) usage; exit 0 ;;
    *) echo "ERROR: this script takes no arguments; nothing was done" >&2; usage >&2; exit 64 ;;
esac

: "${CLOUVE_OPS_PASSWORD:=$(clv-secret CLOUVE_OPS_PASSWORD)}"
: "${ODOO_HOST:=odoo}"
note_file=/var/lib/odoo/.clouve-state/needs-attention

probe="$(mktemp -d)" || exit 1
status=$(curl -s --max-time 10 -D "$probe/headers" -o "$probe/health" -w "%{http_code}" "http://${ODOO_HOST}:8069/web/health")
standin=""
if grep -qiE '^X-Clouve-Standin:' "$probe/headers" 2>/dev/null; then
  if grep -qF 'is being set up' "$probe/health" 2>/dev/null; then standin=setup; else standin=stopped; fi
fi
rm -rf "$probe"

if [ "$standin" = setup ]; then
  echo "Odoo is being set up: its first install is running, and a stand-in answers until it ends. Check again in a few minutes."
  exit 1
fi
if [ "$standin" = stopped ]; then
  note=""
  if [ -n "${CLOUVE_OPS_PASSWORD:-}" ]; then
    note=$(SSHPASS="${CLOUVE_OPS_PASSWORD}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o BatchMode=no -o ConnectTimeout=10 "clouve-ops@${ODOO_HOST}" "sudo -n cat ${note_file}" < /dev/null 2>/dev/null)
  fi
  reason=""
  while IFS= read -r line; do
    case "$line" in reason=*) reason="${line#reason=}"; break ;; esac
  done <<< "$note"
  reason="${reason//[$'\001'-$'\037'$'\177']/}"
  if [ -n "$reason" ]; then
    echo "Odoo is stopped, not starting: ${reason:0:1000}"
  else
    echo "Odoo is stopped, not starting: a stand-in answers for it, and its note couldn't be read here. Read it with 'sudo cat ${note_file}' over the clouve-ops channel"
  fi
  exit 1
fi
if [ "$status" = 200 ]; then
  echo "Odoo answers (/web/health returns 200)"
  exit 0
fi
echo "Odoo doesn't answer (/web/health returned $status)"
exit 1
