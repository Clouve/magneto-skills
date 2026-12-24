#!/usr/bin/env bash
# Restore/clone an Odoo DB from a filestore-aware zip via `odoo db load`.
# Defaults to a NEUTRALIZED load and refuses to clobber the live DB.
# Runs in the Magneto Agent container (it SSHes to Odoo itself), unlike
# backup.sh, which is piped into the Odoo container:
#   bash /clouve/skills/odoo/plugin/skills/odoo/scripts/restore.sh <target-db> <zip> [--prod]
# After a load into the live database, site-address.sh sets this site's address
# in Odoo again and restarts it.
# Usage: restore.sh <target-db> <backup.zip-on-odoo-host> [--prod]
set -euo pipefail

usage="Usage: restore.sh <target-db> <backup.zip-on-odoo-host> [--prod]"
if [ "$#" -eq 1 ] && { [ "$1" = -h ] || [ "$1" = --help ]; }; then
  echo "${usage}"
  exit 0
fi
# A third word other than --prod is refused, not dropped: the load would run in a way nobody asked for.
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || [ -z "$1" ] || [ -z "$2" ] || [[ "$1" = -* || "$2" = -* ]] \
    || { [ "$#" -eq 3 ] && [ "$3" != --prod ]; }; then
  echo "[odoo/restore] wrong arguments; nothing was loaded. ${usage}" >&2
  exit 64
fi

: "${CLOUVE_OPS_PASSWORD:=$(clv-secret CLOUVE_OPS_PASSWORD)}"

DB="$1"
ZIP="$2"
ALLOW_PROD="${3:-}"
: "${ODOO_HOST:?ODOO_HOST not set}" "${CLOUVE_OPS_PASSWORD:?CLOUVE_OPS_PASSWORD not set}"

if [ "${DB}" = "${ODOO_DB_NAME:-}" ] && [ "${ALLOW_PROD}" != "--prod" ]; then
  echo "[odoo/restore] refusing to restore over the live DB '${DB}' without --prod" >&2
  echo "[odoo/restore] restore into a new name (e.g. ${DB}-staging) for a safe clone." >&2
  exit 1
fi

export SSHPASS="$CLOUVE_OPS_PASSWORD"
# Save no host key: the Odoo container makes new ones each time it starts.
SSH=(sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null "clouve-ops@${ODOO_HOST}")

NEUTRALIZE="-n"
[ "${ALLOW_PROD}" = "--prod" ] && NEUTRALIZE=""   # a real prod restore is NOT neutralized

echo "[odoo/restore] loading ${ZIP} -> ${DB} ${NEUTRALIZE:+(neutralized)}"
# The config goes in ODOO_RC: `-c` after `load` fails on Odoo 19
# ("unrecognized arguments"), and sudo over SSH drops the image's ODOO_RC.
# Positional order is `load [database] <dump_file>` (db_name then dump path).
"${SSH[@]}" "sudo ODOO_RC=/etc/odoo/odoo.conf odoo db load ${NEUTRALIZE} '${DB}' '${ZIP}'"

if [ -n "${NEUTRALIZE}" ]; then
  echo "[odoo/restore] confirming database.is_neutralized ..."
  "${SSH[@]}" "sudo odoo shell -c /etc/odoo/odoo.conf -d '${DB}' --stop-after-init <<'PY'
print('is_neutralized =', env['ir.config_parameter'].sudo().get_param('database.is_neutralized'))
PY"
elif [ "${DB}" = "${ODOO_DB_NAME:-}" ]; then
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if ! bash "${here}/site-address.sh"; then
    echo "[odoo/restore] the backup is loaded, but the step above didn't finish, so links in Odoo's emails can go to another address. When what the line above names is put right, run: bash ${here}/site-address.sh" >&2
    exit 1
  fi
fi
echo "[odoo/restore] done."
