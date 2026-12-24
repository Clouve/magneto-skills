# The Customer Kit's link to SuiteCRM

In the Customer Kit, LimeSurvey and SuiteCRM run in one pod, and LimeSurvey has Clouve's SuiteCRM plugin switched on. When someone completes a survey whose link is on, the plugin makes a lead or a case in SuiteCRM from the questions that are mapped to CRM fields. This playbook checks LimeSurvey's side of that link, maps questions, and says what breaks it. SuiteCRM's side belongs to the `suitecrm` skill. [reference/customer-kit.md](../reference/customer-kit.md) has the background.

Script names in the text stand for the scripts in `/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/`. The commands to run are written out in full. A step that starts with "Gate:" waits for the admin's yes before its command runs. In a LimeSurvey on its own, crm-link.sh says that the plugin is not there.

## When to use

- "Survey answers stopped showing up in the CRM." "Make this form create leads." "Which question fills which CRM field?"

## Steps

### 1. Read the state

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh status
```

It shows whether the plugin is on, SuiteCRM's address, the link's client ID and whether its secret is stored, the rows of the plugin's own "Check Status", which surveys have the link on, and how many answer sets were sent and how many failed. It shows no secret, no token and no answer. The check signs in to SuiteCRM as a sync does, and signs out when it ends.

| What you see | What it means | What to do |
|---|---|---|
| `SuiteCRM plugin: OFF` | An admin switched it off, or an upgrade did. The image switches it back on after an upgrade when it was on before. | Step 2 switches it on, after the admin's yes. |
| `load error: ...` | LimeSurvey marked the plugin as broken, because it threw an error while it loaded, and has stopped loading it. The image clears that mark at every start, so it normally never shows. | Tell the user the error's text. The mark goes at the next start of the app: ask Clouve support to restart it. If it comes back, the plugin itself is broken, and that is Clouve's to fix. |
| `Link switched on for the whole site: no` | The plugin's own "Enable" setting is off. | The admin switches it on in the plugin's settings (Configuration, Plugins, SuiteCRM Integration). |
| `secret NOT stored`, `(not set)`, or an empty address | The connection settings are missing. The image writes them at every start from the deployment's settings. | You can't restart the app. Ask the user to have Clouve support restart it. |
| `Check Status: the link to SuiteCRM works.` | The plugin signed in with the link's client and read the field lists of Leads and Cases. | Nothing. It sends no record, so a test response is still the proof (step 5). |
| `Sign-in with the link's client (error): SuiteCRM says the link's user is off (HTTP 500)...` | SuiteCRM's start couldn't set the link up and turned the link's user off, or someone switched it off in SuiteCRM. | Ask the user to have Clouve support restart SuiteCRM, then run the status again. The start turns the user on once the link is set up. If the row stays, SuiteCRM's log names the reason in a line that starts with `[suitecrm] WARNING: the Customer Kit's link was not set up:`, which only Clouve support can read. Never switch the user on by hand in SuiteCRM, and never tell the admin to: the start does it once the hooks that hold the link to creating records are in place. |
| `Sign-in with the link's client (error): SuiteCRM refused the link's client ID or secret (HTTP 401)...` | The two apps hold different secrets, the client was changed in SuiteCRM, or someone changed the secret on the plugin's settings page. | Ask the user to have Clouve support restart SuiteCRM, then LimeSurvey. Each start writes the deployment's client and secret. |
| `Sign-in with the link's client (error): SuiteCRM doesn't have the link's client (HTTP 500)...` | The client was deleted in SuiteCRM, or someone changed the ID on the plugin's settings page. | The same: ask the user to have Clouve support restart SuiteCRM, then LimeSurvey. |
| `SuiteCRM's address (error)` or `(warning)` | SuiteCRM doesn't answer at its address inside the pod, or is still installing or upgrading. | Check SuiteCRM with the `suitecrm` skill. |
| `Leads' and Cases' fields (error)` | SuiteCRM took the sign-in but gave no field list. | Check SuiteCRM with the `suitecrm` skill. |
| `Encrypted questions (warning)` | A mapped question is set to encrypted: its answers are not sent, and the rest of the record still goes. The row names it. | Step 4: unmap it after a yes, or the admin turns encryption off for that question. |
| `This plugin is from before release 5.0.3` | The kit still runs LimeSurvey's older image, which signs in as SuiteCRM's admin. | [reference/customer-kit.md](../reference/customer-kit.md), "A kit on images from before 5.0.3". |
| A survey with `link off` | Answers to that survey are not sent. | Step 3. |
| `DUPLICATE setting rows` | A known fault: the plugin reads the first row, which can say off. | Step 3 repairs it. |
| Answer sets that failed | The CRM refused them or was not reachable. | Step 5. |

