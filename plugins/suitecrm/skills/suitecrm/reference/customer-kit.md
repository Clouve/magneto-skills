# The Customer Kit

In the Customer Kit, LimeSurvey sits next to SuiteCRM and sends survey responses in as leads and cases. This file says what that link does on SuiteCRM's side, what it needs, what breaks it, and which fix belongs to whom. It applies only when a LimeSurvey container is in the same deployment. This prints variable names when it is, and nothing when it is not:

```bash
compgen -e | grep -i limesurvey
```

The survey side (the surveys, the field mapping, the plugin's settings and its log) belongs to the `limesurvey` skill. This skill looks after SuiteCRM's half and the records once they are in.

## What LimeSurvey does on SuiteCRM's side

- Clouve's SuiteCRM plugin in LimeSurvey calls SuiteCRM inside the deployment, at `http://suitecrm/...`, over plain HTTP.
- It signs in with the OAuth2 client "LimeSurvey Integration (Clouve)" and the client credentials grant. The client's id is `789aa2c1-b3d0-4e01-8c99-ddac7afa01c9` in every kit. Its secret is a setting of the deployment, and both containers get it at their start. LimeSurvey holds no SuiteCRM password: neither the main admin's nor the database's.
- SuiteCRM gives the client's tokens to the user `limesurvey-link` ("LimeSurvey link"), whose id is `b4f0377e-0396-41c7-85ad-83a6a9ce37a8` in every kit. A token lasts an hour, and the plugin signs it out when the request that got it ends.
- With a token the plugin reads SuiteCRM's module list and the field lists of Leads and Cases, for its connection test, its mapping screen and its status check. Each survey response is one more call, which creates the record.
- That user may create leads and cases, and nothing else. It can't read, list, change, delete or export a record, its own included, and it can't read other modules or SuiteCRM's users. It isn't an admin. It is portal-only, so it is in no Assigned to list and nobody can sign in to SuiteCRM's pages as it. No password signs it in.
- A record the link makes shows "Created by: LimeSurvey link". A lead has no assignee. A case goes where AOP's case distribution sends any new case. A user whose role shows them only their own leads sees a survey's lead once someone assigns it to them. SuiteCRM's own code saves the records, so module logic and workflows apply to them.

The link doesn't use the main admin's account or its password. A changed admin password, or an admin account that was switched off, leaves the link working.

## What SuiteCRM's start sets up

At every start of a kit's SuiteCRM, before Apache, the image makes these or puts them right:

| What | As the start leaves it |
|---|---|
| The user `limesurvey-link`, "LimeSurvey link" | Active, not an admin, portal-only, no password that signs in, in no security group |
| The role "LimeSurvey link" | The user's only role. Leads and Cases enabled with edit at Owner, every other right None, every other module disabled |
| The OAuth2 client "LimeSurvey Integration (Clouve)" | The fixed id, the grant type `client_credentials`, the user `limesurvey-link`, the deployment's secret |
| Four logic hook entries labelled 'Clouve: the Customer Kit link', one in each of four files | `before_acl_check` in `custom/modules/logic_hooks.php`, the hook file SuiteCRM runs for every module; `before_save` in `custom/modules/Leads/logic_hooks.php` and in `custom/modules/Cases/logic_hooks.php`; `after_delete` in `custom/modules/OAuth2Tokens/logic_hooks.php`. Each points at the image's file `/clouve/suitecrm/installer/link-hooks/LinkRecordOwner.php`. The other hooks in those files stay as they are |

The hooks act for the link only. `before_acl_check` lets the link's user create a lead or a case and refuses it everything else in every module, whoever owns the record and whatever its role or a security group gives. So a module installed after the start is closed to the link too. `before_save` writes that user as the creator of what it creates. `after_delete` removes the row of a link token that signed out. The start also removes the link's tokens that signed out or ran out.

The start turns the user on last, once the role, the client and the hooks are checked. When a step fails, it turns the user off, ends every token of the link's client, writes `[suitecrm] WARNING: the Customer Kit's link was not set up: <why>` to the container's log, and goes on. SuiteCRM serves as usual, and no survey response reaches it until a start sets the link up. Only Clouve support can read that line. What you can see is the user's `status`, `Inactive`, in the first check below, and LimeSurvey's "Check Status" says "SuiteCRM says the link's user is off (HTTP 500)".

A restart of SuiteCRM's container sets up the user, the role, the client and the hooks again. You can't restart it: ask Clouve support. A restart signs everyone out of SuiteCRM.

## What it needs from SuiteCRM

1. The addresses `/Api/access_token` and `/Api/V8/...` at the root of the site.
2. The user, the role, the client and the hook entries as the start left them.
3. The image's hook file, which `www-data` has to be able to read.
4. The key pair `public/legacy/Api/V8/OAuth2/private.key` and `public.key`, readable by `www-data`. SuiteCRM signs every token with it.
5. The same secret in both containers. The deployment gives it to both, and only their starts write it.

## An older kit's client

A kit that ran an image from before release 5.0.3 also has the client "LimeSurvey Integration", which the plugin made then for the password grant. Today's plugin doesn't use it. Leave it as it is: an image from before 5.0.3, after a way back, signs in with it again, as the main admin with the admin's password. Back on an image from before 5.0.3, a changed admin password stops the link again, and `restore-admin-password.sh` puts the dashboard's password back. The sign of such a SuiteCRM is that the hook file check below finds no file.

## What breaks it, and the fix

When the link breaks, SuiteCRM shows nothing. The only sign on this side is that no new leads or cases arrive. On LimeSurvey's side the sign is a failed row in the survey's sync log. Don't judge the link by the plugin's own status check alone. "Check Status" tries the sign-in that a sync makes and reads the field lists, but it sends no record, so it can read "ready" while records still fail.

| What happened | What shows | Fix | Whose |
|---|---|---|---|
| The start couldn't set up the link | The user is `Inactive`, and Check Status says the link's user is off (HTTP 500) | A restart of SuiteCRM. When the next start fails too, the warning line in the log says why | Clouve support |
| Someone switched the link's user off, made it an admin, gave it another role, put it in a security group, or changed its role, the client or a hook entry | The checks below | A restart of SuiteCRM puts each piece back, and takes the user out of every security group. Never put one back by hand, and never set the user Active in User Management: the start turns it on only once its hooks are in place | Clouve support |
| Another SuiteCRM user has the login `limesurvey-link` | The first check shows that user, with another id. The start can't make the link's user | An admin gives that user another login in SuiteCRM (the skill has no command that renames a user). Then a restart of SuiteCRM | The admin, then Clouve support |
| The two containers hold different secrets | Check Status says "SuiteCRM refused the link's client ID or secret (HTTP 401)" | A restart of SuiteCRM, then of LimeSurvey: each start writes the deployment's secret | Clouve support |
| A restore brought back a database or `custom/` from before the link was set up | The checks below find no user, client or hook entries | A restart of SuiteCRM | Clouve support |
| The key pair is missing, or its two halves no longer match | Token requests then fail for every API client (reasoned from how tokens are signed, not tested) | This goes to Clouve support. A full restore of a backup that holds the pair also brings it back, together with everything else in that backup | Clouve support |
| The database password was rotated | Nothing: the link doesn't use it. The Rotate database password action restarts both apps, and SuiteCRM's start sets the link up again | Nothing to fix. For a new password: if your organization's admins see Database password on the deployment's Settings tab, one of them can press Rotate database password there (Rotate database passwords, in a kit). Otherwise Clouve support can do it for you | Nobody |

Two rules follow for this skill in a Customer Kit:

- Never change, switch off, rename or delete the link's user, its role, either client or the hook entries. Never give the link's user a password, admin rights, another role or a security group. `users.sh` and `temp-password.sh` refuse every change to that user, found by its login or its id, and `users.sh` won't change its role or who has it. For the clients, the hook entries and the key pair, this rule is the only guard.
- After any restore, run the checks below. When one of them is off, tell the user that a restart of SuiteCRM puts the link right.

## Read-only checks

The link's user. One row is right, with the id `b4f0377e-0396-41c7-85ad-83a6a9ce37a8`, `status` Active, `is_admin` 0 and `portal_only` 1. `Inactive` means that a start couldn't set the link up or that someone switched the user off. No row means the user is gone: someone deleted it, or a restore brought back a database from before the link was set up. A row with another id is a user of the customer's own.

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table 'SELECT id, user_name, last_name, status, is_admin, portal_only FROM users WHERE deleted = 0 AND user_name = "limesurvey-link"'
```

Its roles and groups. The first query has to print one row, "LimeSurvey link". The second counts the rights that role gives beyond creating leads and cases, and `0` is right. The last command shows the user with its roles and security groups, and `groups` has to be empty. A group there goes at the next start by itself.

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table 'SELECT r.name FROM acl_roles_users ru JOIN acl_roles r ON r.id = ru.role_id AND r.deleted = 0 WHERE ru.deleted = 0 AND ru.user_id = "b4f0377e-0396-41c7-85ad-83a6a9ce37a8"'
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table 'SELECT COUNT(*) AS more_rights FROM acl_roles_actions ra JOIN acl_roles r ON r.id = ra.role_id AND r.deleted = 0 JOIN acl_actions a ON a.id = ra.action_id AND a.deleted = 0 WHERE ra.deleted = 0 AND r.name = "LimeSurvey link" AND ra.access_override > 0 AND NOT (a.category IN ("Leads", "Cases") AND a.name IN ("access", "edit"))'
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/users.sh show limesurvey-link
```

The client. One row is right: "LimeSurvey Integration (Clouve)", `client_credentials`, and `limesurvey-link` as its user. No row means it is gone. `sql-read.sh` refuses the client's `secret` column and the token table, so the secret and the tokens can't be read from here.

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table 'SELECT c.name, c.allowed_grant_type, u.user_name AS link_user FROM oauth2clients c LEFT JOIN users u ON u.id = c.assigned_user_id AND u.deleted = 0 WHERE c.deleted = 0 AND c.id = "789aa2c1-b3d0-4e01-8c99-ddac7afa01c9"'
```

The hooks. Each of the four files is listed with the count 1: the hook file for every module, Leads, Cases and OAuth2Tokens. A file missing from the list doesn't exist. The last line shows the image's hook file. This only reads.

```bash
SSHPASS="${CLOUVE_OPS_PASSWORD:-$(clv-secret CLOUVE_OPS_PASSWORD)}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 clouve-ops@${SUITECRM_HOST} 'sudo -n -u www-data grep -c -s "Clouve: the Customer Kit link" /var/www/html/public/legacy/custom/modules/logic_hooks.php /var/www/html/public/legacy/custom/modules/Leads/logic_hooks.php /var/www/html/public/legacy/custom/modules/Cases/logic_hooks.php /var/www/html/public/legacy/custom/modules/OAuth2Tokens/logic_hooks.php; sudo -n -u www-data ls -l /clouve/suitecrm/installer/link-hooks/LinkRecordOwner.php'
```

Are the keys there? This lists the two files with their owner and mode, and reads nothing from them. Never print a key.

```bash
SSHPASS="${CLOUVE_OPS_PASSWORD:-$(clv-secret CLOUVE_OPS_PASSWORD)}" sshpass -e ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 clouve-ops@${SUITECRM_HOST} 'sudo -n -u www-data ls -l /var/www/html/public/legacy/Api/V8/OAuth2/private.key /var/www/html/public/legacy/Api/V8/OAuth2/public.key'
```

Are leads still arriving? The first query counts leads by source with the newest arrival of each, the second counts new leads per day for two weeks, and the third shows the newest ten with who created them. Leads from surveys have `limesurvey-link` as their creator. Those from before release 5.0.3 have the main admin.

```bash
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table 'SELECT lead_source, COUNT(*) AS leads, MAX(date_entered) AS newest FROM leads WHERE deleted = 0 GROUP BY lead_source ORDER BY newest DESC'
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table 'SELECT DATE(date_entered) AS created_on, COUNT(*) AS leads FROM leads WHERE deleted = 0 AND date_entered >= DATE_SUB(UTC_TIMESTAMP(), INTERVAL 14 DAY) GROUP BY DATE(date_entered) ORDER BY created_on DESC'
/clouve/skills/suitecrm/plugin/skills/suitecrm/scripts/sql-read.sh --table 'SELECT l.first_name, l.last_name, l.lead_source, l.date_entered, u.user_name AS created_by FROM leads l LEFT JOIN users u ON u.id = l.created_by AND u.deleted = 0 WHERE l.deleted = 0 ORDER BY l.date_entered DESC LIMIT 10'
```

The times are in UTC. The lead source of a survey's leads is whatever that survey's mapping sets, so ask the user what to look for.

## What this skill can't check

The assistant can't try the sign-in itself: the client's secret is a setting of the deployment, and it never travels in a command. The test of the whole path, a survey response that becomes a lead, belongs to the `limesurvey` skill. The plugin's status check is not that test: it tries the sign-in, but it sends no record. A failed row in the survey's sync log is the sign that the link is broken. When the checks above are all good and leads still don't arrive, hand over to that skill, and say which checks passed.
