#!/bin/bash
# Odoo plugin — runtime install hook.
#
# Invoked by Magneto Agent's plugin-stager after the plugin payload is staged
# at /clouve/skills/odoo/plugin/. The contract for hooks is documented in
# https://github.com/Clouve/magneto-agent/blob/main/image/installer/chat/marketplace/plugin-stager.sh
#
# What this installs and why:
#   postgresql-client (psql, pg_dump, pg_restore) — the diagnose / restore
#       playbooks shell out to these to talk to the odoo-postgres service over
#       TCP.
#   openssh-client + sshpass — the agent ssh's into the odoo and odoo-postgres
#       containers as the clouve-ops operator account using `sshpass -e ssh …`
#       with the per-pod password from CLOUVE_OPS_PASSWORD (the filestore-aware
#       `odoo db dump/load` and `odoo shell` run inside the odoo container;
#       scripts/backup.sh is piped in over this channel and runs there too).
#
# Since release 5.0.0 the Magneto Agent image carries these packages already
# (it bakes in what the skills' hooks ask for, so an agent's first start never
# waits on Ubuntu's mirror). The hook stays as this skill's own list of what its
# scripts need. On a deployment the 5.0.0 image (or a later one) seeded, each
# dpkg-query check finds the package and skips it. dpkg keeps its records on the
# deployment's /var volume, which only the deployment's first image seeds, so on
# an older deployment dpkg may not list a package whose files the image added:
# the hook then asks apt for it, and the agent's start bounds that wait
# (magneto-agent's chat/apt-start.conf). On an image without the package, the
# hook installs it.
#
# Idempotency: dpkg-query gates each package, so re-runs on subsequent container
# starts are a no-op aside from the dpkg lookup itself.

set -u

# The plugin-stager runs this hook with no arguments.
case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help)
        echo "Usage: install.sh    (no arguments) Installs the packages that the odoo skill's scripts need."
        exit 0
        ;;
    *) echo "[odoo/install] this hook takes no arguments; nothing was installed" >&2; exit 64 ;;
esac

REQUIRED_PACKAGES=(postgresql-client openssh-client sshpass)

missing=()
for pkg in "${REQUIRED_PACKAGES[@]}"; do
    if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q '^install ok installed$'; then
        missing+=("$pkg")
    fi
done

if [ "${#missing[@]}" -eq 0 ]; then
    echo "[odoo/install] runtime packages already present — skipping apt-get."
    exit 0
fi

echo "[odoo/install] installing missing packages: ${missing[*]}"

export DEBIAN_FRONTEND=noninteractive
if ! apt-get update -qq; then
    echo "[odoo/install] apt-get update failed — aborting" >&2
    exit 1
fi

# --force-confold: a /etc/ssh/ssh_config that somebody changed stays as it is. Without it dpkg asks what to do with the
# file, gets no answer here, and the install fails at every start.
if ! apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confold "${missing[@]}"; then
    echo "[odoo/install] apt-get install failed for: ${missing[*]}" >&2
    exit 1
fi

rm -rf /var/lib/apt/lists/*

echo "[odoo/install] runtime packages installed."
