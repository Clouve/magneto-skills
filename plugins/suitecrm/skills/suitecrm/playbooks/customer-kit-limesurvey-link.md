# Customer Kit: the LimeSurvey link

Only for the Customer Kit, where LimeSurvey runs next to SuiteCRM and sends survey responses in as leads and cases. Use this when responses have stopped arriving as records. The last section is a rule that every other playbook follows in a Customer Kit.

How the link works: LimeSurvey's SuiteCRM plugin signs in to SuiteCRM's API with the OAuth2 client "LimeSurvey Integration (Clouve)", as SuiteCRM's user `limesurvey-link` ("LimeSurvey link"), and creates each lead or case as that user. That user may create leads and cases and do nothing else. SuiteCRM's start sets up the user, its role, the client and four logic hook entries at every start, and turns the user off when it can't. So the link needs four things on SuiteCRM's side: those pieces as the start left them, the image's hook file, SuiteCRM's key pair for API tokens, and the same secret in both containers ([customer-kit.md](../reference/customer-kit.md)). The main admin's account and password play no part. Script names in the text stand for the scripts in `/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/`.

## Before you start

1. Confirm that LimeSurvey is part of this deployment:

```bash
compgen -e | grep -i limesurvey
```

It prints the names of the assistant's LimeSurvey settings, such as `LIMESURVEY_HOST`. When it prints nothing, this is not a Customer Kit and this playbook does not apply.

2. Ask the user: which survey, when the last response arrived as a record, and when one was sent in that did not. Ask whether anyone lately changed users or roles in SuiteCRM, restored a backup, or changed the plugin's settings in LimeSurvey. Ask the admin to press "Check Status" on the plugin's settings page in LimeSurvey (Configuration, Plugins, SuiteCRM Integration) and to tell you what its row "Sign-in with the link's client" says.

## Steps

Check SuiteCRM's side in this order. Steps 1 to 4 read only.

### 1. SuiteCRM's health

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/verify-health.sh
```

`web` and `database` have to be OK. When SuiteCRM itself is down, LimeSurvey has nowhere to send a response: follow [diagnose-problems](diagnose-problems.md) first.

### 2. The link's user and its role

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table \
  'SELECT id, user_name, last_name, status, is_admin, portal_only FROM users WHERE deleted = 0 AND user_name = "limesurvey-link"'
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table \
  'SELECT r.name FROM acl_roles_users ru JOIN acl_roles r ON r.id = ru.role_id AND r.deleted = 0 WHERE ru.deleted = 0 AND ru.user_id = "b4f0377e-0396-41c7-85ad-83a6a9ce37a8"'
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/users.sh show limesurvey-link
```

The first query has to print one row, with the id `b4f0377e-0396-41c7-85ad-83a6a9ce37a8`, `status` Active, `is_admin` 0 and `portal_only` 1. The second has to print one row, "LimeSurvey link". In what `users.sh show` prints, `groups` has to be empty. Anything else is a fault, and step 5 says which fix it takes:

- `Inactive`: a start couldn't set the link up and turned the user off, or someone switched it off. LimeSurvey's "Check Status" then says "SuiteCRM says the link's user is off (HTTP 500)".
- No row: the user is gone. Someone deleted it, or a restore brought back a database from before the link was set up.
- A row with another id: one of the customer's users has the login `limesurvey-link`, so the start can't make the link's user.
- Another role, or no role: someone changed the user's roles in SuiteCRM.
- A security group: someone put the user in one. Its hooks refuse it everything but a create of a lead or a case, whatever a group gives, and the next start takes it out of every group.

`users.sh list` leaves the link's user out, because it is portal-only.

### 3. The client and the hooks

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table \
  'SELECT c.name, c.allowed_grant_type, u.user_name AS link_user FROM oauth2clients c LEFT JOIN users u ON u.id = c.assigned_user_id AND u.deleted = 0 WHERE c.deleted = 0 AND c.id = "789aa2c1-b3d0-4e01-8c99-ddac7afa01c9"'
