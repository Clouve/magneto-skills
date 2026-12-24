#!/usr/bin/env bash
# Every app whose image has an install gate, held against its skill (D503-1346).
#
# From 5.0.3 a start that can't trust what it finds stops: no app runs, a stand-in answers the health check with
# X-Clouve-Standin: <app>, and a note says why. Its page sends the customer to the AI Assistant, so each skill has to
# know that state. Odoo got the gate and its skill never heard of it: the restart ended the waiting start and then
# printed "Odoo is back". TABLE has one row for each app of magneto that has an install-gate.sh. A new gate without a row, or
# a row whose skill lacks a piece, fails.
#
# For each row with a skill:
#   - SECTION, a file and heading, says what a stopped site is: the header or the page, the note, never to remove it;
#   - SKILL.md names the stand-in, and CHECK, the script that tells a stopped site from a running one, is there;
#   - in every playbook, reference and script, a restart or reload of the app, and a loop that waits for it over HTTP,
#     says within 12 lines how the stand-in is told apart (the header, CHECK, the serving check, or a script that checks).
# With magneto next to this repo (or in MAGNETO_DIR), the rows are also compared with its images; without it that part
# is skipped, and magneto's tests/persona-stop-note.test.sh still fails on a gate with no row there.
#
# Reads files only. Usage: bash tests/standin-table.test.sh
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
magneto="${MAGNETO_DIR:-${root}/../magneto}"
pass=0 fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }

# app | section's file | its heading | the note as the skill names it | CHECK
TABLE=(
  "moodle|playbooks/diagnose-500.md|## Step 0: Confirm the symptom|/var/www/html/.clouve-state/needs-attention|verify-health.sh"
  "gibbon|reference/operations-and-signals.md|## When a stand-in answers|/var/www/html/.clouve-state/needs-attention|verify-health.sh"
  "odoo|reference/stack-and-runtime.md|## When a stand-in answers|/var/lib/odoo/.clouve-state/needs-attention|verify-health.sh"
  "wordpress|reference/troubleshooting.md|## When a stand-in answers|/var/www/html/.clouve-state/needs-attention|verify-health.sh"
  "nextcloud|reference/troubleshooting.md|## When a stand-in answers|/var/www/html/.clouve-state/needs-attention|verify-health.sh"
  "limesurvey|playbooks/recover-from-a-failed-upgrade.md|### 5. The container is waiting for a repair|clouve/needs-attention|upgrade-state.sh"
  "suitecrm|playbooks/failed-upgrade.md|## A container that waits for a person|tmp/clouve-backup|upgrade-state.sh"
  "owncloud|none: the listing has no AI Assistant"
)
restart='kill -(HUP|1|s HUP)|(apachectl|apache2ctl)( -k)? (graceful|restart|reload)|scripts/restart\.sh'
knows='X-Clouve-Standin|verify-health\.sh|upgrade-state\.sh|scripts/restart\.sh|only when Apache serves|[Nn]ever (restart|stop)|Do not stop it|Refuse|ungraceful'

rows=" "
for row in "${TABLE[@]}"; do
  IFS='|' read -r app file heading note check <<< "${row}"
  rows+="${app} "
  s="${root}/plugins/${app}/skills/${app}"
  if [[ "${file}" == none:* ]]; then
    if [ ! -e "${s}" ]; then ok "${app}: ${file}"; else bad "${app} has a skill now: give it a full row"; fi
    continue
  fi
  part="$(H="${heading}" awk 'index($0, ENVIRON["H"]) == 1 { on = 1; print; next } on && /^## / { exit } on' "${s}/${file}" 2> /dev/null)"
  if [ -n "${part}" ]; then ok "${app}: ${file} has \"${heading}\""; else bad "${app}: ${file} has \"${heading}\""; fi
  if grep -qiE 'stand-in|page' <<< "${part}" && grep -qF -- "${note}" <<< "${part}"; then ok "${app}: ... it names the stand-in and the note"
  else bad "${app}: ... it names the stand-in and the note (${note})"; fi
  if grep -qiE 'never remove|support' <<< "${part}"; then ok "${app}: ... and whose step the repair is"
  else bad "${app}: ... and whose step the repair is"; fi
  if grep -qi 'stand-in' "${s}/SKILL.md"; then ok "${app}: SKILL.md names the stand-in"; else bad "${app}: SKILL.md names the stand-in"; fi
  if [ -f "${s}/scripts/${check}" ]; then ok "${app}: scripts/${check} is there"; else bad "${app}: scripts/${check} is there"; fi
  # Restarts and waits. learnings.md is a log of sessions, and a script's own tests aren't the assistant's.
  lines="$(find "${s}" -type f \( -name '*.md' -o -name '*.sh' \) ! -name learnings.md ! -path '*/scripts/tests/*' -print0 | sort -z |
    xargs -0 env RESTART="${restart}" KNOWS="${knows}" python3 -I -c '
import os, re, sys
restart, knows = re.compile(os.environ["RESTART"]), re.compile(os.environ["KNOWS"])
loop, http = re.compile(r"^\s*(while|until|for)\b.*(;|do)\s*(#.*)?$|^\s*(while|until) .*curl"), re.compile(r"\bcurl\b.*(_HOST|_URL|http)")
for f in sys.argv[1:]:
    ls = open(f, encoding="utf-8").read().split("\n")
    for i, l in enumerate(ls):
        kind = "restart" if restart.search(l) else ""
        if not kind and loop.search(l):
            end = next((j for j in range(i, min(i + 15, len(ls))) if re.match(r"^\s*done\b", ls[j]) or "; done" in ls[j]), i)
            if any(http.search(x) for x in ls[i:end + 1]): kind = "wait"
        if kind:
            near = "\n".join(ls[max(0, i - 12):i + 13])
            print("ok" if knows.search(near) else "bad", kind, f"{f}:{i + 1}")
')"
  while read -r r kind at; do
    [ -n "${r}" ] || continue
    if [ "${r}" = ok ]; then ok "${at#"${root}/plugins/"}: the ${kind} knows the stand-in"
    else bad "${at#"${root}/plugins/"}: a ${kind} that doesn't say how to tell the stand-in from ${app}"; fi
  done <<< "${lines}"
done

if [ -d "${magneto}/apps" ]; then
  for g in "${magneto}"/apps/*/image/installer/install-gate.sh; do
    app="${g#"${magneto}/apps/"}"; app="${app%%/*}"
    if [[ "${rows}" == *" ${app} "* ]]; then ok "${app}'s install gate has a row"; else bad "${app} has an install gate and no row in TABLE: teach its skill the stand-in"; fi
  done
  for app in ${rows}; do
    if [ -f "${magneto}/apps/${app}/image/installer/install-gate.sh" ]; then ok "${app}'s row has its gate"; else bad "${app}'s row has no install gate in magneto"; fi
  done
  if grep -q 'x-clouve-agent' "${magneto}/apps/owncloud/clv-docker-compose.yml"; then bad "ownCloud's listing offers the AI Assistant now: it needs a skill"; else ok "ownCloud's listing has no AI Assistant"; fi
else
  echo "  skip the comparison with magneto's images: no magneto at ${magneto} (MAGNETO_DIR)"
fi

# shellcheck source=lib/early-grep.sh
. "${root}/tests/lib/early-grep.sh"
early_grep_check ok bad "${root}/tests/standin-table.test.sh" || bad "tests/lib/early-grep.sh is there and runs"
echo; echo "standin-table: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
