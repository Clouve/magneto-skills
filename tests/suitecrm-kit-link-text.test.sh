#!/bin/bash
# ============================================================================
# SuiteCRM skill: the Customer Kit's link as release 5.0.3 made it (D503-150)
# ============================================================================
# Up to release 5.0.2, LimeSurvey's plugin signed in to SuiteCRM as the main admin, with the admin's password, and
# made its own OAuth2 client ("Initialize OAuth2" in its settings). So a changed admin password stopped the link, and
# restore-admin-password.sh was its fix. From 5.0.3 the plugin signs in through the client "LimeSurvey Integration
# (Clouve)", id 789aa2c1-b3d0-4e01-8c99-ddac7afa01c9, as the user limesurvey-link. SuiteCRM's start sets that up at
# every start, with four logic hook entries (custom/modules/logic_hooks.php for every module, and Leads, Cases and
# OAuth2Tokens), and when it can't, it logs "[suitecrm] WARNING: the Customer Kit's link was not set up: <why>".
#
# The only other test that reads these texts, tests/customer-kit-skills.test.sh, needs the kit's four images. This
# one reads files only: no Docker, no network.
#
# Fails when a file of plugins/suitecrm (its Markdown, its scripts and their comments, its manifest) says one of the
# old claims, in one sentence:
#   - LimeSurvey (or its plugin) signs in, or depends on SuiteCRM, as the main admin, as "this account", "with it" or
#     with the admin's password;
#   - restore-admin-password.sh "repairs the link";
#   - "Initialize OAuth2", or the plugin's old setting "SuiteCRM Admin Password";
#   - a changed admin password stops or breaks the link, or the main admin's password "was changed" as a cause.
# A sentence that names "before 5.0.3" (or "before release 5.0.3") is about the older image and isn't checked for
# the last two. Comment markers at the start of a line (#, *, //) are dropped first, so a claim that wraps across
# comment lines is still one sentence.
#
# And fails when reference/customer-kit.md or playbooks/customer-kit-limesurvey-link.md lacks the client's id, the
# login `limesurvey-link`, the start's warning line, or the hook file for every module (custom/modules/logic_hooks.php,
# also in the hook check's command), or tells the assistant to take the link's user out of a group (users.sh
# group-remove): the start does that, and users.sh refuses it.
#
# Usage: bash tests/suitecrm-kit-link-text.test.sh [path/to/plugins/suitecrm]   (exit 0 = all pass)
# (a path reads that copy instead: how the index's text and the mutants run)
# ============================================================================

set -uo pipefail
exec < /dev/null

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/.." && pwd)"
plugin="${1:-${root}/plugins/suitecrm}"

command -v python3 > /dev/null || { echo "suitecrm-kit-link-text: this test needs python3 on PATH" >&2; exit 1; }

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() {
    fail=$((fail + 1))
    printf '  FAIL %s\n' "$1"
    if [ -n "${2:-}" ]; then printf '%s\n' "$2" | head -n 40 | sed 's/^/       | /'; fi
}

# The check for pipes into a grep that stops early (D501-415, D501-431): tests/lib/early-grep.sh says why.
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"
early_grep_check ok bad "${here}/suitecrm-kit-link-text.test.sh" || bad "tests/lib/early-grep.sh is there and runs"

if [ ! -d "${plugin}/skills/suitecrm" ]; then
    bad "${plugin}/skills/suitecrm is there"
    printf '\n%s passed, %s failed\n' "${pass}" "${fail}"
    exit 1
fi

out="$(python3 -I - "${plugin}" <<'PY'
import pathlib, re, sys

plugin = pathlib.Path(sys.argv[1])
skill = plugin / "skills" / "suitecrm"
rows = []


def say(rule, where, text):
    rows.append(f"{rule}\t{where}\t{text}")


OLD = [
    ("LimeSurvey signs in as the main admin",
     r"\bLimeSurvey(?:'s (?:SuiteCRM )?plugin)? (?:signs in|depends on)\b[^.]*?(?:\bmain admin\b|\bthis account\b|\bwith it\b|\badmin's password\b)", False),
    ("restore-admin-password.sh repairs the link", r"\brepairs? the link\b", False),
    ("Initialize OAuth2", r"\bInitiali[sz]e OAuth2\b", False),
    ("the old setting SuiteCRM Admin Password", r"\bSuiteCRM Admin Password\b", False),
    ("a changed admin password stops the link",
     r"\b(?:changed|new|different|wrong)\b[^.]{0,40}\bpassword\b[^.]*\b(?:stops|breaks|ends|cuts off)\b[^.]*\b(?:link|survey responses|leads)\b", True),
    ("a changed admin password stops the link", r"\bmain admin's password (?:was|has been|is) changed\b", True),
]
OLDER_IMAGE = re.compile(r"(?i)\bbefore (?:release )?5\.0\.3\b")


