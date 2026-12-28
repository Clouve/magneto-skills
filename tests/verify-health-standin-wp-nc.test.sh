#!/bin/bash
# ============================================================================
# The wordpress and nextcloud skills' scripts/verify-health.sh against the
# stand-in (D503-216, D503-217, D503-899)
# ============================================================================
# tests/verify-health-standin.test.sh holds gibbon's and moodle's to the same.
# From 5.0.3 a stand-in answers on port 80 while WordPress's or Nextcloud's
# start is stopped for Clouve support, or its first install runs. Against
# tests/lib/standin-http/serve.py, which answers as the stand-in does, and
# through the real curl, each script must:
#
#   - stopped, with a note: say "<App> is stopped, not starting: <the note's
#     reason>", fail, leave the note as it was, print none of its control
#     characters, and ask clv-secret for nothing;
#   - stopped, no note: say the app is stopped and how to read the note;
#   - being set up: say so and read no note. WordPress's reads none of the
#     site's tables and ends AMBER;
#   - serving (no header): say nothing of a stand-in.
#
# Fakes, first on PATH: curl (sends each probe to serve.py's port with the real
# curl), mysql, mysqladmin, sshpass and clv-secret, each call recorded. No
# WordPress, Nextcloud, MySQL or ssh; python3 for the stand-in.
#
# Usage: bash tests/verify-health-standin-wp-nc.test.sh   (exit 0 = all pass)
# ============================================================================

set -uo pipefail
skills="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
wp="${skills}/plugins/wordpress/skills/wordpress/scripts/verify-health.sh"
nc="${skills}/plugins/nextcloud/skills/nextcloud/scripts/verify-health.sh"
serve="${skills}/tests/lib/standin-http/serve.py"
work="$(mktemp -d ${TMPDIR:-/tmp}/verify-health-standin-wp-nc.XXXXXX)"; spid=""
stop() { [ -n "${spid}" ] && { kill "${spid}" 2>/dev/null; wait "${spid}" 2>/dev/null; }; spid=""; }
trap 'stop; rm -rf "${work}"' EXIT
pass=0 fail=0
ok() { pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/       | /'; }
has() { if grep -qF -- "$2" <<< "$3"; then ok "$1"; else bad "$1" "$3"; fi; }
lacks() { if grep -qF -- "$2" <<< "$3"; then bad "$1" "$3"; else ok "$1"; fi; }
same() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected: $2"$'\n'"actual:   $3"; fi; }
bin="${work}/bin"; mkdir -p "${bin}"
real_curl="$(command -v curl)"
cat > "${bin}/curl" <<F
#!/bin/bash
a=(); for x in "\$@"; do case "\$x" in http://*) x="http://127.0.0.1:\$(cat "${work}/port")/\${x#http://*/}" ;; esac; a+=("\$x"); done
exec "${real_curl}" "\${a[@]}"
F
cat > "${bin}/mysql" <<'F'
#!/bin/bash
q=""; while [ "$#" -gt 0 ]; do case "$1" in --help) exit 0 ;; -e) shift; q="$1" ;; esac; shift; done
printf 'mysql %s\n' "${q}" >> "${FAKE_CALLS}"
case "${q}" in
  'SELECT 1') echo 1 ;;
  *option_name*siteurl*) printf 'siteurl\thttp://wp\nhome\thttp://wp\n' ;;
  *) echo "fake mysql: no answer" >&2; exit 1 ;;
esac
F
cat > "${bin}/mysqladmin" <<'F'
#!/bin/bash
exit 0
F
cat > "${bin}/sshpass" <<'F'
#!/bin/bash
printf 'sshpass %s\n' "$*" >> "${FAKE_CALLS}"
cmd="${!#}"
case "${cmd}" in
  *needs-attention*) bash -c "${cmd//\/var\/www\/html/${FAKE_WWW}}" ;;   # the command itself, on the made-up site
  *) echo "ssh: connect to host: Connection refused" >&2; exit 255 ;;
