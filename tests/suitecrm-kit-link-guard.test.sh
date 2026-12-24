#!/bin/bash
# ============================================================================
# SuiteCRM skill: no script changes the Customer Kit's link user or its role (D503-150)
# ============================================================================
# In the Customer Kit, LimeSurvey signs in to SuiteCRM as the user limesurvey-link, id
# b4f0377e-0396-41c7-85ad-83a6a9ce37a8, in the role "LimeSurvey link". SuiteCRM's start makes them and puts them right
# at every start. users.sh, temp-password.sh and remote/users.php refuse every change to that user, found by its
# login in any case or by its id, refuse a new user with that login, and refuse to change the role or who has it.
# The shell scripts refuse the login before they ask for a yes, so that nobody is asked for a yes that would be
# refused, and users.php refuses it again with the id, which also finds a renamed one.
#
# Part 1 runs users.sh and temp-password.sh from a copy of the scripts folder whose run-in-suitecrm.sh is a stand-in:
# it records each call and answers users.php's show and password-rule as SuiteCRM would. Fails when a change to the
# link's user reaches the stand-in, when the refusal is not exit 2 with the one sentence, when temp-password.sh asks
# for a yes it would refuse or leaves a password file, or when a user that is not the link is refused.
#
# Part 2 reads remote/users.php and remote/boot.php, which need SuiteCRM to run: every case of users.php that
# changes a user looks it up with sc_need_changeable_user, which refuses the link by sc_is_kit_link (the id or the
# login in any case); a new user's login is compared with the link's; role-set, role-assign and role-unassign refuse
# the link's role; and the three files say the same sentence. tests/suitecrm-scripts.test.sh runs users.php against
# a real SuiteCRM in Docker.
#
# No Docker and no network: everything runs under env -i in a mktemp -d folder.
#
# Usage: bash tests/suitecrm-kit-link-guard.test.sh [path/to/scripts]   (exit 0 = all pass)
# (a path runs that copy of plugins/suitecrm/skills/suitecrm/scripts instead: how the mutants run)
# ============================================================================

set -uo pipefail
exec < /dev/null

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/.." && pwd)"
scripts="${1:-${root}/plugins/suitecrm/skills/suitecrm/scripts}"
work="$(mktemp -d "${TMPDIR:-/tmp}/suitecrm-kit-link-guard.XXXXXX")"
trap 'rm -rf "${work}"' EXIT

for tool in jq python3; do
    command -v "${tool}" > /dev/null || { echo "suitecrm-kit-link-guard: this test needs ${tool} on PATH" >&2; exit 1; }
done

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() {
    fail=$((fail + 1))
    printf '  FAIL %s\n' "$1"
    if [ -n "${2:-}" ]; then printf '%s\n' "$2" | head -n 25 | sed 's/^/       | /'; fi
}
section() { printf '\n%s\n' "$1"; }

# The check for pipes into a grep that stops early (D501-415, D501-431): tests/lib/early-grep.sh says why.
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"
early_grep_check ok bad "${here}/suitecrm-kit-link-guard.test.sh" "${scripts}/users.sh" "${scripts}/temp-password.sh" \
    || bad "tests/lib/early-grep.sh is there and runs"

link_id=b4f0377e-0396-41c7-85ad-83a6a9ce37a8
# The sentence after the quoted login, the same in users.sh, temp-password.sh and remote/users.php
sentence="is the Customer Kit's link to LimeSurvey. SuiteCRM sets it up at every start, so it isn't made or changed here. To check it, follow playbooks/customer-kit-limesurvey-link.md. Nothing was changed."

for f in users.sh temp-password.sh lib/suitecrm-passwords.sh remote/users.php remote/boot.php; do
    if [ ! -f "${scripts}/${f}" ]; then
        bad "scripts/${f} is there"
        printf '\n%s passed, %s failed\n' "${pass}" "${fail}"
        exit 1
    fi
done

# ---------------------------------------------------------------------------
# Part 1: users.sh and temp-password.sh against a stand-in for run-in-suitecrm.sh
# ---------------------------------------------------------------------------
copy="${work}/scripts"
cp -R "${scripts}" "${copy}"
rm -f "${copy}/run-in-suitecrm.sh"
cat > "${copy}/run-in-suitecrm.sh" <<'STANDIN'
#!/bin/bash
# Stand-in for run-in-suitecrm.sh: records the call, then answers as users.php would.
printf '%s\n' "$*" >> "${FAKE_STATE}/calls"
if [ "${1:-}" = --stdin ]; then
    shift
    cat > /dev/null
fi
if [ "${1:-}" != php ] || [ "${2:-}" != users.php ]; then
    echo "stand-in: unexpected call: $*" >&2
    exit 70
