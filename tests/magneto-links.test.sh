#!/usr/bin/env bash
# Every link from a skill into Clouve's magneto repo leads to what it names (D503-1357, FR6's m2), checked against a
# magneto checkout.
#
# The Nextcloud skill linked 238 times to line ranges in magneto's files (#L363-L364), and each bundle that moved the
# image's lines broke some of them: 19 of the 27 links into entrypoint.sh opened another step, and two into lib.sh
# were one line off, while the changelog said they were right. A link now names the part of the file it means, in its
# text, and has no line anchor, so a later landing can only break it by removing or renaming that part, which this
# test then reports. The link text is "<file>, <part>", where <file> is the end of the linked path and <part> is one of:
#   step N (title), or steps N (title) and M (title)
#                                  a step of the script, a line "# --- N. title ---" or "# N. title" at the start of a
#                                  line; the title in the link is the start of the step's own, up to the end of a word,
#                                  so a step that is renumbered, retitled or put in another's place fails the link;
#   `text`                         text that is in the file as written: a function, a setting, a command, a key;
#   § Heading                      a heading of the file; a link into a .md file then ends in #<GitHub's anchor
#                                  for it>, and a link into any other file has no anchor (GitHub shows those files
#                                  as code).
# A link whose text is the file alone (the end of the linked path) means the whole file.
#
# Checks, in every file under plugins/:
#   - each link into magneto (github.com/Clouve/magneto/blob/... or /tree/...) is on the develop branch, which the
#     images are built from, and its path is a file (blob) or a folder (tree) of the checkout;
#   - no link into magneto has a line anchor (#L...), and no link text ends in line numbers (lib.sh:681);
#   - a link whose text is "<file>, <part>" names a step, a text or a heading that the file has, and its anchor is
#     the heading's, or there is none;
#   - an anchor on any other link into a .md file is one of that file's headings;
#   - the rule finds links at all: more than 200, with each kind of part among them (so a broken pattern can't pass);
# and the volume sizes the skills give (F-MKT-17, D503-1389): a markdown line of a skill that names one of its app's
# volumes in backticks (apps/<skill>/clv-docker-compose.yml, and the Customer Kit's or the Education Kit's for their
# apps) and then a size in GB, GiB or Gi, before it names another volume, gives the size the manifest has; and the
# rule finds the sizes that the nextcloud, gibbon and wordpress skills give. The nextcloud skill said 20 GB for
# nextclouddata, and the manifest has said 100 since 2026-10-29;
# and no line of this test pipes into a grep that can stop early (tests/lib/early-grep.sh says why).
#
# It needs a magneto checkout beside this one (../magneto), or MAGNETO_DIR set to one. Without one it checks nothing,
# says so and fails: it never passes on a missing checkout. Needs python3, no Docker.
#
# Usage: bash tests/magneto-links.test.sh   (exit 0 = all pass; -h or --help alone prints this header)
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/.." && pwd)"
case "$#:${1-}" in
  0:) ;;
  1:-h | 1:--help) sed -n '/^#!/d; /^#/!q; s/^# \{0,1\}//; p' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) echo "magneto-links: it takes no arguments (-h or --help alone prints its header)" >&2; exit 2 ;;
esac
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok    $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; [ -z "${2-}" ] || printf '%s\n' "$2" | sed 's/^/      /'; }

magneto="${MAGNETO_DIR:-${root}/../magneto}"
if [ ! -d "${magneto}/apps" ] || [ ! -f "${magneto}/build.sh" ]; then
  bad "a magneto checkout to check the links against" \
    "There is no magneto checkout at ${magneto}, so no link was checked. Put one beside this checkout (../magneto), or set MAGNETO_DIR to one."
  echo
  echo "magneto-links: ${pass} passed, ${fail} failed"
  exit 1
fi
magneto="$(cd "${magneto}" && pwd)"

# The checks: one line per check, "ok<TAB>name" or "bad<TAB>name<TAB>details", details' lines joined by \x1f.
results="$(python3 -I - "${root}" "${magneto}" <<'PY'
import os, re, sys
root, mag = sys.argv[1], sys.argv[2]
URL = re.compile(r"https://github\.com/Clouve/magneto/(blob|tree)/([^/\s)>]+)/([^\s)>#]*)(#[^\s)>]*)?")
MD = re.compile(r"\[([^\]]*)\]\((https://github\.com/Clouve/magneto/[^)\s]*)\)")
out = []
def res(name, problems):
    out.append("ok\t" + name if not problems else "bad\t" + name + "\t" + "\x1f".join(problems[:40]))
def slug(h):
    return re.sub(r"[^\w\- ]", "", h.strip().lower()).replace(" ", "-")
cache = {}
def text_of(path):
    if path not in cache:
        try: cache[path] = open(os.path.join(mag, path), encoding="utf-8", errors="replace").read()
        except OSError: cache[path] = None
    return cache[path]
