# The Customer Kit: LimeSurvey and SuiteCRM

The Customer Kit runs LimeSurvey and SuiteCRM in one pod. LimeSurvey has Clouve's plugin `SuiteCRMIntegration` switched on, and a completed survey can become a lead or a case in the CRM. This file is LimeSurvey's side. SuiteCRM's side is in the `suitecrm` skill. A LimeSurvey deployed on its own has the plugin's folder and no link: the plugin is not registered there.

## How the link works

1. The admin switches the link on for a survey (the plugin's tab in the survey's settings, or `crm-link.sh enable-survey`).
2. Questions are mapped to CRM fields: this question fills `Leads: first_name`, that one `Leads: email1`. The plugin writes to two SuiteCRM modules, Leads and Cases, and to no other: the list is in its code, and no setting or mapping adds to it.
3. When someone completes the survey, the plugin reads the answers, builds a record for each CRM module that has mapped fields, signs in to SuiteCRM's API with the link's own OAuth2 client and creates the record. It signs out when the request ends, so SuiteCRM keeps no token of it. In SuiteCRM the record shows "Created by: LimeSurvey link", the user the link's client belongs to, which may create leads and cases and nothing else. A text field gets the answer as the person saw it (a list's option, "Yes", a rating's number), and every answered question mapped to it, as "question: answer" lines when there are several. Any other field gets LimeSurvey's stored code from one question. [playbooks/customer-kit-suitecrm-link.md](../playbooks/customer-kit-suitecrm-link.md), step 4, has the detail.
4. It writes what it sent, and whether it worked, to its own log table.

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh status
```

## The plugin's settings

The image writes the connection settings from the deployment at every start. They are in LimeSurvey under Configuration, Plugins, SuiteCRM Integration.

| Setting | Meaning |
|---|---|
| Enable SuiteCRM Integration | The switch for the whole site |
| SuiteCRM URL | SuiteCRM's address inside the pod |
| Link client ID | The OAuth2 client SuiteCRM keeps for the link, "LimeSurvey Integration (Clouve)". In the Customer Kit its ID is always `789aa2c1-b3d0-4e01-8c99-ddac7afa01c9` |
| Link client secret | That client's secret, from the deployment. It is stored encrypted, and the settings page never shows it |
| Debug mode | Extra logging. Leave it off. |
| Field cache TTL | How long the list of CRM fields is kept |

LimeSurvey holds no SuiteCRM admin name or password and none of SuiteCRM's database settings: the first start of a 5.0.3 image removes the ones an older image stored. SuiteCRM's start makes the link's user, its role, its client with the same secret and the hooks that hold it to creating records, at every start. That is the `suitecrm` skill's side.

`crm-link.sh status` shows SuiteCRM's address, the client ID and whether a secret is stored, never the secret. It also shows the rows of the plugin's own "Check Status": the plugin, SuiteCRM's address, the sign-in with the link's client, the field lists of Leads and Cases, and the encrypted questions. The check signs in to SuiteCRM as a sync does and signs out when it ends. The secret is stored encrypted with the site's keys, so verify-health.sh's keys line also tests the keys against it.

The list of CRM fields comes from SuiteCRM's API: the plugin asks SuiteCRM for the fields of a module, and keeps the answer for as long as the cache setting says.

### A kit on images from before 5.0.3

A Customer Kit that still runs LimeSurvey's image from before release 5.0.3 links the old way: its plugin signs in as SuiteCRM's main admin, through the client "LimeSurvey Integration", and reads SuiteCRM's database to make that client. `crm-link.sh status` says that the plugin is from before 5.0.3 and shows no Check Status rows. The plugin's own settings page has its "Check Status" and "Initialize OAuth2". Map and switch surveys as below. When `map` says that SuiteCRM's fields could not be read, the plugin has no client yet: the admin presses "Initialize OAuth2" on that page first. For anything else about the link, ask Clouve support, since the kit is due for the new images.

## The field mapping

Each question can fill one or more CRM fields. A field is a module and a field name as SuiteCRM's API has them:

| Usual lead fields | |
|---|---|
| `Leads:first_name`, `Leads:last_name` | A lead needs a last name. |
| `Leads:email1` | Email |
| `Leads:phone_work`, `Leads:phone_mobile` | Phone |
| `Leads:account_name` | Company |
| `Leads:description` | A longer text |

For a case: `Cases:name` (the subject) and `Cases:description`.

Two ways to map:

- The admin does it in LimeSurvey's classic question editor: edit the question and open "SuiteCRM Integration". LimeSurvey 7 opens its new editor by default, which does not show that section. The menu under the admin's name at the top right has the entry "Editor version", which switches to the classic editor.
- You do it with `crm-link.sh map`, after the admin told you which answer goes where. The script checks the module against the plugin's list and the field against the fields SuiteCRM names for that module, and stores nothing when either is not there. Its refusal lists the names that are. An encrypted question (its "Encrypted" setting in the question editor) is refused too: a sync never sends its answers, so they stay in LimeSurvey.

```bash
/clouve/skills/limesurvey/plugin/skills/limesurvey/scripts/crm-link.sh mappings --survey <survey id>
```

The mapping that counts is the one on the question (its attribute `suitecrm_mappings_json`): the plugin reads it when an answer set is completed. The script also writes a copy to the plugin's own table `lime_survey_crm_mappings`, and says `The plugin's own table: updated`. No sync reads that copy, and no page shows it: only the plugin's `actionGetMappings` address returns it. A new Customer Kit's install fills it with the demo survey's mappings, and the plugin updates it when someone saves a question in LimeSurvey's question editor. If the script's line reads `not updated`, the mapping on the question is stored and answers still reach the CRM: tell the user, as information.

