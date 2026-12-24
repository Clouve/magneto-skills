<?php
/**
 * LimeSurvey skill: remote/ls-crm.php
 *
 * Runs INSIDE the LimeSurvey container, as www-data, sent by run-in-limesurvey.sh. crm-link.sh is its front end on
 * the agent. It is for the Customer Kit only, where LimeSurvey has Clouve's SuiteCRM plugin (SuiteCRMIntegration):
 * a completed answer set becomes a lead or a case in SuiteCRM, built from the questions that are mapped to CRM
 * fields. Everywhere else it says that the plugin is not there.
 *
 * Request (stdin): one JSON object with "action" and what the action needs.
 *   status           whether the plugin is registered and on, SuiteCRM's address, the link's client ID and whether
 *                    a secret is stored for it (never the secret), the plugin's own Check Status rows (linkStatus(),
 *                    5.0.3 on: the plugin, SuiteCRM's address, the sign-in with the link's client, Leads' and Cases'
 *                    field lists, the encrypted questions, and the overall answer), which surveys have the link
 *                    switched on, and how many answer sets were sent to SuiteCRM and how many failed. No answer, no
 *                    SuiteCRM admin or database setting and no token is returned.
 *   mappings         sid. Each question of the survey with the CRM fields it fills, and for each field whether its
 *                    answers arrive there ("fields": "arrives" is true, false when none can, "some" when some don't,
 *                    or null when SuiteCRM's field list can't be read, with "why"), for each of the question's
 *                    rows in its stored order. With a plugin that has surveyPlan() (5.0.3 on), that comes from the
 *                    plugin's own dry run of the sync on the survey: the sync's own loaders and steps, on answers made
 *                    from the survey's own questions, at fixed instants (D503-934).
 *   set-mapping      qid and mappings: a list of {"module": "Leads", "field": "first_name"} (label, type and
 *                    transformRule are optional). It replaces the question's mappings; an empty list clears them.
 *                    A field the question already filled keeps its transformRule when the request gives none, so a
 *                    rule set in the question editor survives a map (the reply's "kept" says which).
 *                    Before anything is stored, each module is checked against the plugin's own list of modules
 *                    (SuiteCRMApiClient::ALLOWED_MODULES), and each field against the field list SuiteCRM gives
 *                    for that module, through the plugin's own call. A module or a field that is not there is
 *                    refused with the names that are, and so is every mapping when the field list cannot be had
 *                    (SuiteCRM does not answer and the plugin's cache is empty). Then the mapping is stored where
 *                    the plugin reads it when an answer set is completed (the question attribute
 *                    suitecrm_mappings_json), and a copy in the plugin's own table through the plugin's own class.
 *                    No sync reads that copy (the plugin keeps it in step with the editor's saves too).
 *                    A question that is encrypted is refused first, with the plugin's own words
 *                    (SuiteCRMIntegration::ENCRYPTED_QUESTION_REFUSAL): a sync never sends its answers.
 *                    When another question of the survey already fills one of the fields: a text field gets every answered question, which the reply
 *                    says ("shared"); any other field takes one answer, so that mapping is refused, naming the
 *                    question that has it. With a plugin that has surveyPlan() (5.0.3 on), these words come from
 *                    the plugin's own dry run of the sync on the survey with the new rows in place of the question's
 *                    stored ones (D503-934): a mapping none of whose answers can arrive is refused (the field's
 *                    type takes none of them, the rule leaves nothing, the question is a text display, or another
 *                    question's auto rule fills the field alone), and so is an auto rule whose value the field's
 *                    type doesn't always take. When some answers may not arrive (a rule such as split_middle, or a
 *                    type that takes only some of them), a line says when that means no record.
 *   set-survey-link  sid, enabled (true or false). Switches the link on or off for one survey. Duplicate rows of
 *                    that setting, which make the plugin read the wrong one, are removed.
 * Every action that builds the plugin's API client (status, mappings, and set-mapping with a mapping) ends with the
 * plugin's SuiteCRMIntegration::signOutOfSuiteCRM(), once, so SuiteCRM keeps no token of it (design-kit section 4).
 * Reply (stdout): one line, {"result": ..., "error": null} or {"result": null, "error": "..."}; exit 0 or 1.
 */

require __DIR__ . '/lib/boot.php';
require __DIR__ . '/lib/actions.php';

$request = ls_rc_request();
$action = isset($request['action']) ? $request['action'] : '';

/** The plugin's row, or a JSON error that says this is not a Customer Kit. */
function ls_crm_plugin()
{
    $plugin = Plugin::model()->findByAttributes(array('name' => 'SuiteCRMIntegration'));
    if (!$plugin) {
        ls_rc_fail('the SuiteCRM plugin is not registered in this LimeSurvey. It comes with the Customer Kit, where LimeSurvey and SuiteCRM run together; a LimeSurvey on its own has no link to a CRM');
    }
    return $plugin;
}