def headings(path):
    t = text_of(path) or ""
    return [m.group(1).strip() for m in re.finditer(r"(?m)^#{1,6} +(.+?) *#*$", t)]
links = []   # (where, text or None, kind, branch, path, frag)
for d, dirs, files in os.walk(os.path.join(root, "plugins")):
    dirs[:] = [x for x in dirs if x != ".git"]
    for f in files:
        full = os.path.join(d, f)
        try: lines = open(full, encoding="utf-8").read().split("\n")
        except (UnicodeDecodeError, OSError): continue
        rel = os.path.relpath(full, root)
        for i, line in enumerate(lines, 1):
            texts = {m.start(2): m.group(1) for m in MD.finditer(line)}
            for m in URL.finditer(line):
                links.append((f"{rel}:{i}", texts.get(m.start()), m.group(1), m.group(2), m.group(3).rstrip("/"), (m.group(4) or "")[1:]))
branch, missing, anchors, numbers, parts, frags = [], [], [], [], [], []
kinds = {"step": 0, "text": 0, "heading": 0, "file": 0}
STEP = r"\d+ \([^()]+\)"
def step_titles(body):
    out = {}
    for line in body.split("\n"):
        m = re.match(r"# --- (\d+)\. (.*?) -+\s*$", line) or re.match(r"# (\d+)\. (.*?)\s*$", line)
        if m: out.setdefault(m.group(1), m.group(2))
    return out
for where, text, kind, br, path, frag in links:
    url = f"{kind}/{br}/{path}" + (f"#{frag}" if frag else "")
    if br != "develop": branch.append(f"{where}: {url}")
    full = os.path.join(mag, path)
    if not (os.path.isfile(full) if kind == "blob" else os.path.isdir(full)):
        missing.append(f"{where}: {url} (no such {'file' if kind == 'blob' else 'folder'} in the checkout)"); continue
    if re.fullmatch(r"L\d+(-L\d+)?", frag): anchors.append(f"{where}: {url}")
    if text is not None and re.search(r":\d+(-\d+)?$", text): numbers.append(f"{where}: [{text}]")
    named = False
    if text is not None and kind == "blob":
        name, sep, part = text.partition(", ")
        if text == path or path.endswith("/" + text):
            kinds["file"] += 1; named = True
            if frag and not path.endswith(".md"): frags.append(f"{where}: [{text}] has #{frag} on a file that isn't markdown")
        elif sep and (path == name or path.endswith("/" + name)):
            named = True; body = text_of(path) or ""
            if part.startswith("§ "):
                kinds["heading"] += 1; h = part[2:]
                if h not in headings(path): parts.append(f"{where}: [{text}]: no heading \"{h}\" in {path}")
                elif path.endswith(".md") and frag != slug(h): parts.append(f"{where}: [{text}] should end in #{slug(h)}, not #{frag}")
                elif not path.endswith(".md") and frag: parts.append(f"{where}: [{text}] has #{frag} on a file that isn't markdown")
            elif re.fullmatch(rf"steps? {STEP}((, {STEP})*,? and {STEP})?", part):
                kinds["step"] += 1
                have = step_titles(body)
                for n, title in re.findall(r"(\d+) \(([^()]+)\)", part):
                    if n not in have: parts.append(f"{where}: [{text}]: no step {n} in {path}")
                    elif not (have[n].startswith(title) and have[n][len(title):len(title) + 1] in ("", " ", ",", ".", "?")):
                        parts.append(f"{where}: [{text}]: step {n} of {path} is \"{have[n]}\", not \"{title}\"")
            elif re.fullmatch(r"steps? \d+((, \d+)*,? and \d+)?", part):
                kinds["step"] += 1
                parts.append(f"{where}: [{text}]: a step's number needs its title, as in \"step 9 (cron)\"")
                if frag: parts.append(f"{where}: [{text}] has #{frag}; a step needs no anchor")
            elif re.fullmatch(r"`[^`]+`", part):
                kinds["text"] += 1
                if part[1:-1] not in body: parts.append(f"{where}: [{text}]: {path} has no {part}")
                if frag: parts.append(f"{where}: [{text}] has #{frag}; a named text needs no anchor")
            else:
                parts.append(f"{where}: [{text}]: \"{part}\" is not a step, a `text` or a § heading")
    if frag and not named and not re.fullmatch(r"L\d+(-L\d+)?", frag):
        if not path.endswith(".md"): frags.append(f"{where}: {url}: an anchor on a file that isn't markdown")
        elif frag not in {slug(h) for h in headings(path)}: frags.append(f"{where}: {url}: no heading with that anchor")