SSHPASS="${CLOUVE_OPS_PASSWORD:-$(clv-secret CLOUVE_OPS_PASSWORD)}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 clouve-ops@${SUITECRM_HOST} 'sudo -n -u www-data grep -c -s "Clouve: the Customer Kit link" /var/www/html/public/legacy/custom/modules/logic_hooks.php /var/www/html/public/legacy/custom/modules/Leads/logic_hooks.php /var/www/html/public/legacy/custom/modules/Cases/logic_hooks.php /var/www/html/public/legacy/custom/modules/OAuth2Tokens/logic_hooks.php; sudo -n -u www-data ls -l /clouve/suitecrm/installer/link-hooks/LinkRecordOwner.php'
```

The client: one row, "LimeSurvey Integration (Clouve)", `client_credentials`, and `limesurvey-link` as its user. No row means it is gone: someone deleted it, or a restore brought back a database from before the link was set up. sql-read.sh leaves out the client's secret and refuses the token table, so neither can be read here.

The hooks: four lines, each a file and the count 1, for the hook file for every module (`custom/modules/logic_hooks.php`), Leads, Cases and OAuth2Tokens, and the last line shows the image's hook file. A 0, or one of the four `logic_hooks.php` missing from the list (the file doesn't exist), means an entry is gone. "No such file" for `LinkRecordOwner.php` means that SuiteCRM runs an image from before release 5.0.3, after a way back: [customer-kit.md](../reference/customer-kit.md#an-older-kits-client) says how such a kit links.

A kit that ran an image from before 5.0.3 also has the client "LimeSurvey Integration", with the password grant. Today's plugin doesn't use it. Leave it as it is.

### 4. Recent leads

First the count per day for the last two weeks, which shows when leads stopped:

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table \
  'SELECT DATE(l.date_entered) AS day_utc, COUNT(*) AS leads FROM leads l WHERE l.deleted = 0 AND l.date_entered >= DATE_SUB(UTC_TIMESTAMP(), INTERVAL 14 DAY) GROUP BY DATE(l.date_entered) ORDER BY day_utc DESC'
```

Then, only if you need to match a response the user names, the ten newest leads with who created them:

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table \
  'SELECT l.first_name, l.last_name, l.status, l.lead_source, l.date_entered, u.user_name AS created_by FROM leads l LEFT JOIN users u ON u.id = l.created_by AND u.deleted = 0 WHERE l.deleted = 0 ORDER BY l.date_entered DESC LIMIT 10'
```

The count covers every lead, however it was made. A lead from a survey has `limesurvey-link` as its creator ("Created by: LimeSurvey link" in SuiteCRM's pages) and no assignee. Times are UTC. When leads still arrive, the link works, and the question is about one survey or one response: that is LimeSurvey's side (step 6). A lead that someone deleted shows in `records.sh list Leads --deleted`.

### 5. The fix on SuiteCRM's side

The fix for every fault of steps 2 and 3 is a restart of SuiteCRM's container. Its start makes the user, the role, the client and the hook entries again, takes the user out of every security group, and turns the user on once they are all in place. You can't restart the container: ask Clouve support, and say which check found what. A restart signs everyone out of SuiteCRM.

Never put a piece back by hand. Don't set the user Active in User Management, don't give it a role and don't edit a hook file. The start turns the user on only after it has checked the hooks, and the hooks are what keep the link to creating leads and cases. When the user is `Inactive` and the admin read in "Check Status" that they can set it to Active in SuiteCRM, tell them to ask for the restart instead.

Two faults need a step before the restart:

- One of the customer's users has the login `limesurvey-link` (step 2). An admin gives that user another login on its page in SuiteCRM. No script here renames a user.
- "Check Status" says "SuiteCRM refused the link's client ID or secret (HTTP 401)" while step 3 finds the client. The two containers hold different secrets. Ask Clouve support to restart SuiteCRM and then LimeSurvey: each start writes the deployment's secret.

When a restart doesn't turn the user on, the start failed again. Its line in the container's log, `[suitecrm] WARNING: the Customer Kit's link was not set up: <why>`, says why, and only Clouve support can read it.

After the restart, run steps 2 and 3 again, then ask the user to send in one test response, and run step 4 again a minute later.

### 6. What belongs elsewhere

To the `limesurvey` skill, on LimeSurvey's side:

- the plugin's settings: whether it is on, SuiteCRM's address, the link's client ID and secret stored there, whether the survey is linked and how its questions map to fields;
- the survey's sync log, which has a row for each response the plugin sent, marked `success` or `failed`. A failed row there is the sign of a broken link. Go by that log, never by the status check alone: the status check tries the sign-in and reads the field lists, but it sends no record.

