#!/bin/bash
# Gibbon DevOps Skill — backup.sh
#
# Produces a DB dump of the tenant's Gibbon database, writes it to
# $HOME/backups/gibbon-<timestamp>/. This is the ONLY destructive-adjacent
# script the skill uses — it does not delete anything, but it can fill disk
# on repeated runs, so it lives behind an explicit invocation.
#
# What this does NOT do: back up the files on the gibbon container's
# gibbondata volume (uploads/, config.php, customAssets/). Archive those over
# the clouve-ops SSH channel into the same folder; the command is in
# ../reference/backup-restore.md.
#
# Env vars read (injected by the app via containerReference/applicationUrl types):
#   GIBBON_DB_HOST        — hostname of gibbon-mysql (pod-internal)
#   GIBBON_DB_USER        — DB user (usually 'gibbon')
#   GIBBON_DB_PASSWORD    — DB password
#   GIBBON_DB_NAME        — DB name (usually 'gibbon')
#
# Exit codes:
#   0 — backup completed, dump file is non-empty
#   1 — required env vars missing
#   2 — mysqldump failed
#   3 — output file is empty or missing after dump
#   64 — an argument it doesn't take; nothing was done

set -u

usage() {
    cat <<EOF
Usage: backup.sh [-h|--help]

Saves a dump of the Gibbon database to \$HOME/backups/gibbon-<timestamp>/.
It takes no arguments; the connection comes from the environment.
EOF
}

case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help) usage; exit 0 ;;
    *) echo "ERROR: this script takes no arguments; nothing was done" >&2; usage >&2; exit 64 ;;
esac

: "${GIBBON_DB_PASSWORD:=$(clv-secret GIBBON_DB_PASSWORD)}"

. "$(dirname "${BASH_SOURCE[0]}")/lib/mysql-tls.sh"

: "${GIBBON_DB_HOST:?GIBBON_DB_HOST not set — app env not injected correctly}"
: "${GIBBON_DB_USER:=gibbon}"
: "${GIBBON_DB_PASSWORD:?GIBBON_DB_PASSWORD not set}"
: "${GIBBON_DB_NAME:=gibbon}"

timestamp=$(date +%Y-%m-%d-%H-%M-%S)
out_dir="${HOME}/backups/gibbon-${timestamp}"
out_file="${out_dir}/gibbon.sql"

mkdir -p "${out_dir}"

echo "Backing up ${GIBBON_DB_NAME}@${GIBBON_DB_HOST} to ${out_file} ..."

# TLS off, in whichever dialect the installed client speaks (lib/mysql-tls.sh).
read -r -a no_tls <<< "$(mysql_no_tls_args mysqldump)"

# --no-tablespaces: otherwise MySQL 8's mysqldump asks for tablespace
# information, which needs the PROCESS privilege the gibbon user doesn't have.
# Gibbon creates no tablespaces, so the dump loses nothing.
MYSQL_PWD="${GIBBON_DB_PASSWORD}" mysqldump \
  -h "${GIBBON_DB_HOST}" \
  -u "${GIBBON_DB_USER}" \
  --single-transaction \
  --quick \
  --lock-tables=false \
  --no-tablespaces \
  --default-character-set=utf8mb3 \
  "${no_tls[@]}" \
  "${GIBBON_DB_NAME}" \
  > "${out_file}"

rc=$?
unset MYSQL_PWD

if [ $rc -ne 0 ]; then
  echo "ERROR: mysqldump exited with code $rc" >&2
  exit 2
fi

if [ ! -s "${out_file}" ]; then
  echo "ERROR: dump file is empty or missing: ${out_file}" >&2
  exit 3
fi

size=$(wc -c < "${out_file}")
tables=$(grep -c '^CREATE TABLE' "${out_file}" || true)

echo "Backup complete."
echo "  Path:     ${out_file}"
echo "  Size:     ${size} bytes"
echo "  Tables:   ${tables}"
echo
echo "NOTE: this is a DB-only backup. For a complete backup, also archive"
echo "      /var/www/html/uploads/, /var/www/html/config.php and"
echo "      /var/www/html/customAssets/ over the clouve-ops SSH channel into"
echo "      ${out_dir}/gibbon-files.tar.gz (see reference/backup-restore.md)."