res("every link into magneto is on the develop branch", branch)
res("every link into magneto leads to a file or folder of the checkout", missing)
res("no link into magneto has a line anchor (#L...)", anchors)
res("no link text into magneto ends in line numbers", numbers)
res("every \"<file>, <part>\" link names a step, a text or a heading that its file has", parts)
res("every other anchor into magneto is a heading of its .md file", frags)
few = [] if len(links) > 200 else [f"only {len(links)} links found"]
few += [f"no link names a {k}" for k, v in kinds.items() if v == 0]
res(f"the rule finds the links ({len(links)}; steps {kinds['step']}, texts {kinds['text']}, headings {kinds['heading']}, whole files {kinds['file']})", few)
# Each skill's volume sizes against its app's manifest (F-MKT-17, D503-1389). A line of a skill's markdown that names one
# of the manifest's volumes in backticks and then a size in GB, GiB or Gi (before it names another volume) states that
# volume's size on the smallest plan. The Customer Kit's and the Education Kit's manifests count for their apps too.
def volumes(path):
    size, cur = {}, None
    for line in (text_of(path) or "").split("\n"):
        m = re.match(r"\s*- name: ([\w.-]+)\s*$", line)
        if m: cur = m.group(1); continue
        m = re.match(r"\s+size: (\d+)\s*$", line)
        if m and cur: size[cur] = m.group(1); continue
        if re.match(r"\s*- ", line): cur = None
    return size
KITS = {"limesurvey": "crm-kit", "suitecrm": "crm-kit", "gibbon": "education-kit", "moodle": "education-kit"}
SIZE = re.compile(r"\b(\d+(?:\.\d+)?) ?(?:GB|GiB|Gi)\b")
wrong, found = [], {}
for plugin in sorted(os.listdir(os.path.join(root, "plugins"))):
    man = f"apps/{plugin}/clv-docker-compose.yml"
    if text_of(man) is None: continue
    size = volumes(man)
    if plugin in KITS:
        for k, v in volumes(f"bundles/{KITS[plugin]}/clv-docker-compose.yml").items(): size.setdefault(k, v)
    if not size: wrong.append(f"{man}: no volume sizes read"); continue
    names = re.compile(r"`(" + "|".join(re.escape(n) for n in sorted(size, key=len, reverse=True)) + r")`")
    for d, dirs, files in os.walk(os.path.join(root, "plugins", plugin, "skills")):
        for f in files:
            if not f.endswith(".md"): continue
            full = os.path.join(d, f); rel = os.path.relpath(full, root)
            for i, line in enumerate(open(full, encoding="utf-8").read().split("\n"), 1):
                ms = list(names.finditer(line))
                for k, m in enumerate(ms):
                    end = ms[k + 1].start() if k + 1 < len(ms) else len(line)
                    s = SIZE.search(line, m.end(), end)
                    if not s: continue
                    found[plugin] = found.get(plugin, 0) + 1
                    if float(s.group(1)) != float(size[m.group(1)]):
                        wrong.append(f"{rel}:{i}: `{m.group(1)}` {s.group(0)}, the manifest's {size[m.group(1)]} ({man})")
res("every skill's volume sizes are its manifest's (" + ", ".join(f"{p} {n}" for p, n in found.items()) + ")", wrong)
missing = [f"no volume size found in the {p} skill" for p in ("nextcloud", "gibbon", "wordpress") if not found.get(p)]
res("the size rule finds the sizes the nextcloud, gibbon and wordpress skills give", missing)
# A deployment's real sizes come from df (D503-1389): one made before 2026-10-29 may still have 20 GB for nextclouddata.
sk = open(os.path.join(root, "plugins/nextcloud/skills/nextcloud/SKILL.md"), encoding="utf-8").read()
space = next((l for l in sk.split("\n") if l.startswith("**Space.**")), "")
pb = open(os.path.join(root, "plugins/nextcloud/skills/nextcloud/playbooks/free-up-space.md"), encoding="utf-8").read()
step1 = pb.split("### 1. Measure", 1)[1].split("\n### ", 1)[0] if "### 1. Measure" in pb else ""
miss = [f"SKILL.md's Space paragraph has no {w}" for w in ("`df`", "playbooks/free-up-space.md#1-measure", "2026-10-29")
        if w not in space]
miss += [] if "df -Ph /var/www/html" in step1 else ["free-up-space.md's step 1 has no df -Ph /var/www/html"]
res("the nextcloud skill takes a deployment's real sizes from df, not from its text", miss)
print("\n".join(out))
PY
)" || { bad "the checks ran (python3)" "${results}"; results=""; }
while IFS=$'\t' read -r verdict name details; do
  [ -n "${verdict}" ] || continue
  if [ "${verdict}" = ok ]; then ok "${name}"; else bad "${name}" "${details//$'\x1f'/$'\n'}"; fi
done <<< "${results}"

# The check for pipes into a grep that stops early (D501-415, D501-431), on this test's own lines.
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"
early_grep_check ok bad "${here}/magneto-links.test.sh" || bad "tests/lib/early-grep.sh is there and runs"

echo
echo "magneto-links: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]