/** The modules the plugin writes to, from the plugin's own code. A JSON error when the plugin has no such list. */
function ls_crm_modules($root)
{
    $class = "$root/plugins/SuiteCRMIntegration/classes/SuiteCRMApiClient.php";
    if (is_file($class)) {
        require_once $class;
    }
    if (!class_exists('SuiteCRMApiClient', false) || !defined('SuiteCRMApiClient::ALLOWED_MODULES') || !is_array(SuiteCRMApiClient::ALLOWED_MODULES)) {
        ls_rc_fail('this version of the SuiteCRM plugin has no list of the modules it writes to (SuiteCRMApiClient::ALLOWED_MODULES), so a mapping cannot be checked, and nothing was stored. Tell the user: the skill and the plugin are out of step');
    }
    return array_values(SuiteCRMApiClient::ALLOWED_MODULES);
}

/**
 * The plugin's own object, loaded once for this run, or null when it can't be loaded. Every call below goes through
 * this one object, so that its sign-out ends every token its API client got.
 */
function ls_crm_object($pluginId)
{
    static $loaded = array();
    if (!array_key_exists((int) $pluginId, $loaded)) {
        try {
            $object = Yii::app()->getPluginManager()->loadPlugin('SuiteCRMIntegration', (int) $pluginId);
        } catch (Throwable $e) {
            $object = null;
        }
        $loaded[(int) $pluginId] = is_object($object) ? $object : null;
    }
    return $loaded[(int) $pluginId];
}

/**
 * Makes the run end with the plugin's signOutOfSuiteCRM(), once, however it ends (a reply and a refusal both exit):
 * the call signs out every token the plugin's API client got here, so SuiteCRM keeps none (design-kit section 4). A
 * plugin from before 5.0.3 has no such call and signs in as SuiteCRM's admin; its tokens stay as they always did.
 */
function ls_crm_sign_out_at_end($pluginId)
{
    static $registered = false;
    if ($registered) {
        return;
    }
    $registered = true;
    register_shutdown_function(function () use ($pluginId) {
        $object = ls_crm_object($pluginId);
        if ($object !== null && method_exists($object, 'signOutOfSuiteCRM')) {
            try {
                $object->signOutOfSuiteCRM();
            } catch (Throwable $e) {
                // The plugin's sign-out never throws; nothing here may change the reply either way.
            }
        }
    });
}

/**
 * The fields SuiteCRM has for a module, keyed by name, through the plugin's own field-list call. When SuiteCRM does
 * not answer, what the plugin's cache holds. Returns array(fields, note): no fields and a reason when there is no
 * list to be had.
 */
function ls_crm_fields($pluginId, $module)
{
    $plugin = ls_crm_object($pluginId);
    if ($plugin === null) {
        return array(array(), 'the plugin could not be loaded');
    }
    $why = '';
    if (method_exists($plugin, 'getCacheManager')) {
        // The field-list call signs in to SuiteCRM with the link's client.
        ls_crm_sign_out_at_end($pluginId);
        try {
            // The call is the plugin's own, and protected: it runs here as the plugin itself.
            $ask = Closure::bind(function ($module) {
                return $this->getCacheManager()->getFields($module, false);
            }, $plugin, get_class($plugin));
            $fields = $ask($module);
            if (is_array($fields) && $fields) {
                return array($fields, '');
            }
            $why = 'SuiteCRM named no fields for it';
        } catch (Throwable $e) {
            $why = 'SuiteCRM did not answer (' . get_class($e) . ')';
        }
    } else {
        $why = 'this version of the plugin has no field-list call';
    }
    if (class_exists('FieldCacheManager', false) && method_exists('FieldCacheManager', 'getCachedFields')) {
        try {
            $cached = FieldCacheManager::getCachedFields($plugin, $module);
            if (is_array($cached) && $cached) {
                return array($cached, '');
            }
        } catch (Throwable $e) {
            // no cache to fall back on
        }
    }
    return array(array(), $why);
}

/**
 * Whether a question is encrypted, so that a sync never sends its answers (D503-151): the plugin's own rule
 * (SuiteCRMIntegration::isQuestionEncrypted, 5.0.3 on), else the question's own setting.
 */
function ls_crm_question_encrypted($pluginId, $question)
{
    ls_crm_object($pluginId);
    if (class_exists('SuiteCRMIntegration', false) && method_exists('SuiteCRMIntegration', 'isQuestionEncrypted')) {
        return (bool) SuiteCRMIntegration::isQuestionEncrypted((int) $question->qid);
    }
    return (string) $question->encrypted === 'Y';
}

/** The refusal for an encrypted question, in the plugin's own words (the same words when its constant is missing). */
function ls_crm_encrypted_refusal($code)
{
    $words = class_exists('SuiteCRMIntegration', false) && defined('SuiteCRMIntegration::ENCRYPTED_QUESTION_REFUSAL') ? SuiteCRMIntegration::ENCRYPTED_QUESTION_REFUSAL
        : "%s is an encrypted question, so its answers stay in LimeSurvey and can't be sent to SuiteCRM. Nothing was stored.";
    return sprintf($words, $code);
}

/**
 * The plugin's own Check Status (linkStatus(), 5.0.3 on): its rows and its overall answer, each row only its status,
 * its message and, for the encrypted questions, their ids. Returns array(status or null, note): the note says why
 * there are no rows (a plugin from before 5.0.3, or one that can't be loaded).
 */
