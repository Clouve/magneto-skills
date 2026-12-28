#!/bin/bash
# AI Studio plugin — runtime install hook.
#
# Invoked by Magneto Agent's plugin-stager after the plugin payload is
# staged at /clouve/skills/ai-studio/plugin/. The contract for hooks
# lives at the plugin-stager source in the magneto-agent repo.
#
# Installs:
#   openssh-client + sshpass — the only way the agent reaches a sibling
#     workspace. Same pattern moodle and gibbon use (their hooks add
#     mysql-client too; ai-studio doesn't need that).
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
# Idempotency: dpkg-query gates each package; re-runs on subsequent
# container starts are a no-op aside from the dpkg lookup. Required
# because the plugin-stager invokes this on every container start.

set -u

# The plugin-stager runs this hook with no arguments.
case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help)
        echo "Usage: install.sh    (no arguments) Installs the packages that the ai-studio skill's scripts need."
        exit 0
        ;;
    *) echo "[ai-studio/install] this hook takes no arguments; nothing was installed" >&2; exit 64 ;;
esac

REQUIRED_PACKAGES=(openssh-client sshpass)

missing=()
for pkg in "${REQUIRED_PACKAGES[@]}"; do
    if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q '^install ok installed$'; then
        missing+=("$pkg")
    fi
done

if [ ${#missing[@]} -eq 0 ]; then
    echo "[ai-studio/install] runtime packages already present."
    exit 0
fi

echo "[ai-studio/install] installing missing packages: ${missing[*]}"

export DEBIAN_FRONTEND=noninteractive
if ! apt-get update -qq; then
    echo "[ai-studio/install] apt-get update failed — aborting" >&2
    exit 1
fi

# --force-confold: a /etc/ssh/ssh_config that somebody changed stays as it is. Without it dpkg asks what to do with the
# file, gets no answer here, and the install fails at every start.
if ! apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confold "${missing[@]}"; then
    echo "[ai-studio/install] apt-get install failed for: ${missing[*]}" >&2
    exit 1
fi

rm -rf /var/lib/apt/lists/*

echo "[ai-studio/install] runtime packages installed."
