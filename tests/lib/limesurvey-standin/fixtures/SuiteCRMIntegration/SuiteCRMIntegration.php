<?php
/**
 * A stand-in for Clouve's SuiteCRM plugin (magneto: apps/limesurvey/image/installer/SuiteCRMIntegration), for the
 * limesurvey skill's tests only. It has the parts of the real plugin (5.0.3) that the skill's crm-link.sh leans on,
 * with the same names, and talks to no SuiteCRM:
 *   - the class SuiteCRMApiClient with the list of modules the plugin writes to (ALLOWED_MODULES) and the Customer Kit
 *     link's fixed client id (LINK_CLIENT_ID);
 *   - the plugin's protected getCacheManager(), whose getFields($module) gives a module's fields, keyed by the
 *     field's name, and FieldCacheManager::getCachedFields() for what the cache holds;
 *   - the class SuiteCRMDatabaseSchema with saveMappings(), which writes the plugin's own mappings table;
 *   - the tables lime_survey_crm_mappings and lime_survey_crm_sync_log, made on activation with the columns the
 *     real plugin gives them;
 *   - linkStatus(), Check Status's rows with the real one's keys (plugin_on, suitecrm_http, suitecrm_signin,
 *     field_lists, encrypted_questions with question_ids, overall);
 *   - signOutOfSuiteCRM(), which here writes a line to signout-calls in this folder for each call, so a test counts
 *     them;
 *   - isQuestionEncrypted() and ENCRYPTED_QUESTION_REFUSAL, the rule and the words for an encrypted question
 *     (D503-151);
 *   - the real plugin's plan (surveyPlan(), D503-934) and the sync's loaders and reading of a response it runs on:
 *     the test copies the real classes/SurveyPlanTrait.php, DataTransformer.php and DatabaseSchema.php into this
 *     folder (over the stand-in's DatabaseSchema.php), and this class uses the trait as the real one does, so the
 *     skill is checked against the plugin's own plan, never a copy of it.
 * When the file suitecrm-down exists next to the plugin's folder, getFields() throws, as the real one does when
 * SuiteCRM does not answer, and linkStatus() says SuiteCRM's address does not answer.
 */
require_once __DIR__ . '/classes/SuiteCRMApiClient.php';
require_once __DIR__ . '/classes/FieldCacheManager.php';
require_once __DIR__ . '/classes/DatabaseSchema.php';
require_once __DIR__ . '/classes/DataTransformer.php';
require_once __DIR__ . '/classes/SurveyPlanTrait.php';

class SuiteCRMIntegration extends PluginBase
{
    use SuiteCRMSurveyPlan;

    public const ENCRYPTED_QUESTION_REFUSAL = "%s is an encrypted question, so its answers stay in LimeSurvey and can't be sent to SuiteCRM. Nothing was stored.";

    protected $storage = 'DbStorage';
    protected static $name = 'SuiteCRMIntegration';
    protected static $description = 'A stand-in for Clouve\'s SuiteCRM plugin (tests only)';
    protected $encryptedSettings = array('oauth_cc_client_secret');
    protected $settings = array(
        'enabled' => array('type' => 'checkbox', 'label' => 'Enable SuiteCRM Integration', 'default' => '0'),
        'suitecrm_url' => array('type' => 'string', 'label' => 'SuiteCRM URL'),
        'oauth_cc_client_id' => array('type' => 'string', 'label' => 'Link client ID'),
    );
    private $cacheManager = null;

    public function init()
    {
        $this->subscribe('beforeActivate');
    }

    public function beforeActivate()
    {
        $schema = new SuiteCRMDatabaseSchema();
        $schema->install();
    }

    public function getSetting(string $key, ?string $lang = null, ?int $surveyId = null, $default = null)
    {
        return $this->get($key, null, null, $default);
    }

    public static function isQuestionEncrypted(int $questionId): bool
    {
        $value = Yii::app()->db->createCommand('SELECT encrypted FROM {{questions}} WHERE qid = :qid')->queryScalar(array(':qid' => $questionId));
        return $value === 'Y';
    }

    public function signOutOfSuiteCRM($event = null): void
    {
        @file_put_contents(__DIR__ . '/signout-calls', "signed out\n", FILE_APPEND);
    }

    public function linkStatus(): array
    {
        $down = is_file(dirname(__DIR__) . '/suitecrm-down');
        $skipped = array('status' => 'skipped', 'message' => 'Not tried, because a check above did not pass.');
        $status = array(
            'timestamp' => date('Y-m-d H:i:s'),
            'plugin_on' => $this->get('enabled') === '1'
                ? array('status' => 'ok', 'message' => 'The plugin is on, and its link to SuiteCRM is enabled.')
                : array('status' => 'error', 'message' => "The plugin's link to SuiteCRM is disabled, so no survey sends anything. Set Enable SuiteCRM Integration below to Enabled and save."),
            'suitecrm_http' => $down
                ? array('status' => 'error', 'message' => "SuiteCRM's address does not answer (stand-in). Check SuiteCRM URL below, and that SuiteCRM is running.")
                : array('status' => 'ok', 'message' => "SuiteCRM's address answers (HTTP 200)."),
        );
        $status['suitecrm_signin'] = $down ? $skipped : array('status' => 'ok', 'message' => 'SuiteCRM accepted the sign-in that a sync makes (HTTP 200)');
        $status['field_lists'] = $down ? $skipped : array('status' => 'ok', 'message' => 'SuiteCRM gave the field lists of Leads (6 fields) and Cases (3 fields).');
        $status['encrypted_questions'] = array('status' => 'ok', 'message' => 'No mapped question is encrypted.', 'question_ids' => array());
        $ok = true;
        $error = false;
        foreach (array('plugin_on', 'suitecrm_http', 'suitecrm_signin', 'field_lists') as $key) {
            $ok = $ok && $status[$key]['status'] === 'ok';
            $error = $error || $status[$key]['status'] === 'error';
        }
        $status['overall'] = $ok ? 'ready' : ($error ? 'error' : 'pending');
        return $status;
    }

    // What the trait needs of the class, as the real plugin has it.
    protected function getDbSchema(): SuiteCRMDatabaseSchema
    {
        return new SuiteCRMDatabaseSchema();
    }

    protected function getDataTransformer(): SuiteCRMDataTransformer
    {
        return new SuiteCRMDataTransformer();
    }

    protected function debugLog($message): void
    {
    }

    protected function getCacheManager(): FieldCacheManager
    {
        if ($this->cacheManager === null) {
            $this->cacheManager = new FieldCacheManager(new SuiteCRMApiClient(array()), $this, 24);
        }
        return $this->cacheManager;
    }
}