function ls_crm_check_status($pluginId)
{
    $plugin = ls_crm_object($pluginId);
    if ($plugin === null) {
        return array(null, 'the plugin could not be loaded');
    }
    if (!method_exists($plugin, 'linkStatus')) {
        return array(null, 'before-5.0.3');
    }
    // The checks sign in to SuiteCRM with the link's client.
    ls_crm_sign_out_at_end($pluginId);
    try {
        $status = $plugin->linkStatus();
    } catch (Throwable $e) {
        return array(null, 'the check failed (' . get_class($e) . ')');
    }
    $rows = array();
    foreach (array('plugin_on', 'suitecrm_http', 'suitecrm_signin', 'field_lists', 'encrypted_questions') as $key) {
        $row = isset($status[$key]) && is_array($status[$key]) ? $status[$key] : array();
        $rows[$key] = array(
            'status' => isset($row['status']) && is_string($row['status']) ? $row['status'] : 'unknown',
            'message' => isset($row['message']) && is_string($row['message']) ? $row['message'] : '',
        );
        if ($key === 'encrypted_questions') {
            $rows[$key]['question_ids'] = isset($row['question_ids']) && is_array($row['question_ids']) ? array_map('intval', $row['question_ids']) : array();
        }
    }
    $rows['overall'] = isset($status['overall']) && is_string($status['overall']) ? $status['overall'] : 'unknown';
    return array($rows, '');
}

/**
 * The SuiteCRM field types that get every answered question, from the plugin's own code: array(text types, long text
 * types). Null when this version of the plugin has no such list (it sends one answer per field).
 */
function ls_crm_text_types($root)
{
    $class = "$root/plugins/SuiteCRMIntegration/classes/DataTransformer.php";
    if (is_file($class)) {
        require_once $class;
    }
    if (!class_exists('SuiteCRMDataTransformer', false) || !defined('SuiteCRMDataTransformer::TEXT_FIELD_TYPES')
        || !defined('SuiteCRMDataTransformer::LONG_TEXT_FIELD_TYPES')) {
        return null;
    }
    return array(SuiteCRMDataTransformer::TEXT_FIELD_TYPES, SuiteCRMDataTransformer::LONG_TEXT_FIELD_TYPES);
}

/**
 * The questions of a survey that fill a field, but for $exceptQid: "<module>.<field>" => list of array(qid, code,
 * transformRule, place, question type). Only for a plugin before 5.0.3, which has no surveyPlan(): set-mapping then
 * refuses a second question on a field that isn't text, as it did. $orders is unused there (no places).
 */
function ls_crm_survey_fields($sid, $exceptQid, array $orders = array())
{
    $rows = Yii::app()->db->createCommand(
        "SELECT q.qid, q.title, q.type, qa.value FROM {{questions}} q
         JOIN {{groups}} g ON g.gid = q.gid
         LEFT JOIN {{question_attributes}} qa ON qa.qid = q.qid AND qa.attribute = 'suitecrm_mappings_json'
         WHERE q.sid = :sid AND q.parent_qid = 0
         ORDER BY g.group_order, q.question_order, q.qid"
    )->queryAll(true, array(':sid' => (int) $sid));
    $byField = array();
    foreach ($rows as $row) {
        $place = isset($orders[(int) $row['qid']]) ? $orders[(int) $row['qid']] : null;
        if ((int) $row['qid'] === (int) $exceptQid) {
            continue;
        }
        $maps = json_decode((string) $row['value'], true);
        if (!is_array($maps)) {
            continue;
        }
        foreach ($maps as $map) {
            if (is_array($map) && isset($map['module'], $map['field'])) {
                $key = $map['module'] . '.' . $map['field'];
                $rule = isset($map['transformRule']) && is_string($map['transformRule']) ? $map['transformRule'] : '';
                if (!isset($byField[$key][(int) $row['qid']]) || $byField[$key][(int) $row['qid']][2] === '') {
                    $byField[$key][(int) $row['qid']] = array((int) $row['qid'], (string) $row['title'], $rule, $place, (string) $row['type']);
                }
            }
        }
    }
    return array_map('array_values', $byField);
}

/**
 * The plugin's own dry run of the sync on a survey (SuiteCRMIntegration::surveyPlan(), D503-934): what each of its
 * mappings sends, by module, field and row. $proposed: question id => the rows set-mapping would store, as JSON, in
 * place of that question's stored ones. Returns array(plan, why): no plan and a reason when there is none to be had,
 * and no plan and no reason from a plugin before 5.0.3, which has no surveyPlan().
 */
function ls_crm_survey_plan($pluginId, $sid, array $proposed = array())
{
    $plugin = ls_crm_object($pluginId);
    if ($plugin === null) {
        return array(null, 'the plugin could not be loaded');
    }
    if (!method_exists($plugin, 'surveyPlan')) {
        return array(null, '');
    }
    // The plan reads SuiteCRM's field lists, which signs in with the link's client.
    ls_crm_sign_out_at_end($pluginId);
    try {
        return array($plugin->surveyPlan((int) $sid, $proposed), '');
    } catch (Throwable $e) {
        // SuiteCRM's field list that can't be read has its own words (ls_crm_row_arrival()); this is anything else.
        return array(null, 'the plan stopped with an error (' . get_class($e) . ')');
    }
}

/**
 * What crm-link.sh mappings says of one row, from surveyPlan()'s result: array('arrives' => true, false, 'some' or
 * null (can't tell), 'why' => words). A row the plan has no field for is one the sync leaves out.
 */