To Clouve support:

- a restart of SuiteCRM's container, or of SuiteCRM and then LimeSurvey, and the warning line in the container's log;
- SuiteCRM's key pair for API tokens, when it is missing or was replaced;
- a new database password. The link doesn't use SuiteCRM's database password. The Rotate database password action restarts both apps, so it also sets the link up again. For a new password: if your organization's admins see Database password on the deployment's Settings tab, one of them can press Rotate database password there (Rotate database passwords, in a kit). Otherwise Clouve support can do it for you.

Go to Clouve support when steps 1 to 4 are fine on this side, the `limesurvey` skill finds its side in order, and a test response still makes no lead. Write up what you ran, what it printed and when ([diagnose-problems](diagnose-problems.md), step 6).

## Check the result

A test response that the user sends in shows up as a lead: the count for today in step 4 goes up by one, and the newest lead is theirs, with `limesurvey-link` as its creator. That lead proves the link, together with a row without an error in the survey's sync log on LimeSurvey's side. The plugin's status check does not prove it: it signs in, and it sends no record.

## Tell the user

- What had stopped the link, and what was done about it.
- That responses sent in while the link was down did not become leads. Whether they can be sent again is a question for LimeSurvey's side.
- The rule below, in their words: leave the user "LimeSurvey link", its role "LimeSurvey link" and the API clients named "LimeSurvey Integration" alone in SuiteCRM. The main admin's password can change without touching the link.
- That a lead from a survey has no assignee, so people who see only their own leads see it once someone assigns it to them.

## The rule for every other playbook

In a Customer Kit, never do any of these, whatever the task:

- change, switch off, rename or delete the user `limesurvey-link`, or give it a password, admin rights, another role or a security group;
- change or delete the role "LimeSurvey link", the client "LimeSurvey Integration (Clouve)", or the older client "LimeSurvey Integration" that an upgraded kit still has;
- change or remove the entries labelled 'Clouve: the Customer Kit link' in `custom/modules/logic_hooks.php`, `custom/modules/Leads/logic_hooks.php`, `custom/modules/Cases/logic_hooks.php` and `custom/modules/OAuth2Tokens/logic_hooks.php`, or SuiteCRM's key pair.

`users.sh` and `temp-password.sh` refuse every change to the link's user, found by its login or its id, and `users.sh` won't change its role or who has it. For the clients, the hook entries and the key pair, this rule is the only guard. When a user asks for one of these changes, say that it stops the link or lets LimeSurvey reach more of SuiteCRM, and that the next start of SuiteCRM puts it back anyway. After a restore from a backup, run steps 2 and 3 here, because a restore brings back the backup's state of the user, the client and the hooks.

## If it goes wrong

| What you see | What it means | What to do |
|---|---|---|
| `compgen` prints nothing | LimeSurvey is not in this deployment | This playbook does not apply |
| sql-read.sh exits 64 on step 2 or 3 | The query was changed: it names the secret, uses `*` or reads the token table | Run it as written |
| Leads still don't arrive after the restart, and steps 2 and 3 are right | The cause is not on SuiteCRM's side of the link | Step 6: the `limesurvey` skill first, then Clouve support |
| The plugin's status check in LimeSurvey reads "ready", and leads still don't arrive | The status check signs in as a sync does and reads the field lists of Leads and Cases. "Ready" means that the client, its secret and the link's user are in order. It sends no record, so a fault that only a record meets doesn't show in it | The survey's sync log on LimeSurvey's side (step 6): its error message says what SuiteCRM answered. Then step 1 here |
| The plugin's status check says "SuiteCRM says the link's user is off (HTTP 500)" | The link's user is off: a start couldn't set the link up, or someone switched it off | Steps 2 and 5 here |
| The plugin's status check says "SuiteCRM refused the link's client ID or secret (HTTP 401)" | The two containers hold different secrets | Steps 3 and 5 here |
| The plugin's status check says "SuiteCRM doesn't have the link's client (HTTP 500)" | SuiteCRM has no client with that ID | Steps 3 and 5 here |
| Exit 75 | The image is installing or upgrading SuiteCRM, a restore was cut off, or the container waits | `upgrade-state.sh` says which. Wait ([failed-upgrade](failed-upgrade.md)), or finish the restore ([restore-from-backup](restore-from-backup.md)) |