fi
case "${3:-}" in
    show)
        case "${4:-}" in
            limesurvey-link) printf '{"id":"b4f0377e-0396-41c7-85ad-83a6a9ce37a8","login":"limesurvey-link"}\n' ;;
            ls-renamed) printf '{"id":"b4f0377e-0396-41c7-85ad-83a6a9ce37a8","login":"ls-renamed"}\n' ;;
            sally) printf '{"id":"5a11e000-0000-4000-8000-000000000001","login":"sally"}\n' ;;
            *) echo "[suitecrm] there is no user \"${4:-}\". users.sh list shows the logins." >&2; exit 3 ;;
        esac
        ;;
    password-rule) printf '{"asks_for_new_password":"never"}\n' ;;
    set-password) printf '{"password_set":true,"login":"%s"}\n' "${4:-}" ;;
    *) printf '{"done":"%s"}\n' "${3:-}" ;;
esac
STANDIN
chmod 755 "${copy}/run-in-suitecrm.sh"

home="${work}/home"
state="${work}/state"
mkdir -p "${home}" "${state}"

# run SCRIPT ARG...: runs the copy's SCRIPT under env -i, with a fresh call log; sets rc, out, err and calls
run() {
    : > "${state}/calls"
    env -i PATH="/usr/local/bin:/usr/bin:/bin" HOME="${home}" FAKE_STATE="${state}" \
        SUITECRM_HOST=suitecrm SUITECRM_URL=https://crm.example.test SUITECRM_ADMIN_USER=admin@example.test \
        bash "${copy}/$1" "${@:2}" > "${work}/out" 2> "${work}/err"
    rc=$?
    out="$(cat "${work}/out")"
    err="$(cat "${work}/err")"
    calls="$(cat "${state}/calls")"
}
# refused PREFIX LOGIN LABEL: exit 2, the one sentence on stderr, and no call reached SuiteCRM
refused() {
    local want="$1 \"$2\" ${sentence}"
    if [ "${rc}" -eq 2 ] && [ "${err}" = "${want}" ] && [ -z "${calls}" ]; then
        ok "$3"
    else
        bad "$3" "exit ${rc} (wanted 2)"$'\n'"stderr: ${err}"$'\n'"wanted: ${want}"$'\n'"calls to SuiteCRM: ${calls:-none}"
    fi
}
# passed CALL LABEL: exit 0, and the stand-in got CALL
passed() {
    if [ "${rc}" -eq 0 ] && [[ $'\n'"${calls}"$'\n' == *$'\n'"$1"$'\n'* ]]; then
        ok "$2"
    else
        bad "$2" "exit ${rc} (wanted 0)"$'\n'"stdout: ${out}"$'\n'"stderr: ${err}"$'\n'"calls to SuiteCRM: ${calls:-none}"$'\n'"wanted the call: $1"
    fi
}
files_in_folder() { find "${home}/suitecrm-passwords" -type f 2> /dev/null | wc -l | tr -d ' '; }

section "users.sh refuses every change to the link's user before it reaches SuiteCRM"
u='[suitecrm/users]'
run users.sh deactivate limesurvey-link
refused "${u}" limesurvey-link "deactivate"
run users.sh activate limesurvey-link
refused "${u}" limesurvey-link "activate"
run users.sh set-admin limesurvey-link yes
refused "${u}" limesurvey-link "set-admin yes without --yes-admin: refused, not a request for the yes"
run users.sh set-admin limesurvey-link yes --yes-admin
refused "${u}" limesurvey-link "set-admin yes --yes-admin"
run users.sh set-admin limesurvey-link no
refused "${u}" limesurvey-link "set-admin no"
run users.sh role-assign limesurvey-link 'Sales'
refused "${u}" limesurvey-link "role-assign"
run users.sh role-unassign limesurvey-link 'LimeSurvey link'
refused "${u}" limesurvey-link "role-unassign"
run users.sh group-add limesurvey-link 'West Team'
refused "${u}" limesurvey-link "group-add"
run users.sh group-remove limesurvey-link 'West Team'
refused "${u}" limesurvey-link "group-remove: the next start takes the user out of every group by itself"
run users.sh invite limesurvey-link --last-name Link --email link@example.test
refused "${u}" limesurvey-link "invite with the link's login, without --yes-send: refused, not a request for the yes"
run users.sh invite limesurvey-link --last-name Link --email link@example.test --yes-send
refused "${u}" limesurvey-link "invite with the link's login and --yes-send"
run users.sh deactivate LimeSurvey-Link
refused "${u}" LimeSurvey-Link "the login in another case"
run users.sh set-admin LIMESURVEY-LINK yes --yes-admin
refused "${u}" LIMESURVEY-LINK "the login in capitals"