### 2. Switch the plugin on

Only when the status says `SuiteCRM plugin: OFF`.

Gate: say that the plugin is Clouve's own, that it sends completed answers of the surveys whose link is on to SuiteCRM, and that it was off. Wait for a yes.

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/extensions.sh plugin-activate SuiteCRMIntegration
```

### 3. Switch the link on for a survey

Gate: say that every completed answer set of that survey is sent to SuiteCRM from then on. Wait for a yes.

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh enable-survey --survey <survey id>
```

Gate: switching it off again stops that. Say so, and wait for a yes.

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh disable-survey --survey <survey id>
```

### 4. Map questions to CRM fields

A question is mapped to one or more CRM fields. Read what is mapped:

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh mappings --survey <survey id>
```

The admin can do the mapping themselves in LimeSurvey's classic question editor: edit a question and open its "SuiteCRM Integration" section. LimeSurvey 7 opens its new editor by default, and that one does not show the section. The menu under their name at the top right has the entry "Editor version", which switches to the classic editor.

Or you do it for them. A field is the module and the field's name as SuiteCRM's API has them. The plugin writes to two modules, Leads and Cases, and to no other. For a lead, the usual fields are `Leads:first_name`, `Leads:last_name`, `Leads:email1`, `Leads:phone_work`, `Leads:account_name` and `Leads:description`.

Gate: ask the admin which answer goes where, show them the list, and wait for a yes.

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh map --question <question id> --field Leads:first_name
```

Repeat `--field` for a question that fills more than one field. `map` replaces the question's mapping, and a field the question already filled keeps the transform rule set in the question editor (such as split_first, which takes a name's first word); `map` names each rule it kept. Before it stores anything, the script checks the module against the plugin's own list and the field against the field list SuiteCRM gives for that module. A module or a field that is not there is refused, with the names that are, and nothing is stored. When SuiteCRM does not answer and the plugin has no list of its fields yet, the script can't check and stores nothing.

The field lists come through the plugin's sign-in with the link's client, and `map` signs out when it ends. An encrypted question is refused, and nothing is stored: a sync never sends its answers, so they stay in LimeSurvey.

What arrives in SuiteCRM depends on the field. Tell the admin before the gate, so you don't promise more than this:

- A text field (a name, a title, a phone number, a description) gets the answer as the person saw it: a list's option, "Yes" or "No", a rating's number, the ticked options of a multiple choice and what was typed for "Other", "row: answer" for each row of an array, and "Rank 1: item" for each place of a ranking. An option that is only a picture arrives as the picture's alt text, or as its code when it has none.
- Any other field (a list in SuiteCRM, such as a lead's status or a case's priority, a yes/no, a number, a date, an email address) gets the code LimeSurvey stores, when the field's type takes it. A list question's answer codes must then be the codes SuiteCRM's list has. A number field takes only a number, a date field only what reads as a date, and an email field only an address. A multiple choice reaches only a multienum field or a text field, and a question that keeps an answer per row (an array, a multiple short text) only a text field.
- Several questions can fill one text field. Each answered question arrives as "question: answer", in the survey's order: one per line in a long text field such as a description, and separated by "; " in a one-line field. `map` says so when you add a second question.
- Any other field takes one question: the first in the survey's order whose answer its type takes. `map` refuses a second question on it and names the question that has it. Map the second question to another field, or take the first one off.
- A field with an auto-generate rule (set in the question editor, such as auto_survey_ref) gets that rule's value alone, when the field's type takes it, and no other question's answer arrives there.
- `map` refuses a mapping none of whose answers can arrive, and says why: the field's type takes none of them (a multiple choice on a list field), the rule leaves nothing, the question is a text display, or another question's auto rule fills the field. It also refuses an auto rule whose value the field's type doesn't always take, such as a UUID on a date field. `mappings` marks such a field under the question: "Its answers never arrive in ...". The question editor doesn't check any of this, so read `mappings` after the admin has used it.
- Some answers may not arrive although the question was answered: a rule can leave nothing (split_middle of one or two words, for example), or the field's type takes only some answers (a list question's codes on a number field). `map` says so, and `mappings` marks the field: "Some of its answers may not arrive in ...". These checks try the survey's own options, in every language it has: a rule can keep part of an option's text in one language and nothing in another.
- A lead or a case is made when one of its mapped questions was answered and at least one of its fields has a value, an auto-generated one included. When no field has a value, no record is made, and the sync log gets a row with the status `partial` that names each question and field, and the rule or the field's type that kept the answer out.

The mapping that counts is the one stored on the question: the plugin reads it when an answer set is completed. The script also writes a copy to the plugin's own table, `lime_survey_crm_mappings`. No sync reads that copy, and no page shows it: only the plugin's `actionGetMappings` address returns it. The plugin updates the copy too when someone saves a question in LimeSurvey's question editor. The script's line about the question ends with `The plugin's own table: updated`. If it says `not updated`, the mapping on the question is stored all the same and answers still reach the CRM. Tell the user what the line says, as information: nothing needs fixing.

