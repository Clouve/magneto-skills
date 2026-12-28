#!/usr/bin/env bash
# What the skills' scripts do with an argument they don't take (D503-1302, D503-1303, D503-1305, D503-1306).
#
# The rule: -h or --help alone prints the usage and exits 0, and a word the script doesn't take is refused. Neither
# reads a password, makes a folder, or reaches the app, its database or apt. Before, gibbon's backup.sh --help took a
# backup, and moodle's maintenance.sh on 10 closed the site at once.
#
# Every script runs for real, with stand-ins first in PATH for each command that reaches out. A stand-in writes its name
# to a file and fails, so a call shows and nothing leaves this machine. No Docker, no network. About ten seconds.
#
# Usage: tests/script-arguments.test.sh
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/early-grep.sh
. "$REPO/tests/lib/early-grep.sh"
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "$T"' EXIT
FAILED=0 PASSED=0
pass() { PASSED=$((PASSED + 1)); printf '  PASS %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; }

mkdir -p "$T/bin" "$T/odoo"
CALLS="$T/calls"
for c in clv-secret mysqldump mysql mysqladmin mariadb mariadb-dump pg_dump psql sshpass ssh scp curl dpkg-query apt-get \
    mkdir chown setpriv odoo su sudo; do
    # shellcheck disable=SC2016  # the stand-in expands these
    printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\nexit 1\n' "$c" > "$T/bin/$c"
    chmod +x "$T/bin/$c"
done
printf '[options]\ndata_dir = %s/odoo\n' "$T" > "$T/odoo.conf"

# run SCRIPT [ARG...]: sets RC, $T/out, $T/err, $CALLS and H, a new home folder each time. The hosts are set and the
# passwords aren't, as in the agent, so a script that goes on asks clv-secret or a host for something.
run() {
    local script=$1
    shift
    : > "$CALLS"
    H=$(mktemp -d "$T/home.XXXXXX") || exit 1
    env -i PATH="$T/bin:/usr/bin:/bin" HOME="$H" CALLS="$CALLS" ODOO_RC="$T/odoo.conf" \
        GIBBON_HOST=g GIBBON_DB_HOST=g MOODLE_HOST=m MOODLE_DB_HOST=m WORDPRESS_HOST=w WORDPRESS_DB_HOST=w \
        ODOO_HOST=o ODOO_DB_NAME=live SUITECRM_HOST=s LIMESURVEY_HOST=l NEXTCLOUD_HOST=n \
        timeout 20 bash "$REPO/$script" "$@" > "$T/out" 2> "$T/err" < /dev/null
    RC=$?
}
quiet() { [ ! -s "$CALLS" ] && [ -z "$(ls -A "$H")" ]; }
said() { printf 'rc %s; calls: %s' "$RC" "$(sort -u "$CALLS" | head -3 | tr '\n' ';')"; }
name_of() { local n=${1#plugins/}; printf '%s %s' "${n%%/*}" "${n##*/}"; }

# help SCRIPT: -h and --help alone print the usage, exit 0 and do nothing.
help() {
    local a
    for a in --help -h; do
        run "$1" "$a"
        if [ "$RC" = 0 ] && quiet && grep -qi usage "$T/out"; then pass "$(name_of "$1") $a: the usage, and nothing done"
        else fail "$(name_of "$1") $a ($(said))"; fi
    done
}
# refused RC SCRIPT ARG...: refused with this exit code, a reason on stderr, and nothing done.
refused() {
    local want=$1 script=$2
    shift 2
    run "$script" "$@"
    if [ "$RC" = "$want" ] && quiet && [ -s "$T/err" ]; then pass "$(name_of "$script") $*: refused, and nothing done"
    else fail "$(name_of "$script") $* ($(said))"; fi
}
# goes_on SCRIPT CALL [ARG...]: a call the script does take still starts its work.
goes_on() {
    local script=$1 call=$2
    shift 2
    run "$script" "$@"
    if grep -q -- "^$call" "$CALLS"; then pass "$(name_of "$script") ${*:-(no argument)}: goes on as before"
    else fail "$(name_of "$script") ${*:-(no argument)}: doesn't start ($(said))"; fi
}

s() { printf 'plugins/%s/skills/%s/scripts/%s' "$1" "$1" "$2"; }

echo "Scripts that take no argument"
for f in "$(s gibbon backup.sh)" "$(s gibbon php-info.sh)" "$(s gibbon verify-health.sh)" \
    "$(s moodle backup.sh)" "$(s moodle php-info.sh)" "$(s moodle verify-health.sh)" \
    "$(s wordpress backup.sh)" "$(s wordpress verify-health.sh)"; do
    help "$f"
    refused 64 "$f" x
    refused 64 "$f" --help x
    goes_on "$f" clv-secret
done
hooks=0
for f in "$REPO"/plugins/*/install.sh; do
    f=${f#"$REPO/"}
    hooks=$((hooks + 1))
    help "$f"
    refused 64 "$f" x
    goes_on "$f" dpkg-query
done
if [ "$hooks" -ge 8 ]; then pass "the install hooks were found ($hooks)"; else fail "only $hooks install hooks were found"; fi
# With an apt-get that works, and an rm that removes nothing: each hook has dpkg keep a changed ssh_config, so it never
# asks about it (D506-116).
cp -r "$T/bin" "$T/apt"
printf '#!/bin/sh\necho "apt-get $*" >> "$CALLS"\n' | tee "$T/apt/apt-get" > "$T/apt/rm"
chmod +x "$T/apt/rm"
for f in "$REPO"/plugins/*/install.sh; do
    f=${f#"$REPO/"}
    : > "$CALLS"
    env -i PATH="$T/apt:/usr/bin:/bin" CALLS="$CALLS" bash "$REPO/$f" > /dev/null 2>&1 < /dev/null
    RC=$?
    if [ "$RC" = 0 ] && grep -qE '^apt-get install .*-o Dpkg::Options::=--force-confold .*openssh-client' "$CALLS"; then
        pass "$(name_of "$f"): dpkg keeps a changed ssh_config and asks nothing"
    else fail "$(name_of "$f"): dpkg keeps a changed ssh_config and asks nothing ($(said))"; fi
done

echo "moodle maintenance.sh"
f="$(s moodle maintenance.sh)"
help "$f"
refused 2 "$f" on --help
refused 2 "$f" on 10
refused 2 "$f" off x
refused 2 "$f" off --help
refused 2 "$f" status x
refused 2 "$f" on-in
refused 2 "$f" on-in 5 x
refused 2 "$f" on-in soon
refused 2 "$f" --help on
refused 2 "$f" later
for a in on off status "on-in 5"; do
    # shellcheck disable=SC2086  # two words
    goes_on "$f" clv-secret $a
done

echo "odoo"
f="$(s odoo backup.sh)"
help "$f"
refused 64 "$f" --all
refused 64 "$f" db --help
refused 64 "$f" db out.zip x
goes_on "$f" mkdir db
f="$(s odoo restore.sh)"
help "$f"
refused 64 "$f" copy --prod
refused 64 "$f" copy a.zip --production
refused 64 "$f" copy a.zip --prod x
refused 64 "$f" --prod copy a.zip
goes_on "$f" clv-secret copy a.zip
goes_on "$f" clv-secret live a.zip --prod
for f in "$(s odoo verify-health.sh)" "$(s odoo restart.sh)" "$(s odoo site-address.sh)"; do
    help "$f"
    refused 64 "$f" --all
    refused 64 "$f" --help x
done
goes_on "$(s odoo restart.sh)" clv-secret
goes_on "$(s odoo site-address.sh)" clv-secret
f="$(s odoo check-hash-integrity.sh)"
help "$f"
refused 64 "$f" --all
refused 64 "$f" db x
goes_on "$f" clv-secret
goes_on "$f" clv-secret db

echo "suitecrm users.sh"
f="$(s suitecrm users.sh)"
for a in role-create group-create; do
    refused 64 "$f" "$a" --help
    refused 64 "$f" "$a" -x
    refused 64 "$f" "$a" " --help"
    refused 64 "$f" "$a" Sales x
    goes_on "$f" clv-secret "$a" Sales
done

# Every script of every skill, so a new one is held to this too. A few load a password before they read --help, and
# SuiteCRM's backup.sh and restore.sh refuse to run outside its container; both are fine, since nothing is reached.
echo "Every script: --help reaches nothing"
all=0 bad=""
while IFS= read -r f; do
    all=$((all + 1))
    run "$f" --help
    if grep -v '^clv-secret ' "$CALLS" > "$T/reached" || [ -n "$(ls -A "$H")" ] || [ "$RC" = 124 ]; then
        bad+=" $(name_of "$f") ($(said));"
    fi
done < <(cd "$REPO" && find plugins -path '*/scripts/*.sh' -not -path '*/scripts/lib/*' -not -path '*/scripts/remote/*' \
    -not -path '*/scripts/tests/*' | sort)
if [ "$all" -ge 50 ] && [ -z "$bad" ]; then pass "all $all scripts"; else fail "$all scripts:$bad"; fi

early_grep_check pass fail "$REPO/tests/script-arguments.test.sh" || fail "tests/lib/early-grep.sh was not sourced"
echo
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" = 0 ]