function ls_crm_row_arrival($res, $planWhy, $pluginId, array &$fieldLists, array $codes, $qid, $place, $module, $field)
{
    if ($res === null) {
        if ($planWhy === '') {
            return array('arrives' => true);
        }
        // Most often SuiteCRM's field list can't be read, which the words name.
        if (!isset($fieldLists[$module])) {
            $fieldLists[$module] = ls_crm_fields($pluginId, $module);
        }
        list($fields, $why) = $fieldLists[$module];
        return array('arrives' => null, 'why' => !$fields ? "SuiteCRM's fields for $module could not be read: $why"
            : "the plugin's plan for this survey could not be made: $planWhy");
    }
    if (isset($res['encrypted']) && in_array($qid, $res['encrypted'], true)) {
        return array('arrives' => false, 'why' => "it is an encrypted question, so its answers stay in LimeSurvey");
    }
    if (!isset($res['plan'][$module][$field])) {
        if (!isset($fieldLists[$module])) {
            $fieldLists[$module] = ls_crm_fields($pluginId, $module);
        }
        list($fields, $why) = $fieldLists[$module];
        if (!$fields) {
            return array('arrives' => null, 'why' => "SuiteCRM's fields for $module could not be read: $why");
        }
        if (!isset($fields[$field])) {
            return array('arrives' => false, 'why' => "SuiteCRM's $module has no field \"$field\", so the plugin refuses that mapping at every sync");
        }
        return array('arrives' => false, 'why' => 'the plugin leaves this mapping out at every sync');
    }
    $plan = $res['plan'][$module][$field];
    $key = $qid . ':' . $place;
    $rule = '';
    $rules = array();
    foreach ($plan['rows'] as $planRow) {
        $rules[$planRow[0] . ':' . $planRow[1]] = $planRow[2];
    }
    $rule = isset($rules[$key]) ? $rules[$key] : '';
    $why = isset($plan['why'][$key]) ? $plan['why'][$key] : array();
    if (in_array($key, $plan['never'], true)) {
        if ($why === array('auto') && $plan['auto'] !== null) {
            list($autoQid) = explode(':', $plan['auto']);
            $code = isset($codes[(int) $autoQid]) ? $codes[(int) $autoQid] : 'question ' . $autoQid;
            return array('arrives' => false, 'why' => "the rule {$rules[$plan['auto']]} of $code (question $autoQid) fills that field alone");
        }
        return array('arrives' => false, 'why' => ls_crm_why_words($why, true, $rule, $plan['type']));
    }
    if (in_array($key, $plan['can_empty'], true)) {
        return array('arrives' => 'some', 'why' => ls_crm_why_words($why, false, $rule, $plan['type']));
    }
    return array('arrives' => true);
}

/**
 * Why a row's answers don't arrive in a field, from surveyPlan()'s "why" for it ('none', 'capped', 'value', 'rule', 'type'):
 * words for crm-link.sh. $all is true when none arrive (the plan's "never"), false when some don't ("can_empty").
 */
function ls_crm_why_words(array $why, $all, $rule, $type)
{
    $type = "a field of SuiteCRM type $type";
    if (in_array('none', $why, true)) {
        return 'it is a text display, which takes no answers';
    }
    if (in_array('capped', $why, true)) {
        return 'the field has more possible answers than the plugin tries, so it can\'t promise that every one arrives';
    }
    if (in_array('value', $why, true)) {
        return $all ? "its rule $rule makes a value that $type can't take" : "its rule $rule makes a value that $type takes only some of the time";
    }
    $byRule = in_array('rule', $why, true);
    if (in_array('type', $why, true)) {
        if ($byRule) {
            return $all ? "its rule $rule and $type leave nothing of any answer this kind of question gives"
                : "its rule $rule can leave nothing of an answer, and $type doesn't take every answer the rule leaves";
        }
        $after = $rule !== '' ? "after its rule $rule, " : '';
        return $all ? "{$after}$type takes none of the answers this kind of question gives"
            : "{$after}$type takes only some of the answers this kind of question gives";
    }
    if ($byRule) {
        return $all ? "its rule $rule leaves nothing of any answer this kind of question gives" : "its rule $rule can leave nothing of an answer";
    }
    return 'the plugin gave no reason';
}

/** The words for a rule that can leave a field empty although its question was answered. */
function ls_crm_empty_line($rule, $module, $field)
{
    $what = array(
        'split_middle' => 'an answer of one or two words',
        'email_domain' => 'an answer that ends in @',
        'email_local' => 'an answer that starts with @',
        'trim' => 'an answer of spaces only',
    );
    $answer = isset($what[$rule]) ? $what[$rule] : 'some answers';
    return "With $rule, $answer leaves $module: $field empty. When no other field of $module has a value, no record is made, and the sync log says so.";
}

/** A setting of the plugin, decoded from the JSON it is stored as. Null when there is none. */
function ls_crm_setting($pluginId, $key, $model = null, $modelId = null)
{
    $row = PluginSetting::model()->findByAttributes(array('plugin_id' => (int) $pluginId, 'model' => $model, 'model_id' => $modelId, 'key' => $key));
    if (!$row) {
        return null;
    }
    $value = json_decode((string) $row->value, true);
    return $value === null ? $row->value : $value;
}