## The log

The table `lime_survey_crm_sync_log` has one row per attempt: the answer set (`response_id`), the survey (`survey_id`), the CRM module (`crm_module`), the id of the record that SuiteCRM made (`crm_record_id`), the status (`sync_status`: `success`, `failed` or `partial`), an error message (`error_message`) and the time (`synced_at`). A `partial` row is a lead or a case that was not made, because none of its answers arrived in a field (a rule left nothing, or a field's type didn't take the answer): its message names each question and field, and the rule or the field's SuiteCRM type, and it holds no answer. A row of a send that worked holds none of the answers, so find it by the answer set's id or by the SuiteCRM record's id, never by what someone answered. Only a row of a failed send also holds what was sent (`request_payload`), what SuiteCRM answered (`response_data`) and the mappings used (`field_mappings_used`). That is people's answers, so it is personal data: read counts and error messages, and a failed row's content only when the admin asks about that answer set. A mapping the plugin refuses (a module or a field that is not on its list) is left out and logged as a failed row with the module `Refused`, and the rest of the answer set still goes to SuiteCRM. The plugin removes rows that are older than 90 days.

## What breaks the link

You can't restart an app. Where a fix below is a restart, ask the user to have Clouve support do it. Never change the link's user, its role, its client or its hooks in SuiteCRM, and never tell the admin to: SuiteCRM's start puts them right, and the hooks are what keep the link to creating leads and cases.

| Change | What you see | Way back |
|---|---|---|
| SuiteCRM's start couldn't set the link up, or someone switched the user "LimeSurvey link" off in SuiteCRM | Sends fail. Check Status's sign-in row: "SuiteCRM says the link's user is off (HTTP 500)" | A restart of SuiteCRM, then run `crm-link.sh status` again. SuiteCRM's start turns the user on once it has set the link up. If the row stays the same, SuiteCRM's log has a line that starts with `[suitecrm] WARNING: the Customer Kit's link was not set up:` with the reason, which only Clouve support can read |
| The client "LimeSurvey Integration (Clouve)" was deleted in SuiteCRM, or someone changed the client ID on the plugin's settings page | Sends fail. Check Status's sign-in row: "SuiteCRM doesn't have the link's client (HTTP 500)" | A restart of SuiteCRM, then of LimeSurvey: each start writes the deployment's client and secret again |
| The two apps hold different secrets, that client was changed in SuiteCRM, or someone changed the client's secret on the plugin's settings page | Sends fail. Check Status's sign-in row: "SuiteCRM refused the link's client ID or secret (HTTP 401)" | A restart of SuiteCRM, then of LimeSurvey: each start writes the deployment's client and secret again |
| A SuiteCRM restore brought back a database from before 5.0.3 | The same as the two rows above, until SuiteCRM's next start | A restart of SuiteCRM |
| SuiteCRM's key pair for API tokens is missing or replaced | Sends fail, and Check Status may still read ready | The `suitecrm` skill, then Clouve support. A restart doesn't repair it |
| The SuiteCRM admin's password changes, or the main admin is switched off | Nothing for the link: it doesn't use the main admin's account | |
| The plugin is switched off in LimeSurvey | Nothing is sent | `extensions.sh plugin-activate SuiteCRMIntegration`, after a yes |
| LimeSurvey marked the plugin as broken (`load error` in `crm-link.sh status`) | The plugin is not loaded, and nothing is sent | The image clears the mark at every start. Ask Clouve support to restart the app; if the mark comes back, the plugin is broken |
| The link is off for the survey, or its setting has duplicate rows | That survey sends nothing | `crm-link.sh enable-survey --survey <id>` |
| A mapped question is set to encrypted | Its answers are not sent; the rest of the record still goes. Check Status's row "Encrypted questions" names it | `crm-link.sh unmap --question <id>`, after a yes, or the admin turns encryption off for that question |
| A LimeSurvey upgrade | Added plugins are switched off. The image switches this one back on when it was on. | Check with `crm-link.sh status` |
| A mapped question is deleted, or the survey is not active | The record is incomplete, or nothing is sent | Map again; activate |
| SuiteCRM is down | Sends fail and are logged as failed. They are not sent again later. | Fix SuiteCRM. The answers stay in LimeSurvey. |

Check Status signs in and reads the field lists, but it sends no record. A response that becomes a lead, with a row without an error in the sync log, is the test of the whole link.

## What the plugin does not do

- It does not send answers that were given while the link was off or SuiteCRM was down.
- It does not update a CRM record when an answer is edited.
- It does not copy anything from SuiteCRM into LimeSurvey.
