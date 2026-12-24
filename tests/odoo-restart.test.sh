#!/bin/bash
# ============================================================================
# The odoo skill's scripts/restart.sh and scripts/verify-health.sh against the
# stand-in (D503-1346)
# ============================================================================
# From 5.0.3 a stand-in answers on port 8069, /web/health included, while
# Odoo's start is stopped for Clouve support or its first install runs. A
# SIGHUP then ends the start, and the skill's old loop took the stand-in's 200
# for "Odoo is back". Against tests/lib/standin-http/serve.py, through the
# real curl, with the remote command run by a real sh on fake pgrep and sudo:
#
#   verify-health.sh: serving, 0; stopped, 1 with the note's reason (control
#     characters removed, the note left as it was) or how to read it; being
#     set up, 1, and no note read; nothing answers, 1;
#   restart.sh: serving, one SIGHUP to PID 1, "Odoo is back", 0; stopped or
#     being set up, no ssh for a signal, and the reason; Odoo not running
#     though no stand-in answers, no signal; Odoo gone after the signal and a
#     stand-in in its place, never "Odoo is back".
#
# /proc in the remote command is read from a fake folder. No Odoo, Docker or
# ssh; python3 for the stand-in. About a minute: one case waits its 60 seconds
# out. The real image's part is in magneto's tests.
#
# Usage: bash tests/odoo-restart.test.sh   (exit 0 = all pass)
# ============================================================================
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
s="${root}/plugins/odoo/skills/odoo/scripts"
work="$(mktemp -d "${TMPDIR:-/tmp}/odoo-restart.XXXXXX")" || exit 1
spid=""
stop() { if [ -n "${spid}" ]; then kill "${spid}" 2> /dev/null; wait "${spid}" 2> /dev/null; fi; spid=""; }
trap 'stop; rm -rf -- "${work}"' EXIT
pass=0 fail=0
ok() { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; [ -z "${2:-}" ] || printf '       | %s\n' "$2"; }
same() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected: $2; actual: $3"; fi; }
bin="${work}/bin"; mkdir -p "${bin}" "${work}/remote" "${work}/note"
curl="$(command -v curl)"
cat > "${bin}/curl" <<F
#!/bin/bash
a=(); for x in "\$@"; do case "\$x" in http://odoo:8069/*) x="http://127.0.0.1:\$(cat "${work}/port")/\${x#http://odoo:8069/}" ;; esac; a+=("\$x"); done
exec "${curl}" "\${a[@]}"
F
# ssh's end: the remote command runs in a sh whose /proc is a folder of the test's
cat > "${bin}/sshpass" <<F
#!/bin/bash
cmd="\${!#}"; printf '%s\n' "\$cmd" >> "${work}/ssh"
[ ! -e "${work}/ssh-fails" ] || exit 255
cmd="\${cmd//\/proc\//${work}/proc/}"; cmd="\${cmd//\/var\/lib\/odoo\/.clouve-state/${work}/note}"
PATH="${work}/remote:\$PATH" exec sh -c "\$cmd"
F
printf '#!/bin/sh\ncat "%s/children"\n' "${work}" > "${work}/remote/pgrep"
cat > "${work}/remote/sudo" <<F
#!/bin/bash
[ "\$1" != -n ] || shift
if [ "\$1" = kill ]; then echo "\$*" >> "${work}/kills"; [ ! -e "${work}/after" ] || cp "${work}/after" "${work}/port"; exit 0; fi
exec "\$@"
F
printf '#!/bin/bash\necho "clv-secret $*" >> "%s/secret"\nexit 2\n' "${work}" > "${bin}/clv-secret"
chmod 755 "${bin}"/* "${work}/remote"/*
serve() { python3 -I "${root}/tests/lib/standin-http/serve.py" "$1" "$2" odoo Odoo /web/health & spid=$!
  local i; for ((i = 0; i < 100; i++)); do [ ! -s "$1" ] || return 0; sleep 0.1; done; }
# proc PID1 CHILD: the two command lines ("" for no child)
proc() { rm -rf "${work}/proc"; mkdir -p "${work}/proc/1" "${work}/proc/7" "${work}/proc/9"
  printf '%s\0' $1 > "${work}/proc/1/cmdline"; printf '%s\0' sshd: -D > "${work}/proc/7/cmdline"; printf '%s\0' $2 > "${work}/proc/9/cmdline"
  printf '7\n9\n' > "${work}/children"; }
tini="/usr/bin/tini -- /clouve/odoo/installer/entrypoint.sh odoo"
odoo="/usr/bin/python3 /usr/bin/odoo -c /etc/odoo/odoo.conf --db_password=SECRETPW"
start="/bin/bash /clouve/odoo/installer/entrypoint.sh odoo"
run() { : > "${work}/ssh"; : > "${work}/kills"; : > "${work}/secret"
  out="$(env PATH="${bin}:${PATH}" ODOO_HOST=odoo CLOUVE_OPS_PASSWORD=x NO_PROXY='*' no_proxy='*' http_proxy= bash "${s}/$1" 2>&1)"; rc=$?; kills="$(paste -sd, "${work}/kills")"; }
why="the installed Odoo in the database 'odoo' is gone"
note() { printf 'reason=%s\nsince=x\n' "$1" > "${work}/note/needs-attention"; }

echo "Odoo serves"
serve "${work}/port" serving; proc "${tini}" "${odoo}"
run verify-health.sh; same "verify-health.sh says so" "0 Odoo answers (/web/health returns 200)" "${rc} ${out}"
run restart.sh; same "restart.sh: one SIGHUP to PID 1, and Odoo is back" "0 kill -HUP 1 Odoo is back" "${rc} ${kills} ${out}"
proc "${odoo}" ""; run restart.sh
same "... and on an older image, where Odoo is PID 1" "0 kill -HUP 1 Odoo is back" "${rc} ${kills} ${out}"
proc "${tini}" "${start}"; run restart.sh
same "Odoo isn't running yet, though no stand-in answers: no signal" "1 0" "${rc} $(grep -c . "${work}/kills")"
case "${out}" in "Nothing was restarted: Odoo isn't running in its container."*) ok "... and it says so" ;; *) bad "... and it says so" "${out}" ;; esac
: > "${work}/ssh-fails"; run restart.sh; rm "${work}/ssh-fails"
same "the ssh fails: it says so, with its exit" "1 Nothing was restarted: the command in the Odoo container failed (exit 255)" "${rc} ${out}"
same "nothing asked clv-secret" "" "$(cat "${work}/secret")"

echo "Odoo is stopped"
stop; rm "${work}/port"; serve "${work}/port" stopped; proc "${tini}" "${start}"; note "${why}"; before="$(md5sum "${work}/note/needs-attention")"
run verify-health.sh; same "verify-health.sh says so, with the note's reason" "1 Odoo is stopped, not starting: ${why}" "${rc} ${out}"
same "... read with sudo -n cat" "sudo -n cat /var/lib/odoo/.clouve-state/needs-attention" "$(cat "${work}/ssh")"
run restart.sh; same "restart.sh sends nothing and gives the reason" "1  Nothing was restarted. Odoo is stopped, not starting: ${why}" "${rc} ${kills} ${out}"
same "the note is as it was" "${before}" "$(md5sum "${work}/note/needs-attention")"
note $'\033[31m'"${why}"$'\r'; run verify-health.sh
same "a reason with control characters: none is printed" "1 Odoo is stopped, not starting: [31m${why}" "${rc} ${out}"
rm "${work}/note/needs-attention"; run verify-health.sh
case "${rc} ${out}" in "1 Odoo is stopped, not starting: a stand-in answers for it, and its note couldn't be read here. Read it with 'sudo cat /var/lib/odoo/.clouve-state/needs-attention'"*) ok "no note: it says how to read it" ;; *) bad "no note: it says how to read it" "${rc} ${out}" ;; esac

echo "Odoo is being set up"
stop; rm "${work}/port"; serve "${work}/port" setup
run verify-health.sh; same "verify-health.sh says so and reads no note" "1 0 1" "${rc} $(grep -c . "${work}/ssh") $(grep -c '^Odoo is being set up: its first install is running' <<< "${out}")"
run restart.sh; same "restart.sh sends nothing: the signal would end the install" "1 0 1" "${rc} $(grep -c . "${work}/ssh") $(grep -c '^Nothing was restarted. Odoo is being set up' <<< "${out}")"

echo "Odoo doesn't come back"
stop; rm "${work}/port"; serve "${work}/standin" stopped; two="${spid}"
serve "${work}/port" serving; cp "${work}/standin" "${work}/after"; proc "${tini}" "${odoo}"; note "${why}"
run restart.sh; kill "${two}"; wait "${two}" 2> /dev/null; rm "${work}/after"
same "a stand-in after the signal is never \"Odoo is back\"" "1 kill -HUP 1 Odoo isn't back after 60 seconds. Odoo is stopped, not starting: ${why}" "${rc} ${kills} ${out}"
stop; run verify-health.sh; same "nothing answers: verify-health.sh fails" "1 Odoo doesn't answer (/web/health returned 000)" "${rc} ${out}"

# shellcheck source=lib/early-grep.sh
. "${root}/tests/lib/early-grep.sh"
early_grep_check ok bad "${root}/tests/odoo-restart.test.sh" || bad "tests/lib/early-grep.sh is there and runs"
echo; echo "odoo-restart: ${pass} passed, ${fail} failed"; [ "${fail}" -eq 0 ]
