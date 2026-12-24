#!/usr/bin/env bash
# No command the skills' texts hand the assistant outlives its Bash call unnoticed (D503-943).
#
# The AI Assistant's Bash tool cuts a command after 2 minutes unless the call asks for more, and a cut call gives no
# result and no next step. D503-918 bounded the skills' scripts; this test reads the commands the texts give directly:
# every fenced block tagged bash, sh, shell, console or zsh, or with no tag, in every .md file under plugins/.
#
# A command fails when it can run for 100 seconds or more:
#   loop    a while or until loop that sleeps, with no end this test can read in its condition: a count (-lt N or < N)
#           or a clock ($SECONDS against a variable set to $((SECONDS + N))); or any loop that sleeps and calls curl, wget,
#           nc, ssh, mysql, mysqladmin, mariadb, mariadb-admin, psql, pg_isready or redis-cli, by name or by path, with no
#           limit on the call, since one hung call holds its turn for as long as the server does;
#   count   a loop whose turns (its sleeps, and each --max-time or timeout in it) add up to 100 s or more, a clock of 100 s
#           or more counting its last turn, a for loop that sleeps over anything but {A..B} or seq in numbers, or a sleep
#           in a loop whose length isn't a number;
#   limit   a limit of its own of 100 s or more: timeout N, curl's --max-time N or -m N, --timeout N, wget's -T N, nc's -w N,
#           pg_isready's -t N;
#   sleep   sleeps outside its loops of 100 s or more, or one whose length isn't a number. Shorter ones count on top of
#           each loop and each limit;
#   slow    a call known to take minutes, with no limit of its own: occ.sh setupchecks, and curl on wp-cron.php, which
#           runs every due event in the request;
# unless the text says how to run it: a Bash timeout of 3 minutes or more that is longer than the command, where its length
# can be read, or a run in the background, on a line of the block or within 4 lines of it. A loop in a quoted command (over
# ssh, say) counts like any other.
#
# The rules are first tried on made-up blocks, so a broken pattern can't pass.
#
# Usage: bash tests/skill-wait-text.test.sh [plugins folder]   (exit 0 = all pass)
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
command -v python3 > /dev/null || { echo "skill-wait-text: this test needs python3 on PATH" >&2; exit 1; }
exec python3 -I - "${1:-${here}/../plugins}" <<'PY'
import pathlib, re, sys

LIMIT = 100
NEAR = 4
SHELL = {"", "bash", "sh", "shell", "console", "zsh"}
NAMED = re.compile(r"\b(\d+)[- ]minutes? (?:Bash )?timeout|\btimeout of (\d+) minutes")
BACKGROUND = re.compile(r"\brun_in_background\b")
SHORTEST = 3 * 60  # a named timeout shorter than this is no longer than the tool's own 2 minutes, or barely
UNIT = {"": 1, "s": 1, "m": 60, "h": 3600}
LIMITS = [
    re.compile(r"(?:^|[\s;|&(`])timeout\s+(?:(?:-k|-s|--signal|--kill-after)[ =]?\S+\s+|--\S+\s+)*(\d+)([smh]?)(?=\s)"),
    re.compile(r"--max-time[ =](\d+)()"),
    re.compile(r"\bcurl\b[^|;&]*?\s-m ?(\d+)()"),
    re.compile(r"--timeout[ =](\d+)([smh]?)\b"),
    re.compile(r"\bwget\b[^|;&]*?\s-T ?(\d+)()"),
    re.compile(r"\bnc\b[^|;&]*?\s-\w*w ?(\d+)()"),
    re.compile(r"\bpg_isready\b[^|;&]*?\s-t ?([1-9]\d*)()"),
]
SLEEP = re.compile(r"\bsleep\s+(\d*\.?\d+)([smh]?)")
ANY_SLEEP = re.compile(r"(?:^|[\s;&|(])sleep\s+[\w\"'$.]")
CLIENTS = ("ssh", "mysql", "mysqladmin", "mariadb", "mariadb-admin", "psql", "redis-cli")  # only timeout limits the whole call
CALL = re.compile(r"(?:^|(?<=[\s;&|(`'\"/]))(curl|wget|nc|pg_isready|" + "|".join(CLIENTS) + r")(?=\s|$)")