ls_rc_run(function (array $ctx) use ($request, $action) {
    $db = Yii::app()->db;
    $root = $ctx['root'];
    $plugin = ls_crm_plugin();
    $pid = (int) $plugin->id;

    switch ($action) {
        case 'status':
            // SuiteCRM's address and the link's client: never a secret (only whether one is stored), and none of the
            // settings an image from before 5.0.3 kept (SuiteCRM's admin and database), which this image's start removes.
            $settings = array();
            foreach (array('enabled', 'suitecrm_url', 'oauth_cc_client_id', 'debug_mode') as $key) {
                $value = ls_crm_setting($pid, $key);
                $settings[$key] = is_scalar($value) ? (string) $value : null;
            }
            $secret = ls_crm_setting($pid, 'oauth_cc_client_secret');
            $settings['oauth_cc_client_secret_stored'] = is_scalar($secret) && (string) $secret !== '';
            unset($secret);
            list($check, $checkNote) = ls_crm_check_status($pid);
            $kitClient = class_exists('SuiteCRMApiClient', false) && defined('SuiteCRMApiClient::LINK_CLIENT_ID') ? SuiteCRMApiClient::LINK_CLIENT_ID : null;
            $surveys = array();
            $rows = PluginSetting::model()->findAllByAttributes(array('plugin_id' => $pid, 'model' => 'Survey', 'key' => 'survey_enabled'));
            foreach ($rows as $row) {
                $sid = (int) $row->model_id;
                $value = json_decode((string) $row->value, true);
                $surveys[$sid]['sid'] = $sid;
                $surveys[$sid]['values'][] = is_scalar($value) ? (string) $value : (string) $row->value;
            }
            foreach ($surveys as $sid => $one) {
                // The plugin reads the first row. More than one row is the known fault that switches a survey off.
                $surveys[$sid]['link_on'] = $one['values'][0] === '1';
                $surveys[$sid]['duplicate_rows'] = count($one['values']) > 1;
                $survey = Survey::model()->findByPk($sid);
                $surveys[$sid]['active'] = $survey ? $survey->active : null;
                unset($surveys[$sid]['values']);
            }
            $log = array();
            if (tableExists('{{survey_crm_sync_log}}')) {
                foreach ($db->createCommand('SELECT sync_status, COUNT(*) AS n FROM {{survey_crm_sync_log}} GROUP BY sync_status')->queryAll() as $row) {
                    $log[$row['sync_status']] = (int) $row['n'];
                }
            }
            $config = "$root/plugins/SuiteCRMIntegration/config.xml";
            $compatible = null;
            if (is_file($config) && ($xml = @simplexml_load_file($config))) {
                $extension = new ExtensionConfig($xml);
                $compatible = (bool) $extension->isCompatible();
            }
            ls_rc_reply(array(
                'registered' => true,
                'on' => (int) $plugin->active === 1,
                'version' => $plugin->version,
                'folder_there' => is_dir("$root/plugins/SuiteCRMIntegration"),
                'compatible' => $compatible,
                'load_error' => (int) $plugin->load_error === 1 ? (string) $plugin->load_error_message : null,
                'settings' => $settings,
                'kit_client' => $kitClient !== null && $settings['oauth_cc_client_id'] === $kitClient,
                'check' => $check,
                'check_note' => $checkNote,
                'surveys' => array_values($surveys),
                'sent_to_suitecrm' => (object) $log,
            ));
            break;

        case 'mappings':
            $sid = ls_sid($request);
            $survey = ls_survey($sid);
            $rows = $db->createCommand(
                "SELECT q.qid, q.title, q.type, l.question, a.value FROM {{questions}} q
                 LEFT JOIN {{question_l10ns}} l ON l.qid = q.qid AND l.language = :lang
                 LEFT JOIN {{question_attributes}} a ON a.qid = q.qid AND a.attribute = 'suitecrm_mappings_json'
                 WHERE q.sid = :sid AND q.parent_qid = 0 ORDER BY q.gid, q.question_order"
            )->queryAll(true, array(':sid' => $sid, ':lang' => $survey->language));
            // Which answers arrive where: the plugin's own dry run of the sync on this survey (surveyPlan(), D503-934),
            // which reads the mappings, the questions and SuiteCRM's fields through the sync's own loaders and runs the
            // sync's own steps on answers made from the survey's own questions. A row is named by its place in the
            // question's stored list, since a question can map one field twice.
            list($res, $planWhy) = ls_crm_survey_plan($pid, $sid);
            $codes = array();
            foreach ($rows as $row) {
                $codes[(int) $row['qid']] = (string) $row['title'];
            }
            $fieldLists = array();
            $out = array();
            foreach ($rows as $row) {
                $qid = (int) $row['qid'];
                $maps = json_decode((string) $row['value'], true);
                $fields = array();
                $arrive = array();
                foreach (is_array($maps) ? array_values($maps) : array() as $place => $map) {
                    if (!is_array($map) || !isset($map['module'], $map['field'])) {
                        continue;
                    }
                    $module = (string) $map['module'];
                    $field = (string) $map['field'];
                    $fields[] = $module . ': ' . $field;
                    $arrive[] = array('field' => $module . ': ' . $field)
                        + ls_crm_row_arrival($res, $planWhy, $pid, $fieldLists, $codes, $qid, $place, $module, $field);
                }
                $out[] = array('qid' => $qid, 'code' => $row['title'], 'type' => $row['type'],
                    'question' => mb_substr(trim(strip_tags((string) $row['question'])), 0, 80), 'crm_fields' => $fields, 'fields' => $arrive);
            }
            ls_rc_reply(array('sid' => $sid, 'link_on' => ls_crm_setting($pid, 'survey_enabled', 'Survey', $sid) === '1', 'questions' => $out));
            break;

        case 'set-mapping':
            $qid = isset($request['qid']) ? (int) $request['qid'] : 0;
            $question = Question::model()->findByAttributes(array('qid' => $qid, 'parent_qid' => 0));
            if (!$question) {
                ls_rc_fail("there is no question with the id $qid (crm-link.sh mappings shows the ids)");
            }
            $maps = isset($request['mappings']) && is_array($request['mappings']) ? $request['mappings'] : null;
            if ($maps === null) {
                ls_rc_fail('set-mapping needs "mappings": a list, which may be empty');
            }
            // An encrypted question's answers are never sent (D503-151), so it can't be mapped. Clearing it can.
            if ($maps && ls_crm_question_encrypted($pid, $question)) {
                ls_rc_fail(ls_crm_encrypted_refusal((string) $question->title));
            }
            $clean = array();
            $kept = array();
            $modules = $maps ? ls_crm_modules($root) : array();
            // The rules the question has now, which a mapping that gives none keeps (D503-613): crm-link.sh map can't
            // give one, and the question editor's split_first or auto_uuid would otherwise go at every map.
            $had = array();
            $current = QuestionAttribute::model()->findByAttributes(array('qid' => $qid, 'attribute' => 'suitecrm_mappings_json'));
            $old = $current ? json_decode((string) $current->value, true) : null;
            foreach (is_array($old) ? $old : array() as $was) {
                if (is_array($was) && isset($was['module'], $was['field']) && isset($was['transformRule'])
                    && is_string($was['transformRule']) && $was['transformRule'] !== '') {
                    $had[$was['module'] . '.' . $was['field']] = $was['transformRule'];
                }
            }
            // Each mapping's shape and module first, which need nothing from SuiteCRM.
            foreach ($maps as $map) {
                if (!is_array($map) || empty($map['module']) || empty($map['field'])
                    || !preg_match('/^[A-Za-z][A-Za-z0-9_]*$/', (string) $map['module']) || !preg_match('/^[A-Za-z][A-Za-z0-9_]*$/', (string) $map['field'])) {
                    ls_rc_fail('each mapping needs a module and a field, as SuiteCRM names them, such as Leads and first_name. Nothing was stored');
                }
                // The module, against the plugin's own list. The plugin writes to no other, whatever a mapping says.
                if (!in_array((string) $map['module'], $modules, true)) {
                    ls_rc_fail('"' . $map['module'] . '" is not a SuiteCRM module the plugin writes to. It writes to: ' . implode(', ', $modules) . '. Nothing was stored');
                }
            }
            $fieldLists = array();
            foreach ($maps as $map) {
                $module = (string) $map['module'];
                $field = (string) $map['field'];
                // The field, against the fields SuiteCRM names for that module.
                if (!isset($fieldLists[$module])) {
                    $fieldLists[$module] = ls_crm_fields($pid, $module);
                }
                list($fields, $why) = $fieldLists[$module];
                if (!$fields) {
                    ls_rc_fail("the fields of $module could not be read from SuiteCRM, so \"$field\" could not be checked: $why. Nothing was stored. Check SuiteCRM with the suitecrm skill, then run this again");
                }
                if (!isset($fields[$field])) {
                    $names = array_keys($fields);
                    sort($names);
                    ls_rc_fail("SuiteCRM's $module has no field \"$field\". Nothing was stored. Its fields: " . implode(', ', array_slice($names, 0, 80)) . (count($names) > 80 ? ', and ' . (count($names) - 80) . ' more' : ''));
                }
                $known = is_array($fields[$field]) ? $fields[$field] : array();
                $rule = isset($map['transformRule']) ? (string) $map['transformRule'] : '';
                if (!isset($map['transformRule']) && isset($had["$module.$field"])) {
                    $rule = $had["$module.$field"];
                    $kept[] = "$module: $field keeps its rule $rule.";
                }
                $clean[] = array(
                    'module' => $module,
                    'field' => $field,
                    'label' => isset($map['label']) ? (string) $map['label'] : (isset($known['label']) && is_string($known['label']) && $known['label'] !== '' ? $known['label'] : ucwords(str_replace('_', ' ', $field))),
                    'type' => isset($map['type']) ? (string) $map['type'] : (isset($known['type']) && is_string($known['type']) && $known['type'] !== '' ? $known['type'] : 'varchar'),
                    'transformRule' => $rule,
                );
            }
            // Another question of the survey on the same field: a text field gets every answered question, any other
            // field one answer, so a second question on it is refused. With surveyPlan(), the plugin's own dry run of
            // the sync decides, so what this says is what the plugin will do (D503-601, D503-934).
            $shared = array();
            if ($clean) {
                $textTypes = ls_crm_text_types($root);
                // The plugin's own dry run of the sync on the survey with these rows in place of the question's stored
                // ones (surveyPlan(), D503-934): what this says is what the sync will do. A plugin before 5.0.3 has
                // none; then the other questions' stored rows and the plugin's text types decide, as they did.
                list($res, $planWhy) = ls_crm_survey_plan($pid, (int) $question->sid,
                    array($qid => json_encode($clean, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE)));
                if ($res === null && $planWhy !== '') {
                    ls_rc_fail("the plugin's plan for this survey could not be made ($planWhy), so what this mapping would do could not be checked. Nothing was stored");
                }
                $codesOf = array();
                foreach (Question::model()->findAllByAttributes(array('sid' => (int) $question->sid, 'parent_qid' => 0)) as $one) {
                    $codesOf[(int) $one->qid] = (string) $one->title;
                }
                $taken = $res === null ? ls_crm_survey_fields((int) $question->sid, $qid) : array();
                foreach ($clean as $place => $map) {
                    $key = $map['module'] . '.' . $map['field'];
                    $known = $fieldLists[$map['module']][0][$map['field']];
                    $type = is_array($known) && isset($known['type']) && is_string($known['type']) ? $known['type'] : $map['type'];
                    $name = $map['module'] . ': ' . $map['field'];
                    if ($res !== null) {
                        if (!isset($res['plan'][$map['module']][$map['field']])) {
                            ls_rc_fail("the plugin leaves $name out of every sync, so this mapping would do nothing. Nothing was stored");
                        }
                        $plan = $res['plan'][$map['module']][$map['field']];
                        $type = $plan['type'];
                        $mineKey = $qid . ':' . $place;
                        $mine = isset($plan['why'][$mineKey]) ? $plan['why'][$mineKey] : array();
                        $rules = array();
                        $otherQids = array();
                        foreach ($plan['rows'] as $planRow) {
                            $rules[$planRow[0] . ':' . $planRow[1]] = $planRow[2];
                            if ($planRow[0] !== $qid && !in_array($planRow[0], $otherQids, true)) {
                                $otherQids[] = $planRow[0];
                            }
                        }
                        $codeOf = function ($id) use ($codesOf) {
                            return isset($codesOf[$id]) ? $codesOf[$id] : 'question ' . $id;
                        };
                        if ($plan['auto'] !== null && $plan['auto'] !== $mineKey) {
                            list($autoQid) = explode(':', $plan['auto']);
                            $autoQid = (int) $autoQid;
                            ls_rc_fail("$name gets " . $codeOf($autoQid) . "'s auto-generated value alone (question $autoQid, rule {$rules[$plan['auto']]}), so this "
                                . ($autoQid === $qid ? 'mapping of the question' : "question's answer") . ' would never arrive there. '
                                . "Nothing was stored. Map this question to another field, or take the auto rule off " . $codeOf($autoQid) . ' in the question editor first');
                        }
                        // An auto rule whose value the field's type doesn't always take (a UUID on a date field).
                        if ($plan['auto'] === $mineKey && (in_array($mineKey, $plan['never'], true) || in_array($mineKey, $plan['can_empty'], true))) {
                            ls_rc_fail("The rule {$map['transformRule']} of {$question->title} can't fill $name: " . ls_crm_why_words($mine, in_array($mineKey, $plan['never'], true), $map['transformRule'], $type)
                                . ". Nothing was stored. Map {$question->title} to a text field, where the value arrives as it is made, or take the rule off it in the question editor");
                        }
                        $lostOthers = array_values(array_diff($plan['never'], array($mineKey)));
                        if ($plan['auto'] === $mineKey && $lostOthers) {
                            $lost = array();
                            foreach ($lostOthers as $never) {
                                list($neverQid) = explode(':', $never);
                                $lost[] = $codeOf((int) $neverQid) . ' (question ' . (int) $neverQid . ')';
                            }
                            ls_rc_fail("The rule {$map['transformRule']} would fill $name with its auto-generated value alone, so the answers of " . implode(', ', array_unique($lost))
                                . " would never arrive there. Nothing was stored. Take the other questions off $name first (crm-link.sh unmap), or take the auto rule off {$question->title} in the question editor");
                        }
                        // None of the question's answers can arrive there (D503-868): the field's type takes none of
                        // them (a multiple choice on a list field), the rule leaves nothing, or it is a text display.
                        if (in_array($mineKey, $plan['never'], true)) {
                            $offers = array();
                            if (!in_array('none', $mine, true)) {
                                // A text field takes every answered question's text (D503-600), so only the type
                                // kept it out when the rule didn't.
                                if (in_array('type', $mine, true) && !in_array('rule', $mine, true)) {
                                    $offers[] = 'map it to a text field (SuiteCRM type varchar or text), where its answers arrive as text';
                                }
                                if (in_array('rule', $mine, true)) {
                                    $offers[] = "take the rule {$map['transformRule']} off it in the question editor";
                                }
                            }
                            ls_rc_fail("None of {$question->title}'s answers can arrive in $name: " . ls_crm_why_words($mine, true, $map['transformRule'], $type)
                                . '. Nothing was stored.' . ($offers ? ' ' . ucfirst(implode(', or ', $offers)) . '.' : ''));
                        }
                        if (in_array($mineKey, $plan['can_empty'], true)) {
                            $shared[] = in_array('type', $mine, true)
                                ? "Some of {$question->title}'s answers don't arrive in $name: " . ls_crm_why_words($mine, false, $map['transformRule'], $type)
                                    . ". When no other field of {$map['module']} has a value, no record is made, and the sync log says so."
                                : ls_crm_empty_line($map['transformRule'], $map['module'], $map['field']);
                        }
                        if (!$otherQids || $plan['mode'] === 'auto') {
                            continue;
                        }
                        if ($plan['mode'] === 'one') {
                            $first = $otherQids[0];
                            ls_rc_fail("$name already gets the answer of " . $codeOf($first) . " (question $first). It is not a text field, so it takes one answer"
                                . ': the first in the survey\'s order that its type takes. Nothing was stored. Map this question to another field, or take the other question off this one first (crm-link.sh unmap)');
                        }
                        $codes = array_map($codeOf, $otherQids);
                        $shared[] = "$name also gets the answer" . (count($codes) > 1 ? 's' : '') . ' of ' . implode(', ', $codes) . '. '
                            . ($plan['join'] === "\n"
                                ? 'Each answered question arrives on its own line, as "question: answer".'
                                : 'The answered questions arrive together, as "question: answer", separated by "; ".');
                        continue;
                    }
                    $others = empty($taken[$key]) ? array() : $taken[$key];
                    $codes = array();
                    foreach ($others as $other) {
                        $codes[] = $other[1];
                    }
                    if (!$others) {
                        continue;
                    }
                    if ($textTypes === null || !in_array($type, $textTypes[0], true)) {
                        $first = $taken[$key][0];
                        ls_rc_fail("$name already gets the answer of {$first[1]} (question {$first[0]}). "
                            . ($textTypes === null ? 'This version of the plugin sends one answer to each field' : 'It is not a text field, so it takes one answer')
                            . ': the first answered question in the survey\'s order. Nothing was stored. Map this question to another field, or take the other question off this one first (crm-link.sh unmap)');
                    }
                    $shared[] = "$name also gets the answer" . (count($codes) > 1 ? 's' : '') . ' of ' . implode(', ', $codes) . '. '
                        . (in_array($type, $textTypes[1], true)
                            ? 'Each answered question arrives on its own line, as "question: answer".'
                            : 'The answered questions arrive together, as "question: answer", separated by "; ".');
                }
            }
            // Where the plugin reads the mapping when an answer set is completed.
            $attribute = QuestionAttribute::model()->findByAttributes(array('qid' => $qid, 'attribute' => 'suitecrm_mappings_json'));
            if (!$attribute) {
                $attribute = new QuestionAttribute();
                $attribute->qid = $qid;
                $attribute->attribute = 'suitecrm_mappings_json';
                $attribute->language = null;
            }
            $attribute->value = json_encode($clean, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
            if (!$attribute->save()) {
                ls_rc_fail('LimeSurvey did not save the mapping: ' . json_encode($attribute->getErrors()));
            }
            // A copy in the plugin's own table, through the plugin's own class. Only the plugin's actionGetMappings
            // address reads it.
            $table = 'not updated: the plugin\'s class was not found';
            $class = "$root/plugins/SuiteCRMIntegration/classes/DatabaseSchema.php";
            if (is_file($class)) {
                // The attribute above is what counts when an answer set is completed. The table is only a copy,
                // so a failure here is reported and does not undo the mapping.
                try {
                    require_once $class;
                    if (class_exists('SuiteCRMDatabaseSchema')) {
                        $schema = new SuiteCRMDatabaseSchema();
                        $table = $schema->saveMappings((int) $question->sid, $qid, $clean) ? 'updated' : 'not updated: the plugin could not save it';
                    }
                } catch (Throwable $e) {
                    $table = 'not updated: ' . mb_substr($e->getMessage(), 0, 200);
                }
            }
            ls_rc_reply(array('qid' => $qid, 'code' => $question->title, 'sid' => (int) $question->sid, 'mappings' => $clean, 'plugin_table' => $table,
                'shared' => $shared, 'kept' => $kept));
            break;

        case 'set-survey-link':
            $sid = ls_sid($request);
            ls_survey($sid);
            $on = !empty($request['enabled']);
            $rows = PluginSetting::model()->findAllByAttributes(array('plugin_id' => $pid, 'model' => 'Survey', 'model_id' => $sid, 'key' => 'survey_enabled'));
            $keep = array_shift($rows);
            $removed = 0;
            foreach ($rows as $extra) {
                $extra->delete();
                $removed++;
            }
            if (!$keep) {
                $keep = new PluginSetting();
                $keep->plugin_id = $pid;
                $keep->model = 'Survey';
                $keep->model_id = $sid;
                $keep->key = 'survey_enabled';
            }
            $keep->value = json_encode($on ? '1' : '0');
            if (!$keep->save()) {
                ls_rc_fail('LimeSurvey did not save the setting: ' . json_encode($keep->getErrors()));
            }
            ls_rc_reply(array('sid' => $sid, 'link_on' => $on, 'duplicate_rows_removed' => $removed));
            break;

        default:
            ls_rc_fail('unknown action. ls-crm.php takes status, mappings, set-mapping and set-survey-link');
    }
});