section "users.sh still does everything else"
run users.sh show limesurvey-link
passed "php users.php show limesurvey-link" "show of the link's user still reads it"
run users.sh deactivate sally
passed "php users.php deactivate sally admin@example.test" "deactivate of another user reaches SuiteCRM"
run users.sh group-remove sally 'West Team'
passed "php users.php group-remove sally West Team" "group-remove of another user reaches SuiteCRM"
run users.sh deactivate limesurvey-link2
passed "php users.php deactivate limesurvey-link2 admin@example.test" "a login that only starts with the link's reaches SuiteCRM"
run users.sh role-set 'LimeSurvey link' Leads edit all
passed "php users.php role-set LimeSurvey link Leads edit all" "role-set goes on to users.php, which refuses the link's role (part 2)"

section "temp-password.sh refuses the link's user, by its login and by its id"
t='[suitecrm/temp-password]'
run temp-password.sh limesurvey-link
refused "${t}" limesurvey-link "without --yes-reset: refused at once"
if [[ "${err}" != *"--yes-reset"* ]]; then ok "and it does not say to run it again with the yes"; else bad "and it does not say to run it again with the yes" "${err}"; fi
run temp-password.sh --yes-reset LimeSurvey-Link
refused "${t}" LimeSurvey-Link "with --yes-reset, the login in another case"
run temp-password.sh --create --last-name Link --email link@example.test limesurvey-link
refused "${t}" limesurvey-link "--create with the link's login"
run temp-password.sh --yes-reset ls-renamed
want="${t} \"ls-renamed\" ${sentence}"
if [ "${rc}" -eq 2 ] && [ "${err}" = "${want}" ] && [ "${calls}" = "php users.php show ls-renamed" ]; then
    ok "a renamed link's user is refused by its id, after the lookup and before anything else"
else
    bad "a renamed link's user is refused by its id, after the lookup and before anything else" "exit ${rc}"$'\n'"stderr: ${err}"$'\n'"wanted: ${want}"$'\n'"calls: ${calls:-none}"
fi
n="$(files_in_folder)"
if [ "${n}" = 0 ]; then ok "and no refusal left a password file"; else bad "and no refusal left a password file" "${n} file(s) in ~/suitecrm-passwords"; fi

section "temp-password.sh still resets another user (the stand-in reaches the set)"
run temp-password.sh --yes-reset sally
passed "--stdin php users.php set-password sally admin@example.test" "a reset of another user sets its password"
n="$(files_in_folder)"
if [ "${n}" = 1 ]; then ok "and saves one password file"; else bad "and saves one password file" "${n} file(s)"; fi

# ---------------------------------------------------------------------------
# Part 2: remote/users.php and remote/boot.php, read
# ---------------------------------------------------------------------------
section "users.php and boot.php refuse the link's user and role"
problems="$(python3 -I - "${scripts}" "${link_id}" "${sentence}" <<'PY'
import pathlib, re, sys

scripts = pathlib.Path(sys.argv[1])
link_id, sentence = sys.argv[2], sys.argv[3]
users = (scripts / "remote" / "users.php").read_text()
boot = (scripts / "remote" / "boot.php").read_text()
problems = []


def say(text):
    problems.append(text)


def function_body(src, name):
    m = re.search(r"\nfunction " + re.escape(name) + r"\([^)]*\)[^{]*\{\n(.*?)\n\}\n", src, re.S)
    return m.group(1) if m else None


consts = {
    "SC_KIT_LINK_USER_ID": link_id,
    "SC_KIT_LINK_LOGIN": "limesurvey-link",
    "SC_KIT_LINK_ROLE_ID": "54c225cb-7805-44d7-80b5-11298327e9bf",
    "SC_KIT_LINK_ROLE": "LimeSurvey link",
}
for name, value in consts.items():
    if not re.search(r"^const " + name + r" = '" + re.escape(value) + r"';$", boot, re.M):
        say(f"boot.php: no const {name} = '{value}'")

body = function_body(boot, "sc_is_kit_link") or ""
by_id = r"\(string\) \$user->id === SC_KIT_LINK_USER_ID"
by_login = r"strcasecmp\(\(string\) \$user->user_name, SC_KIT_LINK_LOGIN\) === 0"
if not re.search(r"return\s+" + by_id + r"\s*\|\|\s*" + by_login + r";", body):
    say("boot.php: sc_is_kit_link does not return (id is the link's) || (login is the link's, in any case)")
body = function_body(boot, "sc_is_kit_link_role") or ""
if not re.search(r"return\s+\(string\) \$role->id === SC_KIT_LINK_ROLE_ID\s*\|\|\s*strcasecmp\(html_entity_decode\(\(string\) \$role->name, ENT_QUOTES\), SC_KIT_LINK_ROLE\) === 0;", body):
    say("boot.php: sc_is_kit_link_role does not return (id is the role's) || (name is the role's, in any case)")