def limits(text):
    return [int(m[1]) * UNIT[m[2]] for r in LIMITS for m in r.finditer(text)]


def loops(text):
    """(keyword, condition, body, start, end) of each loop, from its keyword to its done."""
    for m in re.finditer(r"(?:^|[\s;&|(`'\"])(while|until|for)\s", text):
        depth, body_at = 0, None
        for w in re.finditer(r"(?:^|(?<=[\s;&|(]))(do|done)(?=$|[\s;&|)<`'\"])", text[m.end():]):
            if w[1] == "do":
                depth += 1
                body_at = w.end() if body_at is None else body_at
            else:
                depth -= 1
                if depth == 0:
                    yield m[1], text[m.end():m.end() + body_at - 2], text[m.end() + body_at:m.end() + w.start()], m.start(1), m.end() + w.end()
                    break


def naps(text):
    return sum(float(a) * UNIT[b] for a, b in SLEEP.findall(text))


def unbounded(text):
    """The calls in a loop with no limit of their own. CLIENTS have none but timeout: their connect limits (ConnectTimeout,
    --connect-timeout, PGCONNECT_TIMEOUT) end with the connection."""
    out = []
    for call in re.split(r"[\n;|]|&&", text):
        for m in CALL.finditer(call):
            if not (LIMITS[0].search(call[:m.start()]) if m[1] in CLIENTS else limits(call)):
                out.append(m[1])
    return out


