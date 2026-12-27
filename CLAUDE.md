# CLAUDE.md

Guidance for AI agents working in this repository. Run every command from the repo root.

## What this repo is

Clouve's [Claude Code plugin marketplace](https://code.claude.com/docs/en/plugin-marketplaces): the skills that the AI Assistant loads. Each plugin is one self-contained `SKILL.md` bundle. There is no build and no lint; the tests are the bash scripts in `tests/` and gibbon's `plugins/gibbon/skills/gibbon/scripts/tests/mysql-tls.test.sh`. `README.md` says how each consumer loads the skills and has the Plugins table.

What lives in other repos:

- [Clouve/magneto-agent](https://github.com/Clouve/magneto-agent): the Magneto Agent, the container that runs Claude Code and loads these skills, and any change to it that isn't tied to one skill.
- [Clouve/magneto](https://github.com/Clouve/magneto): each app's image, manifest and persona (`apps/<app>/image/context/<app>/CONTEXT.md.tpl`, which the agent fetches from the app's sidecar at its start). Don't put personas back in this tree. `apps/ai-studio/` there is a workspace app that the agent operates, not the agent, which was once called "AI Studio".

## Layout

```
.claude-plugin/marketplace.json       # the catalog of every plugin, sorted by name
plugins/<name>/
├── .claude-plugin/plugin.json        # name, version, description, author
├── install.sh                        # optional runtime install hook (below)
└── skills/<name>/
    ├── SKILL.md                      # the entry point; YAML frontmatter required
    ├── learnings.md
    └── playbooks/*.md  reference/*.md  scripts/*.sh
```

Plugin names are lowercase kebab-case (`[a-z0-9-]+`). The plugin's directory, `name` in `plugin.json`, `name` in the `SKILL.md` frontmatter and `name` in the `marketplace.json` entry are all the same.

## SKILL.md frontmatter

Required: `name`, `description`. DevOps skills also carry `type`, `version` and `authoredAgainst` (the pinned upstream version).

`description` is what triggers the skill. Write it as a precise "use when … do not use for …", so it doesn't fire on unrelated PHP or MySQL questions. The same description belongs in `marketplace.json` and `plugin.json`: change them together.

## Changing a plugin

The version sits in four places: `plugin.json`, the `version:` line of the plugin's `SKILL.md`, its `marketplace.json` entry and its row in `README.md`'s Plugins table. Bump all four together, update the row's category or description when the change touches them, and add a `CHANGELOG.md` entry under "Unreleased". `bash tests/plugin-versions.test.sh` checks it.

## Adding a new plugin

1. Create `plugins/<name>/.claude-plugin/plugin.json` with `name`, `version`, `description` and `author`. Add `commands`, `hooks` or `mcpServers` only if the plugin ships them.
2. Create `plugins/<name>/skills/<name>/SKILL.md` with its frontmatter, and `playbooks/`, `reference/`, `scripts/` as needed.
3. Add its entry to `.claude-plugin/marketplace.json` and its row to the Plugins table in `README.md`, both sorted by name.
4. Validate (below) before opening a PR.

## A learning pasted from a tenant session

A running agent rebuilds `/clouve/skills/` from git at every start, so what a tenant's Claude adds to a skill is gone at the next restart and never reaches this repo by itself. Every DevOps skill therefore prints one line when it captures a learning:

> _Captured to skill learnings: `<file>` — `<one-line summary>`_

**When a user pastes one of those lines into a session in this repo, the task is: find the right file under `plugins/<name>/skills/<name>/` and apply the learning by that skill's own dedup and edit rules** (its `SKILL.md`, "Maintaining this skill", and `learnings.md`).

## Authoring conventions

- **The right file first.** `learnings.md` is for facts that are cross-cutting, too small or not yet certain. Reference facts go in `reference/`, verified procedures in `playbooks/`, audited automation in `scripts/`.
- **Grep before you append.** Look for the topic in the target file and in `learnings.md`, and extend the entry that is there.
- **Terse and dated entries** (`YYYY-MM-DD`). Anything past about 10 lines gets a file of its own, with a one-line pointer left behind.
- **No secrets, no tenant-identifying data, nothing about `/_clv/`** in any skill. That namespace is the platform's.
- **Links to other repos are URLs**, never relative paths.
- **A link into magneto names the part of the file, never its lines**, and goes to the `develop` branch. Its text is the file and the part: a step with its title, ``[entrypoint.sh, step 9 (cron)](…/entrypoint.sh)``; text that the file has, ``[lib.sh, `nc_first_install_steps`](…/lib.sh)``; a heading, ``[README.md, § Uploads](…/README.md#uploads)``, with an anchor in a markdown file only; or the file alone. A volume size in a skill is the one the app's `clv-docker-compose.yml` has on the smallest plan; for a deployment's real size the skill says to run `df`. `tests/magneto-links.test.sh` checks both.
- **A script reads its arguments before it does anything.** `-h` or `--help` alone prints the usage and exits 0. An argument it doesn't take is refused with exit 64, or the code its header gives, before it reads a password, makes a folder or calls anything. Add a new script's cases to `tests/script-arguments.test.sh`.
- **Under pipefail, never pipe into a grep that stops early** (`-q`, `-m`, `-l`, `-L`): it fails at random on a busy machine. Use `< <(cmd)` or `<<< "$out"`. A line that only a shell without pipefail runs can end with `# no pipefail` and the reason. Each script test calls `early_grep_check` (`tests/lib/early-grep.sh`) on itself and the scripts it covers. magneto, strato and tunnel have the same `tests/lib/early-grep.sh` and `tests/early-grep.test.sh`: change all four repos together.

## Secrets contract

A deployment's secrets are not environment variables on a current Magneto Agent. It keeps them in `/run/clouve/secrets.env` (root, mode 0600), and `/usr/local/bin/clv-secret` reads that file for the assistant:

```sh
clv-secret NAME         # prints the value, with no newline
clv-secret --list       # prints the names, one per line, never a value
clv-secret --has NAME   # prints nothing; exits 0 if NAME is there, 1 if not
```

While the agent is still fetching its apps' settings, `--list` and a lookup of a missing name wait, and say so on stderr. A name still missing after that exits 2 with "clv-secret: NAME is not set on this server". Skills never run `clv-secret NAME` on its own, never print a value, and never open the file.

An older agent has the secrets in its environment and no `clv-secret`. Skills reach every agent from git at its start, so each use of a secret has to work on both kinds.

**In markdown**, write an agent-side secret in a command as `${NAME:-$(clv-secret NAME)}`. Both halves are needed: an older agent has `NAME`, a current one doesn't.

```sh
SSHPASS="${CLOUVE_OPS_PASSWORD:-$(clv-secret CLOUVE_OPS_PASSWORD)}" sshpass -e ssh clouve-ops@${MOODLE_HOST}
```

Where the text only names a variable, write the bare name in backticks: `CLOUVE_OPS_PASSWORD`.

**In a script**, load it once, on a line of its own above its first other use:

```sh
: "${NAME:=$(clv-secret NAME)}"
```

This form is safe under `set -e`; a plain `NAME=$(clv-secret NAME)` ends the script when `clv-secret` fails. Leave out `2>/dev/null`, because `clv-secret`'s own messages have to reach whoever ran the script. A script that runs on the sibling, piped over SSH, reads the sibling's own variables and gets no such line.

The `SKILL.md` of a plugin that uses secrets says in its environment section that passwords aren't in the environment, shows the markdown form, and names `clv-secret --list`. A step that lists names with `compgen -e | grep` gets a `clv-secret --list | grep` line for the passwords. No text says that an agent-side secret is "already in your" environment or shell. The app plugins' `learnings.md` files keep their "Secrets. Ever." line, which names `CLOUVE_OPS_PASSWORD`.

### Which names

A name is a secret when one of its `_`-separated words is PASSWORD, PASSWORDS, PASSWD, PASS, PWD, SECRET, SECRETS, KEY, KEYS, TOKEN, TOKENS, CREDENTIAL, CREDENTIALS, PRIVATE or AUTH. `MAGNETO_AGENT_LLM_KEY`, `ANTHROPIC_API_KEY` and `ANTHROPIC_AUTH_TOKEN` are the exceptions. The agent-side ones start with `CLOUVE_OPS_`, `GIBBON_`, `LIMESURVEY_`, `MOODLE_`, `NEXTCLOUD_`, `ODOO_`, `SUITECRM_`, `WORDPRESS_` or `AI_STUDIO_`. A name without one of those prefixes (`DB_PASSWORD`, `MYSQL_ROOT_PASSWORD`, `MYSQL_PWD`) is a sibling's own, or a script's local copy, and stays as written.

`bash tests/skills-env-values.test.sh` enforces all of this. Keep its name rule in step with `_clv_is_secret_name` in magneto-agent's [secrets-lib.sh](https://github.com/Clouve/magneto-agent/blob/main/image/installer/secrets/secrets-lib.sh).

## The install hook (`install.sh`)

A plugin whose scripts and playbooks need apt packages or binaries on the agent may ship `plugins/<name>/install.sh`. The agent's [plugin-stager.sh](https://github.com/Clouve/magneto-agent/blob/main/image/installer/chat/marketplace/plugin-stager.sh), which has the full contract, runs it after staging the payload, on every container start.

- It runs as **root** with no arguments, in the staged payload directory (`/clouve/skills/<name>/plugin/`).
- It **must be idempotent**: gate each step on `dpkg-query`, `command -v`, or a sentinel file in `/var/lib/clouve/`.
- A non-zero exit is logged and stops nothing else.
- `/usr` and `/var` survive a restart. `/etc` edits survive only a graceful shutdown.
- It is no place for edits to the skill, image rebuild logic, or anything every agent needs (that belongs in the agent's image).

Every DevOps plugin's hook but `mern`'s, which has none, lists the packages its scripts shell out to: `gibbon` and `moodle` `default-mysql-client`, `openssh-client` and `sshpass`; `ai-studio` only `openssh-client` and `sshpass`; the others add `postgresql-client`, `openssl`, `jq`, `curl` or `unzip`.

Since release 5.0.0 the agent's image carries all of them, so on a deployment that image seeded the hooks find everything there. dpkg's records are on the `/var` volume, which only a deployment's first image seeds, so on an older deployment a hook may still ask apt, and the agent's start bounds that wait (magneto-agent's `chat/apt-start.conf`). The hooks stay as each skill's own list for an image that lacks one.

## Apps with an install gate

From 5.0.3 an app's start can stop for Clouve support, or run a first install, behind a stand-in that answers the health check with 200 and the header `X-Clouve-Standin: <app>`. Each such app needs three things in its skill: a section that says what a stopped site is (the note, whose step the repair is), a script that tells the stand-in from the app, and that check at every restart, reload and wait. `tests/standin-table.test.sh` has a row for each app and fails when magneto has an `install-gate.sh` with no row. Its persona has the same kind of table in magneto's `tests/persona-stop-note.test.sh`.

## Validating

```sh
claude plugin validate .
bash tests/plugin-versions.test.sh       # one version in four places, and the README row
bash tests/skills-env-values.test.sh     # the secrets contract
bash tests/script-arguments.test.sh      # every script's arguments, with stand-ins; no Docker
bash tests/magneto-links.test.sh         # links and volume sizes, against ../magneto or MAGNETO_DIR; python3
bash tests/lib-early-grep.test.sh        # early-grep on the files under tests/lib/; tests/early-grep.test.sh tests the check itself
bash tests/suitecrm-kit-link-text.test.sh     # no suitecrm text describes the Customer Kit's link as it was before 5.0.3
bash tests/suitecrm-kit-link-guard.test.sh    # the suitecrm scripts refuse every change to the link's user and role
```

Then run the changed skill's own tests (`ls tests/<name>-*`). Each test's header says what it covers and whether it needs Docker. Without `claude plugin validate`, check by hand that every `source` path resolves, every `plugin.json` parses, every plugin has a `SKILL.md`, and the names match.
