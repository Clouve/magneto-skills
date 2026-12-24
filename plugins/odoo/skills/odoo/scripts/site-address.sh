#!/bin/bash
# Odoo DevOps Skill — site-address.sh
#
# After a restore into the live database: gives Odoo this site's address again
# and restarts it.
#
# Odoo keeps the address for its emails and links in the database
# (web.base.url), so a restore brings the backup's own, or
# http://localhost:8069. From release 5.0.4 every backup also has
# web.base.url.freeze, so an admin's sign-in no longer corrects it, and only
# the container's next start does. This runs the image's own step for it
# (update-config.sh, with the settings the container started with) and then
# restart.sh, because Odoo keeps the old address in memory. It prints no
# password.
#
# Env vars read: ODOO_HOST, CLOUVE_OPS_PASSWORD
#
# Exit: 0 the address is set and Odoo is back; 1 not, and the line says what
# was done; 64 wrong usage.

set -u

usage() {
    cat <<EOF
Usage: site-address.sh [-h|--help]

Run it after a restore into the live database. Sets the address in Odoo's
emails and links to this site's, then restarts Odoo and waits, up to 60
seconds, until it answers.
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
  echo "ERROR: CLOUVE_OPS_PASSWORD isn't set, so nothing was done" >&2
  exit 1
fi
export CLOUVE_OPS_PASSWORD
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! said="$(bash "$here/verify-health.sh")"; then
  echo "Nothing was done. ${said}" >&2
  exit 1
fi

# In the container, as root: the settings it started with (tini, PID 1, keeps
# them), and only those the image's step reads. It prints the address once the
# database has it. Exit 3: the container has no ODOO_URL; 4: the database
# doesn't have the address afterwards (update-config.sh ends well when the
# database isn't there).
# shellcheck disable=SC2016  # the script is for the bash in the container
address="$(SSHPASS="${CLOUVE_OPS_PASSWORD}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 "clouve-ops@${ODOO_HOST}" \
  'sudo -n bash -c '\''while IFS= read -r -d "" kv; do
      case "$kv" in ODOO_URL=* | ODOO_DB_*=* | DB_PORT=*) export "$kv" ;; esac
    done < /proc/1/environ
    [ -n "${ODOO_URL:-}" ] || exit 3
    said="$(/clouve/odoo/installer/update-config.sh 2>&1)" || exit 4
    grep -qxF "  Current web.base.url in database: $ODOO_URL" <<< "$said" || exit 4
    printf "%s\n" "$ODOO_URL"'\''' < /dev/null)"
rc=$?
case "$rc" in
  0) echo "The address in Odoo's emails and links is ${address}. Odoo restarts now, which takes a few seconds; people stay signed in" ;;
  3) echo "The address in Odoo's emails and links wasn't set: the Odoo container has no ODOO_URL. Odoo wasn't restarted" >&2; exit 1 ;;
  4) echo "The address in Odoo's emails and links wasn't set: the image's update-config.sh couldn't write it to the database. Odoo wasn't restarted" >&2; exit 1 ;;
  *) echo "The address in Odoo's emails and links wasn't set: the command in the Odoo container failed (exit ${rc}). Odoo wasn't restarted" >&2; exit 1 ;;
esac
exec bash "$here/restart.sh"