def turns_of(cond):
    """How many turns a for loop over {A..B}, {A..B..S} or seq in numbers takes, or None."""
    m = re.search(r"\{(-?\d+)\.\.(-?\d+)(?:\.\.(-?\d+))?\}", cond)
    if m:
        first, last, step = int(m[1]), int(m[2]), abs(int(m[3] or 1)) or 1
        return abs(last - first) // step + 1
    m = re.search(r"\bseq((?:\s+-?\d+){1,3})\s*(?=[)`;]|$)", cond)
    if not m:
        return None
    n = [int(x) for x in m[1].split()]
    first, step, last = (1, 1, n[0]) if len(n) == 1 else (n[0], 1, n[1]) if len(n) == 2 else n
    return max(0, (last - first) // step + 1) if step else None


def why(code):
    """(why a block can run for LIMIT seconds or more, those seconds or None when they can't be read), for each reason."""
    code = re.sub(r"\\\n", " ", re.sub(r"(?m)^\s*#.*$", "", code))
    found = list(loops(code))
    outside = code
    for *_, start, end in found:
        outside = outside[:start] + " " * (end - start) + outside[end:]
    before = naps(outside)
    out = [(f"sleep: {before:g} s", before)] if before >= LIMIT else []
    if len(ANY_SLEEP.findall(outside)) != len(SLEEP.findall(outside)):
        out.append(("sleep: one outside its loops isn't a number", None))

    def add(kind, total):
        if total + before >= LIMIT:
            out.append((f"{kind}: {'up to ' if kind == 'count' else ''}{total + before:g} s", total + before))

    for word, cond, body, *_ in found:
        if not ANY_SLEEP.search(body):
            continue
        for call in sorted(set(unbounded(cond + ";" + body))):
            out.append((f"loop: {call} in it has no limit", None))
        if len(ANY_SLEEP.findall(body)) != len(SLEEP.findall(body)):
            out.append(("count: a sleep in it isn't a number", None))
        each = naps(body) + sum(limits(cond + ";" + body))
        if word != "for":
            turns = re.search(r"\s-lt (\d+)\b|<\s*(\d+)\b", cond)
            clock = re.search(r"\bSECONDS\b", cond) and re.search(r"\bSECONDS ?\+ ?(\d+)", code)
            if clock or turns:
                add("count", int(clock[1]) + each if clock else int(turns[1] or turns[2]) * each)
            else:
                out.append(("loop: no count or clock in its condition ends it", None))
            continue
        n = turns_of(cond)
        if n is None:
            out.append(("count: its turns can't be counted", None))
        else:
            add("count", n * each)
    for s in limits(code):
        add("limit", s)
    for call in re.split(r"[\n;|]", code):
        slow = "occ.sh setupchecks" if re.search(r"\bocc(\.sh)? setupchecks\b", call) else \
            "wp-cron.php" if re.search(r"\bcurl\b.*wp-cron\.php", call) else ""
        if slow and not limits(call):
            out.append((f"slow: {slow} with no limit", None))
    return out


def blocks(text):
    """(first line, last line, code) of each shell block; the lines are its fences' (from 0)."""
    lines, start, tag, fence = text.splitlines(), None, "", ""
    for i, line in enumerate(lines):
        m = re.match(r"\s*(?:>\s*)*(`{3,}|~{3,})\s*([\w-]*)", line)
        if start is None and m:
            start, fence, tag = i, m[1], m[2].lower()
        elif start is not None and m and m[1].startswith(fence) and not m[2]:
            if tag in SHELL:
                yield start, i, "\n".join(lines[start + 1:i])
            start = None


def problems(text):
    lines = text.splitlines()
    for a, b, code in blocks(text):
        near = "\n".join(lines[max(0, a - NEAR):b + 1 + NEAR])
        if BACKGROUND.search(near):
            continue
        named = max((60 * int(m[1] or m[2]) for m in NAMED.finditer(near)), default=0)
        for what, seconds in why(code):
            if named < SHORTEST or (seconds or 0) > named:
                yield a + 2, what


failed = passed = 0


def check(name, good, detail=()):
    global failed, passed
    passed, failed = passed + good, failed + (not good)
    print(f"  {'ok  ' if good else 'FAIL'} {name}")
    for d in detail:
        print(f"       | {d}")


print("The rules, on made-up blocks")
F = "```"
CASES = [
    ("an endless until", f"{F}bash\nuntil curl -m 5 -sf http://x/; do sleep 5; done; echo up\n{F}", "loop"),
    ("an endless while over lines", f"{F}\nwhile ! nc -z -w 2 x 80\ndo\n  sleep 2\ndone\n{F}", "loop"),
    ("a while with a count", f"{F}bash\nn=0; while [ $n -lt 9 ]; do n=$((n+1)); sleep 5; done\n{F}", ""),
    ("a loop in a quoted command", f"{F}bash\nssh h 'until test -e x; do sleep 5; done'\n{F}", "loop"),
    ("a loop in a double-quoted command", f'{F}bash\nssh h "until test -e x; do sleep 5; done"\n{F}', "loop"),
    ("a clocked loop with a curl with no limit", f"{F}bash\nend=$((SECONDS + 60)); while [ $SECONDS -lt $end ]; do curl -s http://x/ && break; sleep 5; done\n{F}", "loop"),
    ("a counted loop with an unbounded curl as its condition", f"{F}bash\nuntil curl -s http://x/ || [ $n -lt 9 ]; do sleep 5; done\n{F}", "loop"),
    ("a loop whose ssh has a ConnectTimeout alone", f"{F}bash\nfor i in {{1..5}}; do ssh -o ConnectTimeout=5 h true && break; sleep 2; done\n{F}", "loop"),
    ("a loop whose ssh runs under timeout", f"{F}bash\nfor i in {{1..5}}; do timeout 10 ssh h true && break; sleep 2; done\n{F}", ""),
    *[(f"a loop whose {c.split()[0]} has a connect limit alone", f"{F}bash\nfor i in {{1..5}}; do {c} && break; sleep 2; done\n{F}", "loop")
      for c in ("mysqladmin --connect-timeout=5 ping", "mariadb-admin --connect-timeout=5 ping", "mariadb -h db -e 'select 1'", "psql 'connect_timeout=5' -c 'select 1'", "redis-cli -t 5 ping")],
    ("a loop whose mysqladmin runs under timeout", f"{F}bash\nfor i in {{1..5}}; do timeout 10 mysqladmin ping && break; sleep 2; done\n{F}", ""),
    ("a loop whose pg_isready has a limit", f"{F}bash\nfor i in {{1..5}}; do pg_isready -h db -t 5 && break; sleep 2; done\n{F}", ""),
    ("a loop whose pg_isready has its limit off", f"{F}bash\nfor i in {{1..5}}; do pg_isready -h db -t 0 && break; sleep 2; done\n{F}", "loop"),
    ("a loop whose redis-cli has no argument", f"{F}bash\nfor i in {{1..5}}; do echo PING | redis-cli; sleep 2; done\n{F}", "loop"),
    ("a loop whose curl is named by its path", f"{F}bash\nfor i in {{1..5}}; do /usr/bin/curl -fsS http://x/ && break; sleep 2; done\n{F}", "loop"),
    ("a loop whose curl by its path has a limit", f"{F}bash\nfor i in {{1..5}}; do /usr/bin/curl -m 5 http://x/ && break; sleep 2; done\n{F}", ""),
    ("a loop whose nc has a limit", f"{F}bash\nfor i in {{1..9}}; do nc -z -w 5 h 80 && break; sleep 2; done\n{F}", ""),
    ("a loop that sleeps for part of a second", f"{F}bash\nuntil test -e x; do sleep 0.5; done\n{F}", "loop"),
    ("a loop that sleeps for a variable's time", f"{F}bash\nfor i in {{1..5}}; do sleep $n; done\n{F}", "count"),
    ("a sleep of 150 s", f"{F}bash\nsleep 150\n{F}", "sleep"),
    ("a sleep for a variable's time outside a loop", f"{F}bash\nsleep \"${{WAIT:-150}}\"; echo up\n{F}", "sleep"),
    ("a sleep of 50 s", f"{F}bash\nsleep 50; echo up\n{F}", ""),
    ("a sleep before a clocked loop", f"{F}bash\nsleep 30; end=$((SECONDS + 85)); while [ $SECONDS -lt $end ]; do sleep 5; done\n{F}", "count"),
    ("a sleep before a curl of 90 s", f"{F}bash\nsleep 20\ncurl --max-time 90 http://x/\n{F}", "limit"),
    ("a while whose turns add up", f"{F}bash\nn=0; while [ $n -lt 18 ]; do n=$((n+1)); curl --max-time 5 http://x/ && break; sleep 5; done\n{F}", "count"),
    ("a while on a clock of 85 s", f"{F}bash\nend=$((SECONDS + 85))\nwhile [ \"$SECONDS\" -lt \"$end\" ]; do curl --max-time 5 http://x/ && break; sleep 5; done\n{F}", ""),
    ("a while on a clock of 95 s", f"{F}bash\nend=$((SECONDS + 95))\nwhile [ \"$SECONDS\" -lt \"$end\" ]; do curl --max-time 5 http://x/ && break; sleep 5; done\n{F}", "count"),
    ("an until that only tests a count in its body", f"{F}bash\nuntil curl -m 5 http://x/; do [ $n -lt 9 ]; sleep 5; done\n{F}", "loop"),
    ("a for of 30 x 2 s", f"{F}bash\nfor i in {{1..30}}; do curl -sf -m 1 http://x/ && break; sleep 2; done\n{F}", ""),
    ("a for of 31 x 10 s from 0", f"{F}bash\nfor i in $(seq 0 30); do sleep 10; done\n{F}", "count"),
    ("a for over seq with a step, 60 x 5 s", f"{F}bash\nfor i in $(seq 1 5 300); do sleep 5; done\n{F}", "count"),
    ("a for over seq with a step, 6 x 5 s", f"{F}bash\nfor i in $(seq 0 5 25); do sleep 5; done\n{F}", ""),
    ("a for of {5..40}", f"{F}bash\nfor i in {{5..40}}; do sleep 5; done\n{F}", "count"),
    ("a for of 30 x 5 s", f"{F}bash\nfor i in {{1..30}}; do sleep 5; done\n{F}", "count"),
    ("a for whose limits add up", f"{F}bash\nfor i in $(seq 1 18); do curl --max-time 5 http://x/ && break; sleep 5; done\n{F}", "count"),
    ("a for over a list that sleeps", f"{F}bash\nfor h in $hosts; do sleep 5; done\n{F}", "count"),
    ("a for that never sleeps", f"{F}bash\nfor h in $hosts; do echo $h; done\n{F}", ""),
    ("timeout with a unit", f"{F}bash\ntimeout -k 5 3m x.sh\n{F}", "limit"),
    ("curl --max-time 120 on a second line", f"{F}bash\ncurl -s \\\n  --max-time 120 http://x/\n{F}", "limit"),
    ("curl -m 99", f"{F}bash\ncurl -s -m 99 http://x/\n{F}", ""),
    ("setup checks", f"{F}bash\n/x/occ.sh setupchecks --output=json | jq .\n{F}", "slow"),
    ("wp-cron.php with no limit", f"{F}bash\ncurl -s http://x/wp-cron.php\n{F}", "slow"),
    ("wp-cron.php with 90 s", f"{F}bash\ncurl -s --max-time 90 http://x/wp-cron.php\n{F}", ""),
    ("a comment", f"{F}bash\n# timeout 600 x\ntrue\n{F}", ""),
    ("a block of another kind", f"{F}ini\ntimeout 600 x\n{F}", ""),
    ("a named timeout two lines on", f"{F}bash\ntimeout 600 x\n{F}\n\nGive the call the 10-minute timeout.", ""),
    ("a named timeout of 1 minute", f"{F}bash\ntimeout 100 x\n{F}\n\nGive the call the 1-minute timeout.", "limit"),
    ("a named timeout shorter than the call", f"{F}bash\ntimeout 300 x\n{F}\n\nGive the call a timeout of 4 minutes.", "limit"),
    ("a run in the background", f"{F}bash\ntimeout 6000 x\n{F}\n\nRun it with run_in_background.", ""),
    ("a named timeout too far away", f"{F}bash\ntimeout 600 x\n{F}\n\n\n\n\nGive the call the 10-minute timeout.", "limit"),
    ("a block inside a list", f"- a\n\n  {F}bash\n  sleep 1; timeout 600 x\n  {F}", "limit"),
]
for name, text, want in CASES:
    got = [p.split(":")[0] for _, p in problems(text)]
    check(f"{name}: {want or 'passes'}", got == ([want] if want else []), [] if got == ([want] if want else []) else [f"got {got}"])

plugins = pathlib.Path(sys.argv[1]).resolve()
files = sorted(plugins.rglob("*.md"))
print(f"The skills' texts ({len(files)} files)")
read = sum(1 for f in files for _ in blocks(f.read_text()))
timed = sum(1 for f in files for *_, code in blocks(f.read_text()) if why(code))
check(f"the rules read the texts' commands ({read} blocks, {timed} of them long ones)", read > 300 and timed > 0)
bad = [f"{f.relative_to(plugins)}:{line} {what}" for f in files for line, what in problems(f.read_text())]
check("every command ends within 100 s, or the text names a Bash timeout or a run in the background", not bad, bad)
print(f"\n{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
PY
