#!/usr/bin/env bash
# The gibbon and moodle skills' docs tell a stand-in from the app (D503-496, RV-APPS1's O1 on d350; D503-535 and
# D503-536, RV-E2E1's m1 and n1 on round 2; D503-554 to 556, its n1 to n3 on round 3), and so do the wordpress and
# nextcloud skills' docs (F-KIT-15, KIT's bundle 5, which gives those two images the stand-in).
#
# While Gibbon's or Moodle's start is stopped at its install gate for Clouve support, or while its first install
# runs, a stand-in answers on port 80 instead of the app (magneto's apps/<app>/image/standin): Gibbon's / and
# /index.php and Moodle's / get 200, every other path 503 (Moodle's login page among them), and every answer has the
# header X-Clouve-Standin: <app>. scripts/verify-health.sh reads it (D503-350). The skills' playbooks and references
# also judge the site by what its own host answers ("is this working?", after an upgrade or a restore, "diagnose a
# 500", a hardening check). Read without the header, the stopped Gibbon's 200 passes as healthy, the stopped Moodle's
# 503 reads as maintenance mode, whose step runs admin/cli/maintenance.php on a stopped site, and the hardening
# playbook's cron check passes on a Moodle that isn't running.
#
# WordPress's (Shape A) and Nextcloud's stand-in answers the same way: WordPress's / and Nextcloud's / and /status.php
# get 200 with its page (so Nextcloud's status.php answers HTML, not JSON), every other path 503 with Retry-After: 30,
# and every answer has X-Clouve-Standin: wordpress or nextcloud. Read without the header, the upgrade playbook's wait
# said "up" on the stand-in's 200, diagnose-500.md read its 503 as WordPress's error, and the hardening checks judged
# the stand-in's headers.
#
# Checks, in every markdown file of plugins/{gibbon,moodle}/skills (SKILL.md, learnings.md, playbooks, references):
#   - every probe of the app's own host has X-Clouve-Standin within 15 lines, or is one of EXCEPT's lines, each with
#     why the stand-in can't mislead it there; each EXCEPT line covers one probe, so a new probe that repeats its piece
#     in the same file fails. A probe is a line where curl or wget comes before the app's host
#     (http://gibbon, http://moodle, ${GIBBON_HOST}, ${MOODLE_HOST}, $GIBBON_URL, $MOODLE_URL, https://$tenant), a URL of
#     that host with HTTP, probe, open, browse, visit or a status code on the line, or the app's /index.php or
#     /login/index.php with curl, wget, HTTP, probe or a status code. An EXCEPT line that holds no probe fails;
#   - the rule finds the docs' probes at all (so a broken pattern can't pass);
#   - the steps to follow are there: moodle's harden-fresh-install.md has a precondition (verify-health.sh shows no
#     stand-in, change no setting while one answers); moodle's diagnose-500.md names the header before its first admin/cli/maintenance.php,
#     says not to run that script, and keeps its Stopped bullet (the note's path, the reason, never remove it); gibbon's
#     "When a stand-in answers" keeps its Stopped bullet (the note's path, "Stop there", never remove the note); gibbon's
#     diagnose-500.md links to that part; and every link to it finds its heading; each upgrade playbook's line with
#     the header stops before the upgrade itself (moodle: "don't go on to step 6", gibbon: "don't go on to step 4");
#   - the four files RV-APPS1 named each name the header;
# and in every markdown file of plugins/{wordpress,nextcloud}/skills (F-KIT-15):
#   - the same first rule, with their hosts (http://wordpress, http://nextcloud, ${WORDPRESS_HOST}, ${NEXTCLOUD_HOST},
#     $WORDPRESS_URL, $NEXTCLOUD_URL, https://$tenant) and pages (/wp-login.php, /status.php, /index.php), and the
#     same EXCEPT rules;
#   - the rule finds each app's probes at all;
#   - each skill's "When a stand-in answers" in reference/troubleshooting.md keeps its Stopped bullet (the note's
#     path, "Stop there", never remove the note) and its Being set up bullet, and every link to it finds its heading;
#   - wordpress's upgrade-wordpress.md has a precondition (verify-health.sh, no stand-in), its wait probes
#     /wp-login.php, says "up" only without the header and ends by itself when nothing answers, and its stand-in line says "don't go on to step 4";
#     diagnose-500.md names the header before its first status line, says the stand-in's 503 isn't WordPress's error
#     and to run no wp-cli or file fix, and keeps its Stopped bullet; harden-fresh-install.md has a precondition
#     (verify-health.sh shows no stand-in, change nothing) and steps 2, 3 and 9 stop on the header;
#     rollback-from-backup.md and reference/backup-restore.md want 200 with no header after a restore; and
#     nextcloud's http-api.md says a status.php 200 that isn't JSON, with the header, is the stand-in;
#   - what the install gate does with a cut-off first install (D503-899): no markdown file of the gibbon, moodle, wordpress
#     or nextcloud skill says that one can't be resumed or finished, or that the installer may run again; and the files
#     that said so (nextcloud's SKILL.md, stack-and-runtime.md, troubleshooting.md and diagnose-problems.md, gibbon's
#     troubleshooting.md and install-and-bootstrap.md) say that it is done again;
#   - no line of this test pipes into a grep that can stop early (tests/lib/early-grep.sh says why).
#
# Usage: bash tests/standin-probe-text.test.sh   (exit 0 = all pass)
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugins="$(cd "${here}/../plugins" && pwd)"
pass=0
fail=0
ok() { echo "  ok   $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/       | /'; fail=$((fail + 1)); }

# Probes the stand-in can't mislead: file (under plugins/), a piece of the probe's line, and why.
EXCEPT=(
  "gibbon/skills/gibbon/playbooks/diagnose-500.md|curl -sf http://gibbon/version.php|fails safe: the stand-in answers it with 503, so it prints \"returned non-200\", and step 0 sends a stand-in to its own part first"
  "gibbon/skills/gibbon/playbooks/upgrade-gibbon.md|curl -sf http://gibbon/version.php|fails safe: the stand-in's 503 gives \"unknown-no-cli-access\", and step 3 stops on the stand-in"
  "moodle/skills/moodle/reference/upgrade.md|curl -sf http://moodle/version.php|fails safe: the stand-in's 503 leaves CODE_VER empty"
  "gibbon/skills/gibbon/playbooks/harden-fresh-install.md|curl -svI \"\$GIBBON_URL\"|reads the TLS certificate, which the ingress serves whatever answers behind it; the playbook's precondition (Gibbon installed, admin login works) comes first"
  "gibbon/skills/gibbon/reference/shell-access.md|curl http://\${GIBBON_HOST}/...|names the channel for reading a page; it judges no answer"
  "moodle/skills/moodle/SKILL.md|curl http://moodle/admin/cli/cron.php|a URL that no longer exists since Moodle 5.2; nothing to run"
  "moodle/skills/moodle/learnings.md|curl http://moodle/admin/cli/cron.php|a URL that no longer exists since Moodle 5.2; nothing to run"
  "moodle/skills/moodle/reference/changes-in-5.2.md|curl http://moodle/admin/cli/cron.php|a URL that no longer exists since Moodle 5.2; nothing to run"
  "wordpress/skills/wordpress/reference/configuration.md|curl -sf \"http://\${WORDPRESS_HOST}/wp-content/debug.log\"|fails safe: the stand-in answers every path but / with 503, so -f prints nothing, which the step reads as no log"
  "wordpress/skills/wordpress/playbooks/diagnose-500.md|curl -sf \"http://\${WORDPRESS_HOST}/wp-content/debug.log\"|fails safe: the stand-in answers every path but / with 503, so -f prints nothing, and step 0 sends a stand-in to its own part first"
  "wordpress/skills/wordpress/reference/data-model.md|curl -sfI \"http://\${WORDPRESS_HOST}/wp-content/themes/|fails safe: the stand-in answers every path but / with 503, so the theme reads as missing and nothing is switched"
  "nextcloud/skills/nextcloud/reference/stack-and-runtime.md|fetches \`http://127.0.0.1/status.php\` with \`Host: localhost\`|describes the image's own health check, which the agent doesn't run, and it wants status.php's JSON with installed true, which the stand-in's page can't give"
)
used=()

code='(^|[^0-9.])[2-5][0-9][0-9]([^0-9]|$)'
probes=0
scan() { # host url page dir...: checks every probe in the dirs' markdown; probes is how many it found
  local host="$1" url="$2" page="$3" rule_a rule_b rule_c f rel n line m near why i ef piece reason
  local -a marks
  shift 3
  rule_a="\\b(curl|wget)\\b.*(${host})"
  rule_b="(${url}).*(HTTP\\b|[Pp]robe|[Oo]pen |[Bb]rowse|[Vv]isit|${code})|(HTTP\\b|[Pp]robe|[Oo]pen |[Bb]rowse|[Vv]isit|${code}).*(${url})"
  rule_c="(${page}).*(\\b(curl|wget)\\b|HTTP\\b|[Pp]robe|${code})|(\\b(curl|wget)\\b|HTTP\\b|[Pp]robe|${code}).*(${page})"
  probes=0
  while IFS= read -r f; do
    rel="${f#"${plugins}"/}"
    mapfile -t marks < <(grep -n 'X-Clouve-Standin' "${f}" | cut -d: -f1)
    while IFS=: read -r n line; do
      [ -n "${n}" ] || continue
      probes=$((probes + 1))
      near=no
      for m in "${marks[@]}"; do
        if [ $((m - n)) -le 15 ] && [ $((n - m)) -le 15 ]; then near=yes; break; fi
      done
      if [ "${near}" = yes ]; then ok "${rel}:${n}: the probe names the stand-in's header"; continue; fi
      why=""
      for i in "${!EXCEPT[@]}"; do
        IFS='|' read -r ef piece reason <<< "${EXCEPT[$i]}"
        if [ "${ef}" = "${rel}" ] && [[ "${line}" == *"${piece}"* ]]; then why="${reason}"; used+=("${i}"); break; fi
      done
      if [ -n "${why}" ]; then ok "${rel}:${n}: excepted: ${why}"
      else bad "${rel}:${n}: a probe of the app's host with no X-Clouve-Standin within 15 lines" "${line:0:160}"; fi
    done < <(grep -nE "${rule_a}|${rule_b}|${rule_c}" "${f}")
  done < <(find "$@" -name '*.md' | LC_ALL=C sort)
}
host='https?://(gibbon|moodle)([/:"'"'"'` ]|$)|\$\{?(GIBBON|MOODLE)_(HOST|URL)\b|https?://\$\{?tenant\b'
url='https?://(gibbon|moodle)([/:"'"'"'` ]|$)|https?://\$\{?((GIBBON|MOODLE)_(HOST|URL)|tenant)\b'
page='(https?://[^ ]*|[ `("])/(login/)?index\.php'
scan "${host}" "${url}" "${page}" "${plugins}"/gibbon/skills "${plugins}"/moodle/skills
if [ "${probes}" -ge 20 ]; then ok "the rule finds the docs' probes (${probes})"
else bad "the rule finds the docs' probes: at least 20 wanted, ${probes} found"; fi
# WordPress and Nextcloud (F-KIT-15): the same rule with their hosts and pages.
host='https?://(wordpress|nextcloud)([/:"'"'"'` ]|$)|\$\{?(WORDPRESS|NEXTCLOUD)_(HOST|URL)\b|https?://\$\{?tenant\b'
url='https?://(wordpress|nextcloud)([/:"'"'"'` ]|$)|https?://\$\{?((WORDPRESS|NEXTCLOUD)_(HOST|URL)|tenant)\b'
page='(https?://[^ ]*|[ `("])/(wp-login\.php|status\.php|index\.php)'
for app in wordpress:60 nextcloud:8; do
  scan "${host}" "${url}" "${page}" "${plugins}/${app%%:*}/skills"
  if [ "${probes}" -ge "${app#*:}" ]; then ok "the rule finds ${app%%:*}'s probes (${probes})"
  else bad "the rule finds ${app%%:*}'s probes: at least ${app#*:} wanted, ${probes} found"; fi
done
for i in "${!EXCEPT[@]}"; do
  IFS='|' read -r ef piece reason <<< "${EXCEPT[$i]}"
  uses=0
  for u in "${used[@]}"; do [ "${u}" != "${i}" ] || uses=$((uses + 1)); done
  if [ "${uses}" -eq 1 ]; then ok "the exception in ${ef} covers one probe"
  elif [ "${uses}" -eq 0 ]; then bad "the exception in ${ef} covers one probe: it holds none (\"${piece}\"): remove it from EXCEPT"
  else bad "the exception in ${ef} covers one probe: ${uses} lines hold \"${piece}\"; a probe added there needs the header or its own entry"; fi
done

has_all() { # line, pieces...: status 0 when the line holds every piece
  local l="$1" p; shift
  for p in "$@"; do [[ "${l}" == *"${p}"* ]] || return 1; done
}
header_says() { # file, piece: status 0 when one of the file's lines with X-Clouve-Standin holds the piece
  local lines
  lines="$(grep 'X-Clouve-Standin' "$1")" || return 1
  grep -qF -- "$2" <<< "${lines}"
}
note='/var/www/html/.clouve-state/needs-attention'
d5="${plugins}/moodle/skills/moodle/playbooks/diagnose-500.md"
h="$(grep -n 'X-Clouve-Standin' "${d5}" | head -n 1 | cut -d: -f1)"
mm="$(grep -n 'maintenance\.php' "${d5}" | head -n 1 | cut -d: -f1)"
if [ -n "${h}" ] && [ -n "${mm}" ] && [ "${h}" -lt "${mm}" ]; then
  ok "moodle diagnose-500.md names the stand-in (line ${h}) before maintenance.php (line ${mm})"
else
  bad "moodle diagnose-500.md names the stand-in before maintenance.php" "header line: ${h:-none}, maintenance.php line: ${mm:-none}"
fi
if header_says "${d5}" "don't run \`admin/cli/maintenance.php\`"; then
  ok "moodle diagnose-500.md says not to run admin/cli/maintenance.php on the stand-in"
else
  bad "moodle diagnose-500.md says not to run admin/cli/maintenance.php on the stand-in"
fi
if has_all "$(grep -F -- '- **Stopped.**' "${d5}")" "sudo cat ${note}" "tell the user its reason" "never remove it"; then
  ok "moodle diagnose-500.md's Stopped bullet: read the note, tell its reason, never remove it"
else
  bad "moodle diagnose-500.md's Stopped bullet: read the note, tell its reason, never remove it"
fi
hfi="${plugins}/moodle/skills/moodle/playbooks/harden-fresh-install.md"
if has_all "$(sed -n '/^## Preconditions$/,/^## /p' "${hfi}")" 'scripts/verify-health.sh' 'X-Clouve-Standin: moodle' \
    'change no setting'; then
  ok "moodle harden-fresh-install.md's precondition: verify-health.sh shows no stand-in before any setting changes"
else
  bad "moodle harden-fresh-install.md's precondition: verify-health.sh shows no stand-in before any setting changes"
fi
ops="${plugins}/gibbon/skills/gibbon/reference/operations-and-signals.md"
if has_all "$(grep -F -- '- **Stopped.**' "${ops}")" "sudo cat ${note}" "tell the user its reason" "Stop there" \
    "Never remove the note"; then
  ok "gibbon's When a stand-in answers keeps its Stopped bullet: the note's path, Stop there, never remove the note"
else
  bad "gibbon's When a stand-in answers keeps its Stopped bullet: the note's path, Stop there, never remove the note"
fi
if header_says "${plugins}/gibbon/skills/gibbon/playbooks/diagnose-500.md" \
    '(../reference/operations-and-signals.md#when-a-stand-in-answers)'; then
  ok "gibbon diagnose-500.md sends a stand-in to When a stand-in answers"
else
  bad "gibbon diagnose-500.md sends a stand-in to When a stand-in answers"
fi
links=0
while IFS=: read -r f n; do
  links=$((links + 1))
  if grep -qx '## When a stand-in answers' "${ops}"; then ok "${f#"${plugins}"/}:${n}: its link to When a stand-in answers finds the heading"
  else bad "${f#"${plugins}"/}:${n}: its link to When a stand-in answers finds the heading"; fi
done < <(grep -rnoE 'operations-and-signals\.md#when-a-stand-in-answers' "${plugins}"/gibbon/skills | cut -d: -f1,2)
if [ "${links}" -ge 3 ]; then ok "the links to When a stand-in answers (${links})"
else bad "the links to When a stand-in answers: at least 3 wanted, ${links} found"; fi
# Each upgrade playbook's stand-in line stops before the upgrade itself: Moodle's step 6 runs its CLI upgrade, Gibbon's
# step 4 its forced migration.
if header_says "${plugins}/moodle/skills/moodle/playbooks/upgrade-moodle.md" "don't go on to step 6"; then
  ok "moodle upgrade-moodle.md: on a stand-in, don't go on to step 6 (the CLI upgrade)"
else
  bad "moodle upgrade-moodle.md: on a stand-in, don't go on to step 6 (the CLI upgrade)"
fi
if header_says "${plugins}/gibbon/skills/gibbon/playbooks/upgrade-gibbon.md" "don't go on to step 4"; then
  ok "gibbon upgrade-gibbon.md: on a stand-in, don't go on to step 4 (the forced migration)"
else
  bad "gibbon upgrade-gibbon.md: on a stand-in, don't go on to step 4 (the forced migration)"
fi
for rel in gibbon/skills/gibbon/reference/operations-and-signals.md gibbon/skills/gibbon/playbooks/upgrade-gibbon.md \
    gibbon/skills/gibbon/reference/backup-restore.md moodle/skills/moodle/playbooks/diagnose-500.md; do
  if grep -q 'X-Clouve-Standin' "${plugins}/${rel}"; then ok "${rel} names X-Clouve-Standin"
  else bad "${rel} names X-Clouve-Standin"; fi
done

# WordPress and Nextcloud (F-KIT-15). section_says: status 0 when one line of the file's part from the heading that
# matches the pattern to the next "## " heading holds every piece.
section_says() { # file, heading pattern, pieces...
  local f="$1" from="$2" l; shift 2
  while IFS= read -r l; do
    has_all "${l}" "$@" && return 0
  done < <(awk -v h="${from}" '$0 ~ h {p=1; print; next} p && /^## / {exit} p' "${f}")
  return 1
}
for app in wordpress nextcloud; do
  ts="${plugins}/${app}/skills/${app}/reference/troubleshooting.md"
  if grep -qx '## When a stand-in answers' "${ts}"; then ok "${app}: troubleshooting.md has When a stand-in answers"
  else bad "${app}: troubleshooting.md has When a stand-in answers"; fi
  n="${note}"
  [ "${app}" = wordpress ] || n='/var/www/html/_oc_upgrade/needs-attention'   # from release 5.0.6 (D506-120)
  if section_says "${ts}" '^## When a stand-in answers$' '- **Stopped.**' "sudo cat ${n}" "tell the user its reason" \
      "Stop there" "Never remove the note"; then
    ok "${app}'s When a stand-in answers keeps its Stopped bullet: the note's path, Stop there, never remove the note"
  else
    bad "${app}'s When a stand-in answers keeps its Stopped bullet: the note's path, Stop there, never remove the note"
  fi
  if section_says "${ts}" '^## When a stand-in answers$' '- **Being set up.**' "first install is still running" \
      "check again in a few minutes"; then
    ok "${app}'s When a stand-in answers keeps its Being set up bullet"
  else
    bad "${app}'s When a stand-in answers keeps its Being set up bullet"
  fi
  links=0
  while IFS=: read -r f n; do
    links=$((links + 1))
    if grep -qx '## When a stand-in answers' "${ts}"; then ok "${f#"${plugins}"/}:${n}: its link to When a stand-in answers finds the heading"
    else bad "${f#"${plugins}"/}:${n}: its link to When a stand-in answers finds the heading"; fi
  done < <(grep -rnoE '(troubleshooting\.md)?#when-a-stand-in-answers' "${plugins}/${app}/skills" | cut -d: -f1,2)
  want=3
  [ "${app}" = nextcloud ] || want=15
  if [ "${links}" -ge "${want}" ]; then ok "${app}: the links to When a stand-in answers (${links})"
  else bad "${app}: the links to When a stand-in answers: at least ${want} wanted, ${links} found"; fi
done
wp="${plugins}/wordpress/skills/wordpress"
up="${wp}/playbooks/upgrade-wordpress.md"
if section_says "${up}" '^## Preconditions$' 'scripts/verify-health.sh' 'X-Clouve-Standin: wordpress' "don't upgrade"; then
  ok "wordpress upgrade-wordpress.md's precondition: verify-health.sh shows no stand-in before an upgrade"
else
  bad "wordpress upgrade-wordpress.md's precondition: verify-health.sh shows no stand-in before an upgrade"
fi
# Step 3's wait: the stand-in answers / with 200 and /wp-login.php with 503, so the wait probes /wp-login.php. The block
# is run as written, with a curl that gives one answer and a sleep that only moves the clock.
wait_block="$(awk '/^up=no; end=/ { on = 1 } on && /^```/ { exit } on' "${up}")"
if has_all "${wait_block}" '"http://${WORDPRESS_HOST}/wp-login.php"' 'X-Clouve-Standin'; then
  ok "wordpress upgrade-wordpress.md waits on /wp-login.php and reads the stand-in's header"
else
  bad "wordpress upgrade-wordpress.md waits on /wp-login.php and reads the stand-in's header" "${wait_block}"
fi
waits_say() { # ANSWER: what the block prints when every probe gets ANSWER
  WAIT_ANSWER="$1" WORDPRESS_HOST=wp.test timeout 30 bash -c 'curl() { [ -n "$WAIT_ANSWER" ] || return 7; printf "%b" "$WAIT_ANSWER"; }
    sleep() { SECONDS=$((SECONDS + $1)); }
    '"${wait_block}" 2>&1
}
got="$(waits_say 'HTTP/1.1 200 OK\r\nServer: Apache\r\n\r\n')|$(waits_say 'HTTP/1.1 302 Found\r\n\r\n')|$(waits_say 'HTTP/1.1 503 Service Unavailable\r\nX-Clouve-Standin: wordpress\r\n\r\n')|$(waits_say 'HTTP/1.1 200 OK\r\nX-Clouve-Standin: wordpress\r\n\r\n')|$(waits_say 'HTTP/1.1 503 Service Unavailable\r\n\r\n')|$(waits_say '')"
want="up|up|a stand-in answers, not WordPress: stop|a stand-in answers, not WordPress: stop|not back after 90 s|not back after 90 s"
if [ "${got}" = "${want}" ]; then
  ok "wordpress upgrade-wordpress.md says up only for WordPress's own answer, stops on the stand-in, and ends when nothing answers"
else
  bad "wordpress upgrade-wordpress.md says up only for WordPress's own answer, stops on the stand-in, and ends when nothing answers" "${got}"
fi
if header_says "${up}" "don't go on to step 4"; then
  ok "wordpress upgrade-wordpress.md: on a stand-in, don't go on to step 4 (the database update)"
else
  bad "wordpress upgrade-wordpress.md: on a stand-in, don't go on to step 4 (the database update)"
fi
wd5="${wp}/playbooks/diagnose-500.md"
h="$(grep -n 'X-Clouve-Standin' "${wd5}" | head -n 1 | cut -d: -f1)"
st="$(grep -n '^# HTTP/' "${wd5}" | head -n 1 | cut -d: -f1)"
if [ -n "${h}" ] && [ -n "${st}" ] && [ "${h}" -lt "${st}" ]; then
  ok "wordpress diagnose-500.md names the stand-in's header (line ${h}) before the first status (line ${st})"
else
  bad "wordpress diagnose-500.md names the stand-in's header before the first status" "header line: ${h:-none}, status line: ${st:-none}"
fi
if header_says "${wd5}" "Read the headers before the status" && header_says "${wd5}" "That 503 isn't WordPress's error" \
    && header_says "${wd5}" "run no wp-cli or file fix"; then
  ok "wordpress diagnose-500.md: headers first, the stand-in's 503 isn't WordPress's error, no wp-cli or file fix"
else
  bad "wordpress diagnose-500.md: headers first, the stand-in's 503 isn't WordPress's error, no wp-cli or file fix"
fi
if has_all "$(grep -F -- '- **Stopped.**' "${wd5}")" "sudo cat ${note}" "tell the user its reason" "never remove it"; then
  ok "wordpress diagnose-500.md's Stopped bullet: read the note, tell its reason, never remove it"
else
  bad "wordpress diagnose-500.md's Stopped bullet: read the note, tell its reason, never remove it"
fi
whf="${wp}/playbooks/harden-fresh-install.md"
if section_says "${whf}" '^## Preconditions$' 'scripts/verify-health.sh' 'X-Clouve-Standin: wordpress' 'change nothing'; then
  ok "wordpress harden-fresh-install.md's precondition: verify-health.sh shows no stand-in, change nothing while one answers"
else
  bad "wordpress harden-fresh-install.md's precondition: verify-health.sh shows no stand-in, change nothing while one answers"
fi
for step in 2 3 9; do
  if section_says "${whf}" "^## ${step}\\. " 'X-Clouve-Standin: wordpress' 'stop'; then
    ok "wordpress harden-fresh-install.md: step ${step}'s HTTP check stops on the stand-in's header"
  else
    bad "wordpress harden-fresh-install.md: step ${step}'s HTTP check stops on the stand-in's header"
  fi
done
for rel in playbooks/rollback-from-backup.md reference/backup-restore.md; do
  if header_says "${wp}/${rel}" "200 with no \`X-Clouve-Standin\` header" && header_says "${wp}/${rel}" "isn't done"; then
    ok "wordpress ${rel}: after a restore, 200 with no stand-in header, and with it the restore isn't done"
  else
    bad "wordpress ${rel}: after a restore, 200 with no stand-in header, and with it the restore isn't done"
  fi
done
if header_says "${plugins}/nextcloud/skills/nextcloud/reference/http-api.md" "from \`status.php\` that isn't JSON, with that header, is the stand-in"; then
  ok "nextcloud http-api.md: a status.php 200 that isn't JSON, with the header, is the stand-in"
else
  bad "nextcloud http-api.md: a status.php 200 that isn't JSON, with the header, is the stand-in"
fi

# A cut-off first install is done again by the next start from 5.0.3 (D503-899).
stale="(can(no|')t|cannot) be resumed|won't finish it|let the installer run again|If present, skip install"
hits="$(grep -rnE --include='*.md' "${stale}" "${plugins}"/{gibbon,moodle,wordpress,nextcloud}/skills | cut -c1-240)"
if [ -z "${hits}" ]; then ok "no skill of the gate's apps says that a cut-off first install stays cut off"
else bad "no skill of the gate's apps says that a cut-off first install stays cut off" "${hits}"; fi
again='first install (that was cut off|cut off|again)|cut-off first install'
for rel in nextcloud/skills/nextcloud/{SKILL.md,reference/stack-and-runtime.md,reference/troubleshooting.md,playbooks/diagnose-problems.md} \
    gibbon/skills/gibbon/reference/{troubleshooting.md,install-and-bootstrap.md}; do
  lines="$(grep -E "${again}" "${plugins}/${rel}")"
  if grep -qE 'again' <<< "${lines}"; then ok "${rel} says that a cut-off first install is done again"
  else bad "${rel} says that a cut-off first install is done again" "${lines:0:240}"; fi
done

# The check for pipes into a grep that stops early (D501-415, D501-431), on this test's own lines.
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"
early_grep_check ok bad "${here}/standin-probe-text.test.sh" || bad "tests/lib/early-grep.sh is there and runs"

echo
echo "standin-probe-text: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