body = function_body(users, "sc_need_changeable_user") or ""
if not re.search(r"\$user = sc_need_user\(\$login\);\s*if \(sc_is_kit_link\(\$user\)\) \{\s*sc_fail\(2, sc_kit_link_refusal\(", body):
    say("users.php: sc_need_changeable_user does not stop with sc_fail(2, ...) when sc_is_kit_link")
body = function_body(users, "sc_refuse_kit_link_role") or ""
if not re.search(r"if \(sc_is_kit_link_role\(\$role\)\) \{\s*sc_fail\(2, ", body):
    say("users.php: sc_refuse_kit_link_role does not stop with sc_fail(2, ...) when sc_is_kit_link_role")
body = function_body(users, "sc_kit_link_refusal") or ""
if '"\\"$login\\" ' + sentence + '"' not in body:
    say("users.php: sc_kit_link_refusal does not say the one sentence")
body = function_body(users, "sc_check_new_user") or ""
m_link = re.search(r"if \(strcasecmp\(\$login, SC_KIT_LINK_LOGIN\) === 0\) \{\s*sc_fail\(2, sc_kit_link_refusal\(\$login\)\);", body)
m_find = body.find("sc_find_user(")
if not m_link or m_find < 0 or m_link.start() > m_find:
    say("users.php: sc_check_new_user does not refuse the link's login before it looks for the user")

# The switch's cases: stacked labels share the block that follows them.
blocks = {}
labels = []
current = None
for line in users.splitlines():
    m = re.match(r"^    case '([a-z-]+)':$", line)
    if m:
        if current is not None:
            labels, current = [], None
        labels.append(m.group(1))
        continue
    if re.match(r"^    default:$", line):
        labels, current = [], None
        continue
    if labels:
        if current is None:
            current = []
            for label in labels:
                blocks[label] = current
        current.append(line)
blocks = {k: "\n".join(v) for k, v in blocks.items()}

changes = ["set-password", "deactivate", "activate", "set-admin", "role-assign", "role-unassign", "group-add", "group-remove"]
for action in changes:
    text = blocks.get(action)
    if text is None:
        say(f"users.php: no case '{action}'")
        continue
    first = re.search(r"sc_need_changeable_user\(|sc_need_user\(|sc_find_user\(|getBean\('Users'", text)
    if not first or first.group(0) != "sc_need_changeable_user(" \
            or not re.search(r"\$user = sc_need_changeable_user\(\$argv\[2\] \?\? ''\);", text):
        say(f"users.php: case '{action}' does not look its user up with sc_need_changeable_user first")
    if "sc_need_user(" in text:
        say(f"users.php: case '{action}' looks a user up with sc_need_user, without the link's guard")
for action in ["role-set", "role-assign", "role-unassign"]:
    text = blocks.get(action, "")
    if not re.search(r"\$role === null\) \{.*?\}\s*sc_refuse_kit_link_role\(\$role\);", text, re.S):
        say(f"users.php: case '{action}' does not refuse the link's role right after finding it")
for action in ["create", "invite"]:
    if "sc_check_new_user($argv)" not in blocks.get(action, ""):
        say(f"users.php: case '{action}' does not check its new login with sc_check_new_user")
reads = sorted(k for k, v in blocks.items() if "sc_need_user(" in v)
if reads != ["show"]:
    say(f"users.php: sc_need_user without the guard is in the cases {reads}, and only show reads a user that way")

for name in ["users.sh", "temp-password.sh"]:
    text = (scripts / name).read_text()
    if f'printf \'"%s" %s\' "$1" "{sentence}"' not in text:
        say(f"{name}: kit_link_refusal does not say the one sentence")
tp = (scripts / "temp-password.sh").read_text()
if f"kit_link_id={link_id}\n" not in tp or 'if [ "${user_id}" = "${kit_link_id}" ] || [ "${real_login,,}" = limesurvey-link ]; then' not in tp:
    say("temp-password.sh: no check of the looked-up user's id and login against the link's")

print("\n".join(problems))
PY
)"
py_rc=$?
if [ "${py_rc}" -ne 0 ]; then
    bad "the reader of users.php ran" "${problems}"
elif [ -z "${problems}" ]; then
    ok "every change case uses sc_need_changeable_user, roles and new logins are checked, the guards match id or login, and the three files say the same sentence"
else
    while IFS= read -r line; do bad "${line}"; done <<< "${problems}"
fi

printf '\n%s passed, %s failed\n' "${pass}" "${fail}"
[ "${fail}" -eq 0 ]
