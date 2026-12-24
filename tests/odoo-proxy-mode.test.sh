#!/bin/bash
# ============================================================================
# Odoo skill: the proxy_mode step leaves one line, on an old image and a new one
# ============================================================================
# Clouve's Odoo image writes `proxy_mode = True` into odoo.conf from release
# 5.0.4 (D504-24). A deployment on an older image needs it by hand, and Odoo
# doesn't start with a key that is in the file twice. This takes the two
# commands of playbooks/harden-db-manager.md, step 4, out of the playbook and
# runs them as they are written, on each odoo.conf they can meet: with no line
# (an older image), with the line (a new image, or an older one set before),
# with it twice, and with False (Odoo writes the whole file, with every option,
# when somebody sets a master password on an older image). Python's configparser,
# which Odoo reads the file with, reads each result.
#
# Fakes, first on PATH: sshpass (runs the remote command in a real bash, with
# /etc/odoo mapped to a temp folder), sudo and clv-secret. No Odoo, no Docker.
#
# Usage: bash tests/odoo-proxy-mode.test.sh   (exit 0 = all pass)
# ============================================================================

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
playbook="${here}/../plugins/odoo/skills/odoo/playbooks/harden-db-manager.md"
work="$(mktemp -d "${TMPDIR:-/tmp}/odoo-proxy-mode-test.XXXXXX")"
trap 'rm -rf "${work}"' EXIT
pass=0
fail=0

same() {
  if [ "$2" = "$3" ]; then printf '  ok   %s\n' "$1"; pass=$((pass + 1))
  else printf '  FAIL %s\n       expected: %s\n       got:      %s\n' "$1" "$2" "$3"; fail=$((fail + 1)); fi
}

mkdir -p "${work}/bin" "${work}/odoo"
cat > "${work}/bin/sshpass" <<'FAKE'
#!/bin/bash
remote="${*: -1}"
exec bash -c "${remote//\/etc\/odoo/${FAKE_ETC}}"
FAKE
printf '#!/bin/bash\nexec "$@"\n' > "${work}/bin/sudo"
printf '#!/bin/bash\necho test-ops-password\n' > "${work}/bin/clv-secret"
chmod +x "${work}/bin/"*

# Step 4's two bash blocks: the count, then the command that sets the line.
awk -v out="${work}/block" '/^### /{on = ($0 ~ /^### 4\. /)} on && /^```bash$/{n++; w = 1; next} /^```$/{w = 0} w {print > (out n)}' "${playbook}"
same "step 4 has its two commands" "block1 block2" "$(cd "${work}" && echo block*)"
conf="${work}/odoo/odoo.conf"
run() { PATH="${work}/bin:${PATH}" FAKE_ETC="${work}/odoo" ODOO_HOST=odoo bash "${work}/block$1" 2>&1; }
# read_conf: what Odoo's own reader makes of the file: proxy_mode, and the other keys as they were.
read_conf() {
  python3 -I - "${conf}" <<'PY'
import configparser, sys
p = configparser.RawConfigParser()
try:
    p.read(sys.argv[1])
    o = dict(p.items('options'))
    print(o.pop('proxy_mode', 'missing'), ' '.join(f'{k}={v}' for k, v in sorted(o.items())))
except configparser.Error as e:
    print(type(e).__name__)
PY
}
KEYS='dbfilter=^odoo\Z list_db=False'
try() { # NAME, the count before, the lines of odoo.conf before the other two, and after them
  printf '[options]\n%blist_db = False\ndbfilter = ^odoo\\Z\n%b' "$3" "$4" > "${conf}"
  same "$1: the count" "$2" "$(run 1)"
  run 2 > /dev/null
  same "... the command leaves the line once, and the rest as it was" "True ${KEYS}" "$(read_conf)"
  same "... the count is then 1" 1 "$(run 1)"
  run 2 > /dev/null
  same "... and a second run changes nothing" "True ${KEYS}" "$(read_conf)"
}
try "an older image's file, with no line" 0 "" ""
try "a file with the line" 1 "" 'proxy_mode = True\n'
try "a file with the line twice" 2 'proxy_mode = True\n' 'proxy_mode=True\n'
try "a file that Odoo wrote, with False" 0 'proxy_mode = False\n' ""

# No other place in the skill adds the line in a way that can double it.
same "no other command writes proxy_mode" "" \
  "$(grep -rnE 'proxy_mode' "${here}/../plugins/odoo" --include='*.md' --include='*.sh' | grep -E '>>|tee|sed ' | grep -vF "'/^proxy_mode *=/d'" || true)"

echo
echo "odoo-proxy-mode: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
