#!/bin/bash
# LimeSurvey plugin: runtime install hook.
#
# Invoked by Magneto Agent's plugin-stager after the plugin payload is staged
# at /clouve/skills/limesurvey/plugin/. The contract for hooks is documented in
# https://github.com/Clouve/magneto-agent/blob/main/image/installer/chat/marketplace/plugin-stager.sh
#
# What this installs and why:
#   openssh-client + sshpass: every script. They reach the LimeSurvey container
#       through the clouve-ops SSH account (`sshpass -e ssh ...`, with the
#       per-pod password from CLOUVE_OPS_PASSWORD), all through
#       run-in-limesurvey.sh, which sends the skill's in-container scripts
#       (scripts/remote/) there and runs them.
#   default-mysql-client (mysql): verify-health.sh checks the database over
#       TCP with it, and the read-only queries in the references use it. The
#       agent's client only reads. Dumps and restores run inside the LimeSurvey
#       container with its own client.
#   jq: every script builds its request and reads the reply as JSON with it.
#   curl: survey-import.sh and verify-health.sh ask LimeSurvey's own port
#       what a visitor would get.
#
# tar, gzip, base64 and sha256sum are part of the agent's base system.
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
# Idempotency: dpkg-query gates each package, so re-runs on later container
# starts do nothing beyond the dpkg lookup.

set -u

# The plugin-stager runs this hook with no arguments.
case "$#:${1:-}" in
    0:) ;;
    1:-h | 1:--help)
        echo "Usage: install.sh    (no arguments) Installs the packages that the limesurvey skill's scripts need."
        exit 0
        ;;
    *) echo "[limesurvey/install] this hook takes no arguments; nothing was installed" >&2; exit 64 ;;
esac

REQUIRED_PACKAGES=(default-mysql-client openssh-client sshpass jq curl)

missing=()
for pkg in "${REQUIRED_PACKAGES[@]}"; do
    if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q '^install ok installed$'; then
        missing+=("$pkg")
    fi
done

if [ "${#missing[@]}" -eq 0 ]; then
    echo "[limesurvey/install] runtime packages already present, skipping apt-get."
    exit 0
fi

echo "[limesurvey/install] installing missing packages: ${missing[*]}"

export DEBIAN_FRONTEND=noninteractive
if ! apt-get update -qq; then
    echo "[limesurvey/install] apt-get update failed, aborting" >&2
    exit 1
fi

# --force-confold: a /etc/ssh/ssh_config that somebody changed stays as it is. Without it dpkg asks what to do with the
# file, gets no answer here, and the install fails at every start.
if ! apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confold "${missing[@]}"; then
    echo "[limesurvey/install] apt-get install failed for: ${missing[*]}" >&2
    exit 1
fi

# Clean lists to keep /var lean. The dpkg state in /var/lib/dpkg is what
# the gate above relies on, and that survives the cleanup.
rm -rf /var/lib/apt/lists/*

echo "[limesurvey/install] runtime packages installed."