esac
F
printf '#!/bin/bash\nprintf "clv-secret %%s\\n" "$*" >> "${FAKE_CALLS}"\nexit 2\n' > "${bin}/clv-secret"
printf '#!/bin/bash\n[ "$1" = -n ] && shift\nexec "$@"\n' > "${bin}/sudo"
chmod 755 "${bin}"/*
REASON="WordPress's tables are gone, but this volume already holds a site, so it isn't installed again. Nothing was changed."
ESC=$'\033'
run() { # run APP MODE NOTE(plain|ctl|none) [the note's folder]
  local app="$1" mode="$2" note="$3" title i dir="${4:-${DIR}}"
  case "${app}" in wordpress) title=WordPress ;; nextcloud) title=Nextcloud ;; esac
  rm -rf "${work}/www" "${work}/port"; : > "${work}/calls"; mkdir -p "${work}/www"
  if [ "${note}" != none ]; then
    mkdir -m 700 "${work}/www/${dir}"; local r="${REASON//WordPress/${title}}"
    [ "${note}" = ctl ] && r="${ESC}[31m${r}${ESC}[0m"$'\r'
    printf 'reason=%s\nsince=2026-12-21T12:00:00Z\nfrom=\nto=\nkind=repair\nlast_good=\n' "${r}" > "${work}/www/${dir}/needs-attention"
  fi
  [ -z "${OTHER:-}" ] || { mkdir -m 700 "${work}/www/${OTHER}"; echo "reason=the other folder's note" > "${work}/www/${OTHER}/needs-attention"; }
  local before; before="$({ md5sum < "${work}/www/${dir}/needs-attention"; } 2>/dev/null)"
  python3 -I "${serve}" "${work}/port" "${mode}" "${app}" "${title}" /status.php & spid=$!
  for ((i = 0; i < 200; i++)); do [ -s "${work}/port" ] && break; sleep 0.1; done
  local env=(PATH="${bin}:${PATH}" FAKE_CALLS="${work}/calls" FAKE_WWW="${work}/www" CLOUVE_OPS_PASSWORD=test-ops
             NO_PROXY='*' no_proxy='*' http_proxy= HTTP_PROXY=)
  RC=0
  if [ "${app}" = wordpress ]; then
    OUT="$(env "${env[@]}" WORDPRESS_HOST=wordpress WORDPRESS_DB_HOST=db WORDPRESS_DB_PASSWORD=test-db bash "${wp}" < /dev/null 2>&1)" || RC=$?
  else
    OUT="$(env "${env[@]}" NEXTCLOUD_HOST=nextcloud NEXTCLOUD_URL=https://abc.clouve.app NEXTCLOUD_DB_HOST=db \
      NEXTCLOUD_DB_NAME=nextcloud NEXTCLOUD_DB_USER=nextcloud NEXTCLOUD_DB_PASSWORD=test-db bash "${nc}" < /dev/null 2>&1)" || RC=$?
  fi
  stop; CALLS="$(cat "${work}/calls")"
  NOTE_AFTER="$({ md5sum < "${work}/www/${dir}/needs-attention"; } 2>/dev/null)"; [ "${NOTE_AFTER}" = "${before}" ] && NOTE_AFTER=same
}
for app in wordpress nextcloud; do
  if [ "${app}" = wordpress ]; then T=WordPress DIR=.clouve-state READ="sudo -n cat /var/www/html/.clouve-state/needs-attention"
  else T=Nextcloud DIR=_oc_upgrade READ='sudo -n sh -c "cd /var/www/html/.clouve-state 2>/dev/null || cd /var/www/html/_oc_upgrade && cat needs-attention"'; fi
  R="${REASON//WordPress/${T}}"
  echo "${app}: stopped, with a note"
  run "${app}" stopped plain
  has "it says ${T} is stopped, with the note's reason (WORDS 32)" "${T} is stopped, not starting: ${R}" "${OUT}"
  has "... read the note with sudo -n cat over clouve-ops" "${READ}" "${CALLS}"
  same "... and left it as it was" same "${NOTE_AFTER}"
  same "... exits 3 (RED)" 3 "${RC}"
  lacks "... asked clv-secret for nothing" "clv-secret" "${CALLS}"
  run "${app}" stopped ctl
  lacks "a reason with control characters: none reaches the output" "${ESC}" "${OUT}"
  has "... and the reason still shows" "${T} is stopped, not starting: [31m${R}[0m" "${OUT}"
  echo "${app}: stopped, no note"
  run "${app}" stopped none
  has "it says ${T} is stopped and how to read the note" "${T} is stopped, not starting: a stand-in answers for it, and its note couldn't be read here." "${OUT}"
  echo "${app}: being set up"
  run "${app}" setup none
  # Nextcloud's page also answers during an upgrade (release 5.0.6, D506-12)
  [ "${app}" = wordpress ] && runs="its first install is running" || runs="an install or an upgrade is running"
  has "it says ${T} is being set up" "${T} is being set up: ${runs}, and a stand-in answers until it ends" "${OUT}"
  lacks "... reads no note" "needs-attention" "${CALLS}"
  lacks "... no word of a stop" "is stopped" "${OUT}"
  if [ "${app}" = wordpress ]; then
    lacks "... reads none of the site's tables" "mysql SELECT option" "${CALLS}"
    same "... checks 3 to 6 say they weren't run" 5 "$(grep -c 'not checked: the first install is running' <<< "${OUT}")"
    same "... exits 2 (AMBER)" 2 "${RC}"
  fi
  echo "${app}: serving"
  run "${app}" serving none
  lacks "no word of a stand-in" "stand-in" "${OUT}"
  lacks "... reads no note" "needs-attention" "${CALLS}"
done
# From release 5.0.6 Nextcloud's note is in _oc_upgrade. An image from before it writes .clouve-state, so when that folder
# is there, after a way back too, its note is the one that counts (D506-120).
echo "nextcloud: an image from before release 5.0.6"
DIR=_oc_upgrade R="${REASON//WordPress/Nextcloud}"
run nextcloud stopped plain .clouve-state
has "the note is read from .clouve-state" "Nextcloud is stopped, not starting: ${R}" "${OUT}"
same "... and left as it was" same "${NOTE_AFTER}"
OTHER=_oc_upgrade run nextcloud stopped plain .clouve-state
has "with both folders there, too" "Nextcloud is stopped, not starting: ${R}" "${OUT}"
lacks "... and not the other folder's" "the other folder's note" "${OUT}"
echo; echo "verify-health-standin-wp-nc: ${pass} passed, ${fail} failed"; [ "${fail}" -eq 0 ]
