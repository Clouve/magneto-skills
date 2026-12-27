#!/usr/bin/env bash
# The limesurvey skill names the columns of the SuiteCRM link's log as the plugin's table has them (D505-13).
#
# reference/customer-kit.md described the table lime_survey_crm_sync_log but gave no name for its status column, so the
# assistant guessed one and its lookup failed. The names now come from one place, the plugin's CREATE TABLE
# (apps/limesurvey/image/installer/SuiteCRMIntegration/classes/DatabaseSchema.php in Clouve's magneto repo).
#
# Fails when:
#   - the reference's section "The log" doesn't name a column of the table (all but its row id, `id`), or names one the
#     table doesn't have;
#   - it doesn't name each status that sync_status can hold;
#   - a query in the playbook customer-kit-suitecrm-link.md reads a column of the log that the table doesn't have;
#   - the tests' stand-in for the plugin has other columns or statuses than the plugin;
#   - a file it reads is missing, or it finds no column in one: it never passes on nothing;
#   - a line of this test pipes into a grep that can stop early (tests/lib/early-grep.sh says why).
#
# It needs a magneto checkout beside this one (../magneto), or MAGNETO_DIR set to one, as magneto-links.test.sh does.
# Needs python3, no Docker.
#
# Run: bash tests/limesurvey-crm-log-columns.test.sh

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
MAGNETO="${MAGNETO_DIR:-$ROOT/../magneto}"

FAILED=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=1; }

results="$(python3 -I - "$ROOT" "$MAGNETO" <<'PY'
import re, sys
root, magneto = sys.argv[1], sys.argv[2]
SKILL = root + "/plugins/limesurvey/skills/limesurvey/"
SCHEMA = "SuiteCRMIntegration/classes/DatabaseSchema.php"
# Backticked words of the section that aren't columns.
NOT_COLUMNS = {"lime_survey_crm_sync_log", "Refused"}

def res(name, problems):
    print("bad" if problems else "ok", name, "; ".join(problems), sep="\t")

def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError as e:
        res("reads " + path, [e.strerror])
        return ""

def table(path):
    """The log's columns and its statuses, from the CREATE TABLE in the PHP file."""
    text = read(path)
    # The plugin names the table in a variable, set just above its CREATE TABLE; the stand-in in the statement itself.
    at = re.search(r"CREATE TABLE IF NOT EXISTS \{\{survey_crm_sync_log\}\} \(|"
                   r"getTableName\('survey_crm_sync_log'\);\s*\$sql = \"CREATE TABLE IF NOT EXISTS \{\$tableName\} \(", text)
    body = text[at.end():].split("ENGINE=", 1)[0] if at else ""
    columns = re.findall(r"^\s*([a-z_]+) (?:INT|VARCHAR|ENUM|LONGTEXT|TEXT|TIMESTAMP)\b", body, re.M)
    enum = re.search(r"sync_status ENUM\(([^)]*)\)", body)
    return columns, re.findall(r"'([a-z]+)'", enum.group(1)) if enum else []

columns, statuses = table(magneto + "/apps/limesurvey/image/installer/" + SCHEMA)
res(f"the plugin's table is found ({len(columns)} columns, {len(statuses)} statuses)",
    [] if len(columns) > 5 and "sync_status" in columns and statuses else ["no table read from the magneto checkout at " + magneto])

mine = table(root + "/tests/lib/limesurvey-standin/fixtures/" + SCHEMA)
res("the tests' stand-in has the plugin's columns and statuses",
    [] if mine == (columns, statuses) else [f"stand-in {mine}, plugin {(columns, statuses)}"])

section = re.search(r"^## The log\n(.*?)(?=^## |\Z)", read(SKILL + "reference/customer-kit.md"), re.M | re.S)
named = set(re.findall(r"`([^`\s]+)`", section.group(1))) if section else set()
res("the reference names every column of the log", [f"not named: {c}" for c in columns if c != "id" and c not in named])
res("the reference names every status", [f"not named: {s}" for s in statuses if s not in named])
res("the reference names no column that the table doesn't have",
    [f"not in the table: {n}" for n in sorted(named - NOT_COLUMNS - set(columns) - set(statuses))])

SQL = {"select", "as", "count", "max", "from", "where", "and", "group", "order", "by", "n", "last", "lime_survey_crm_sync_log"}
queries = re.findall(r"-e '(SELECT [^']*FROM lime_survey_crm_sync_log[^']*)'", read(SKILL + "playbooks/customer-kit-suitecrm-link.md"))
problems = [] if queries else ["no query on the log found"]
for q in queries:
    words = re.findall(r"[a-z_]+", re.sub(r"<[^>]*>", "", q).lower())
    problems += [f"not in the table: {w}" for w in words if w not in SQL and w not in columns]
res(f"the playbook's queries read only the table's columns ({len(queries)} queries)", problems)
PY
)"
count=0
while IFS=$'\t' read -r how name why; do
  [ -n "$how" ] || continue
  count=$((count + 1))
  if [ "$how" = ok ]; then pass "$name"; else fail "$name: $why"; fi
done <<< "$results"
if [ "$count" -lt 6 ]; then fail "all the checks ran ($count of at least 6)"; fi

# shellcheck source=tests/lib/early-grep.sh
source "$ROOT/tests/lib/early-grep.sh"
early_grep_check pass fail "$ROOT/tests/limesurvey-crm-log-columns.test.sh" || fail "tests/lib/early-grep.sh is there and runs"

echo
if [ "$FAILED" -eq 0 ]; then echo "All SuiteCRM link log checks passed."; else exit 1; fi