Read the result back with `mappings`, and test it with one answer set before the admin relies on it.

Gate: `unmap` clears a question's mapping, and its answers no longer reach the CRM. Say so, and wait for a yes.

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh unmap --question <question id>
```

A survey needs at least what SuiteCRM needs to make the record: for a lead, a last name.

### 5. When answers don't arrive

1. `crm-link.sh status`: is the plugin on, is the link on for that survey, did sends fail?
2. Is the survey active? Only a completed answer set of an active survey is sent.
3. Are the questions mapped (`crm-link.sh mappings`)?
4. Does SuiteCRM answer? Use the `suitecrm` skill's health check.

The plugin keeps a log of its sends in the table `lime_survey_crm_sync_log`, and removes rows that are older than 90 days. A row of a send that worked holds the answer set's id and the id of the record SuiteCRM made, and none of the answers. Only a row of a failed send also holds what was sent, which is personal data: read counts and error messages, and a failed row's content only when the admin asks about that answer set. Start with the counts:

```bash
MYSQL_PWD="${LIMESURVEY_DB_PASSWORD:-$(clv-secret LIMESURVEY_DB_PASSWORD)}" mysql --no-defaults -h ${LIMESURVEY_DB_HOST} -P ${LIMESURVEY_DB_PORT:-3306} -u ${LIMESURVEY_DB_USER} ${LIMESURVEY_DB_NAME} -e 'SELECT survey_id, sync_status, COUNT(*) AS n, MAX(synced_at) AS last FROM lime_survey_crm_sync_log GROUP BY survey_id, sync_status'
```

To see what became of one answer set, look it up by its id (the Responses page shows it), not by what the person answered. The row names the record in SuiteCRM, which the `suitecrm` skill can open:

```bash
MYSQL_PWD="${LIMESURVEY_DB_PASSWORD:-$(clv-secret LIMESURVEY_DB_PASSWORD)}" mysql --no-defaults -h ${LIMESURVEY_DB_HOST} -P ${LIMESURVEY_DB_PORT:-3306} -u ${LIMESURVEY_DB_USER} ${LIMESURVEY_DB_NAME} -e 'SELECT response_id, crm_module, crm_record_id, sync_status, error_message, synced_at FROM lime_survey_crm_sync_log WHERE survey_id = <survey id> AND response_id = <response id> ORDER BY id'
```

A failed row with the module `Refused` means that the plugin left one mapping out, because its module or field is not on the plugin's list. The rest of that answer set still went to SuiteCRM. Map the question again (step 4).

A `partial` row means that no lead or case was made for that answer set, because none of its answers arrived in a field: a rule left nothing, or a field's type didn't take the answer. Its message names each question and field, and the rule or the field's SuiteCRM type, and it holds no answer. `crm-link.sh status` counts these rows as "not made". Tell the admin what the message says, then map one more field of that module, map the question to a field of a type that takes its answers (a text field takes them all), or ask the admin to change the rule in the question editor (step 4).

## What breaks the link

[reference/customer-kit.md](../reference/customer-kit.md), "What breaks the link", has the table. In short:

- The link's user, its role, its client "LimeSurvey Integration (Clouve)" and its hooks in SuiteCRM are SuiteCRM's start's to make, at every start. When one of them is off, changed or gone, Check Status's sign-in row says HTTP 500 (the user is off, or the client is gone) or HTTP 401 (the client's secret). The fix is a restart of SuiteCRM, then of LimeSurvey unless only the user was off, by Clouve support. Never change any of them in SuiteCRM, and never tell the admin to.
- The SuiteCRM admin's password plays no part: the link doesn't use the main admin's account.
- Switching the plugin off in LimeSurvey, or its "Enable" setting, or the link of one survey.
- A LimeSurvey upgrade, for added plugins in general. The image switches this one back on.
- Deleting a mapped question, setting it to encrypted, or changing its type so that it no longer gives the value the CRM field wants.

## Tell the user

Say whether new answers reach the CRM now and what was wrong. Ask them to leave the user "LimeSurvey link", its role and the API clients named "LimeSurvey Integration" alone in SuiteCRM: a restart of SuiteCRM puts them back anyway. The main admin's password can change without touching the link.
