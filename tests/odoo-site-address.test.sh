#!/bin/bash
# ============================================================================
# The odoo skill's scripts/site-address.sh, and scripts/restore.sh's use of it
# (release 5.0.4, D504-24)
# ============================================================================
# Odoo keeps the address for its emails and links in the database, and from
# 5.0.4 the image freezes it there. So a restore into the live database brings
# another address, and no sign-in corrects it. Checked here, with the remote
# command run by a real bash on a fake /proc/1/environ, update-config.sh, sudo
# and pgrep:
#
#   site-address.sh: runs the image's step with the container's settings and no
#     other, then restarts Odoo; restarts nothing when the container has no
#     ODOO_URL, when the step fails, or when the database doesn't have the
#     address afterwards; does nothing while a stand-in answers; prints no
#     password;
#   restore.sh: runs it after a load into the live database, and not for a copy,
#     nor after a load that failed; says what to do when it fails;
#   the texts: each way to restore into the live database names it.
#
# No Odoo, Docker or ssh; python3 for the stand-in. The real image's part is in
# release 5.0.4's report.
#
# Usage: bash tests/odoo-site-address.test.sh   (exit 0 = all pass)
# ============================================================================
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
skill="${root}/plugins/odoo/skills/odoo"
work="$(mktemp -d "${TMPDIR:-/tmp}/odoo-site-address.XXXXXX")" || exit 1
spid=""
stop() { if [ -n "${spid}" ]; then kill "${spid}" 2> /dev/null; wait "${spid}" 2> /dev/null; fi; spid=""; rm -f "${work}/port"; }
trap 'stop; rm -rf -- "${work}"' EXIT
pass=0 fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; [ -z "${2:-}" ] || printf '       | %s\n' "$2"; }
same() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected: $2; actual: $3"; fi; }
bin="${work}/bin"; mkdir -p "${bin}" "${work}/remote" "${work}/proc/1"
curl="$(command -v curl)"
cat > "${bin}/curl" <<F
#!/bin/bash
a=(); for x in "\$@"; do case "\$x" in http://odoo:8069/*) x="http://127.0.0.1:\$(cat "${work}/port")/\${x#http://odoo:8069/}" ;; esac; a+=("\$x"); done
exec "${curl}" "\${a[@]}"
F
# ssh's end: the remote command runs with a /proc and an update-config.sh of the test's.
cat > "${bin}/sshpass" <<F
#!/bin/bash
[ ! -e "${work}/ssh-fails" ] || exit 255
cmd="\${!#}"; cmd="\${cmd//\/proc\//${work}/proc/}"; cmd="\${cmd//\/clouve\/odoo\/installer\/update-config.sh/${work}/update-config.sh}"
PATH="${work}/remote:\$PATH" exec env -i PATH="${work}/remote:\$PATH" sh -c "\$cmd"
F
cat > "${work}/remote/sudo" <<F
#!/bin/bash
[ "\$1" != -n ] || shift
case "\$1" in
  kill) echo restart >> "${work}/did"; exit 0 ;;
  ODOO_RC=*) echo "load \${*: -2}" >> "${work}/did"; [ ! -e "${work}/load-fails" ]; exit ;;
  odoo) cat > /dev/null; echo "is_neutralized = true"; exit 0 ;;