def sentences(text):
    """The text with comment markers dropped and lines joined, cut at a full stop followed by a space or the end."""
    text = re.sub(r"(?m)^[ \t]*(?:#+|\*+|//+)[ \t]?", "", text)
    text = re.sub(r"\s+", " ", text)
    return re.split(r"(?<=[.!?])\s+", text)


files = sorted(p for p in plugin.rglob("*") if p.is_file() and p.suffix in {".md", ".sh", ".php", ".json"})
if len(files) < 20:
    say("the reading is broken", str(plugin), f"only {len(files)} files")
for path in files:
    rel = path.relative_to(plugin)
    for sentence in sentences(path.read_text(errors="replace")):
        for rule, pattern, older_ok in OLD:
            if re.search("(?i)" + pattern, sentence):
                if older_ok and OLDER_IMAGE.search(sentence):
                    continue
                say(f"an old claim: {rule}", str(rel), sentence[:220])

KIT_TEXTS = ["reference/customer-kit.md", "playbooks/customer-kit-limesurvey-link.md"]
WANTS = [
    ("the client's id", "789aa2c1-b3d0-4e01-8c99-ddac7afa01c9"),
    ("the login `limesurvey-link`", "`limesurvey-link`"),
    ("the start's warning line", "`[suitecrm] WARNING: the Customer Kit's link was not set up: <why>`"),
    ("the hook file for every module", "`custom/modules/logic_hooks.php`"),
]
for name in KIT_TEXTS:
    path = skill / name
    if not path.is_file():
        say("a kit text is missing", name, "")
        continue
    text = path.read_text()
    for what, needle in WANTS:
        if needle not in text:
            say(f"a kit text without {what}", name, needle)
    checks = [line for line in text.splitlines() if "grep -c" in line and "Clouve: the Customer Kit link" in line]
    if not checks:
        say("a kit text without the hook check", name, "no grep -c of the link's label")
    for line in checks:
        for hook_file in ["custom/modules/logic_hooks.php", "custom/modules/Leads/logic_hooks.php",
                          "custom/modules/Cases/logic_hooks.php", "custom/modules/OAuth2Tokens/logic_hooks.php"]:
            if f"/public/legacy/{hook_file}" not in line:
                say("a hook check without one of the four files", name, hook_file)
    for number, line in enumerate(text.splitlines(), 1):
        if "group-remove" in line:
            say("a kit text that takes the link's user out of a group", f"{name}:{number}", line.strip()[:200])

print(f"FILES\t{len(files)}")
print("\n".join(rows))
PY
)"
py_rc=$?
if [ "${py_rc}" -ne 0 ]; then
    bad "the reader ran" "${out}"
    printf '\n%s passed, %s failed\n' "${pass}" "${fail}"
    exit 1
fi
files="$(sed -n 's/^FILES\t//p' <<< "${out}")"
if [ "${files:-0}" -ge 20 ]; then ok "read ${files} files of the plugin"; else bad "read the plugin's files (${files:-0}; it has far more, so the reading is broken)"; fi

for rule in "an old claim: LimeSurvey signs in as the main admin" "an old claim: restore-admin-password.sh repairs the link" \
    "an old claim: Initialize OAuth2" "an old claim: the old setting SuiteCRM Admin Password" \
    "an old claim: a changed admin password stops the link" \
    "a kit text is missing" "a kit text without the client's id" "a kit text without the login \`limesurvey-link\`" \
    "a kit text without the start's warning line" "a kit text without the hook file for every module" \
    "a kit text without the hook check" "a hook check without one of the four files" \
    "a kit text that takes the link's user out of a group" "the reading is broken"; do
    hits="$(awk -F'\t' -v r="${rule}" '$1 == r { print $2 "  " $3 }' <<< "${out}")"
    if [ -z "${hits}" ]; then ok "none: ${rule}"; else bad "none: ${rule}" "${hits}"; fi
done
# A rule the list above doesn't name would otherwise pass unseen
unknown="$(awk -F'\t' 'NF >= 2 && $1 != "FILES"' <<< "${out}" | cut -f1 | sort -u)"
known="an old claim: LimeSurvey signs in as the main admin|an old claim: restore-admin-password.sh repairs the link|an old claim: Initialize OAuth2|an old claim: the old setting SuiteCRM Admin Password|an old claim: a changed admin password stops the link|a kit text is missing|a kit text without the client's id|a kit text without the login \`limesurvey-link\`|a kit text without the start's warning line|a kit text without the hook file for every module|a kit text without the hook check|a hook check without one of the four files|a kit text that takes the link's user out of a group|the reading is broken"
stray=""
while IFS= read -r rule; do
    [ -n "${rule}" ] || continue
    case "|${known}|" in *"|${rule}|"*) ;; *) stray="${stray}${rule}"$'\n' ;; esac
done <<< "${unknown}"
if [ -z "${stray}" ]; then ok "every finding is one of the rules above"; else bad "every finding is one of the rules above" "${stray}"; fi

printf '\n%s passed, %s failed\n' "${pass}" "${fail}"
[ "${fail}" -eq 0 ]