esac
exec "\$@"
F
printf '#!/bin/sh\necho 9\n' > "${work}/remote/pgrep"
# The image's step: records the settings it was given, and says what the database has at the end.
cat > "${work}/update-config.sh" <<F
#!/bin/bash
echo "address" >> "${work}/did"; env | grep -E '^(ODOO_|DB_|OTHER)' | LC_ALL=C sort > "${work}/settings"
[ ! -e "${work}/step-fails" ] || { echo "password authentication failed"; exit 2; }
[ ! -e "${work}/no-database" ] || { echo "Database 'odoo' does not exist yet. Skipping URL configuration."; exit 0; }
echo "  Current web.base.url in database: \$(cat "${work}/has" 2>/dev/null || echo "\$ODOO_URL")"
F
printf '#!/bin/bash\nexit 2\n' > "${bin}/clv-secret"
chmod 755 "${bin}"/* "${work}/remote"/* "${work}/update-config.sh"
mkdir -p "${work}/proc/9"; printf '%s\0' /usr/bin/python3 /usr/bin/odoo > "${work}/proc/9/cmdline"; printf '%s\0' /usr/bin/tini -- > "${work}/proc/1/cmdline"
serve() { stop; python3 -I "${root}/tests/lib/standin-http/serve.py" "${work}/port" "$1" odoo Odoo /web/health & spid=$!
  local i; for ((i = 0; i < 100; i++)); do [ ! -s "${work}/port" ] || return 0; sleep 0.1; done; }
url="https://erp.example.test"
started() { printf '%s\0' PATH=/usr/bin ODOO_DB_HOST=db ODOO_DB_USER=odoo "ODOO_DB_PASSWORD=s3cret pw" ODOO_DB_NAME=odoo ODOO_MASTER_PASSWORD=master-pw OTHER=x ${1+"$1"} > "${work}/proc/1/environ"; }
run() { : > "${work}/did"; : > "${work}/settings"; local s="$1"; shift
  out="$(env PATH="${bin}:${PATH}" ODOO_HOST=odoo ODOO_DB_NAME=odoo CLOUVE_OPS_PASSWORD=ops-pw NO_PROXY='*' no_proxy='*' http_proxy= bash "${skill}/scripts/${s}" "$@" 2>&1)"; rc=$?; did="$(paste -sd, "${work}/did")"; }
no_secret() { case "${out}" in *s3cret* | *master-pw* | *ops-pw*) bad "... no password is printed" ;; *) ok "... no password is printed" ;; esac; }

echo "site-address.sh"
serve serving; started "ODOO_URL=${url}"
run site-address.sh
same "it sets the address, then restarts Odoo" "0 address,restart" "${rc} ${did}"
same "... and says both" "The address in Odoo's emails and links is ${url}. Odoo restarts now, which takes a few seconds; people stay signed in|Odoo is back" "$(paste -sd'|' <<< "${out}")"
no_secret
same "the image's step gets the settings it reads, and no other" \
  "ODOO_DB_HOST=db|ODOO_DB_NAME=odoo|ODOO_DB_PASSWORD=s3cret pw|ODOO_DB_USER=odoo|ODOO_URL=${url}" "$(paste -sd'|' "${work}/settings")"
for none in "" "ODOO_URL="; do
  started ${none:+"${none}"}; run site-address.sh
  same "no address in the container (${none:-not set}): nothing is done" "1 " "${rc} ${did}"
  same "... and it says so" "The address in Odoo's emails and links wasn't set: the Odoo container has no ODOO_URL. Odoo wasn't restarted" "${out}"
done
started "ODOO_URL=${url}"
couldnt="The address in Odoo's emails and links wasn't set: the image's update-config.sh couldn't write it to the database. Odoo wasn't restarted"
for how in step-fails no-database; do
  : > "${work}/${how}"; run site-address.sh; rm "${work}/${how}"
  same "${how}: no restart, and it says so" "1 address ${couldnt}" "${rc} ${did} ${out}"
done
echo "http://localhost:8069" > "${work}/has"; run site-address.sh; rm "${work}/has"
same "the database keeps another address: no restart, and it says so" "1 address ${couldnt}" "${rc} ${did} ${out}"
: > "${work}/ssh-fails"; run site-address.sh; rm "${work}/ssh-fails"
same "the ssh fails: it says so, with its exit" "1  The address in Odoo's emails and links wasn't set: the command in the Odoo container failed (exit 255). Odoo wasn't restarted" "${rc} ${did} ${out}"
run site-address.sh odoo
same "an argument: nothing is done" "64 " "${rc} ${did}"
serve setup; run site-address.sh
case "${rc} ${did} ${out}" in "1  Nothing was done. Odoo is being set up"*) ok "a stand-in answers: nothing is done, and it says why" ;; *) bad "a stand-in answers: nothing is done, and it says why" "${rc} ${did} ${out}" ;; esac

echo "restore.sh"
serve serving
run restore.sh odoo /tmp/b.zip --prod
same "into the live database: the load, the address, the restart" "0 load odoo /tmp/b.zip,address,restart" "${rc} ${did}"
no_secret
run restore.sh odoo-copy /tmp/b.zip
same "a copy: the load and nothing else" "0 load odoo-copy /tmp/b.zip" "${rc} ${did}"
run restore.sh other /tmp/b.zip --prod
same "--prod under another name: the load and nothing else" "0 load other /tmp/b.zip" "${rc} ${did}"
: > "${work}/load-fails"; run restore.sh odoo /tmp/b.zip --prod; rm "${work}/load-fails"
same "a load that fails: no address and no restart" "load odoo /tmp/b.zip" "${did}"
if [ "${rc}" -ne 0 ]; then ok "... and it fails"; else bad "... and it fails"; fi
: > "${work}/step-fails"; run restore.sh odoo /tmp/b.zip --prod; rm "${work}/step-fails"
same "the address step fails: restore.sh fails" "1 load odoo /tmp/b.zip,address" "${rc} ${did}"
case "${out}" in *"${couldnt}"*"[odoo/restore] the backup is loaded, but the step above didn't finish"*"When what the line above names is put right, run: bash ${skill}/scripts/site-address.sh"*) ok "... and says what is done and what to run" ;; *) bad "... and says what is done and what to run" "${out}" ;; esac
case "${out}" in *"[odoo/restore] done."*) bad "... and doesn't say done" ;; *) ok "... and doesn't say done" ;; esac

echo "The texts"
step='bash /clouve/skills/odoo/plugin/skills/odoo/scripts/site-address.sh'
after() { awk -v a="$2" -v s="${step}" 'index($0, a) { on = 1 } on && index($0, s) { print "yes"; exit }' "${skill}/$1"; }
same "restore-and-clone.md: after the load into the live database" yes "$(after playbooks/restore-and-clone.md 'odoo db load -f --move ${ODOO_DB_NAME}')"
same "harden-db-manager.md: after the manager is closed" yes "$(after playbooks/harden-db-manager.md '^list_db = True$/list_db = False/')"

# shellcheck source=lib/early-grep.sh
. "${root}/tests/lib/early-grep.sh"
early_grep_check ok bad "${root}/tests/odoo-site-address.test.sh" || bad "tests/lib/early-grep.sh is there and runs"
echo; echo "odoo-site-address: ${pass} passed, ${fail} failed"; [ "${fail}" -eq 0 ]
