<?php
/** The stand-in's API client (tests only): the module list, the link's fixed client id, and a field list that needs no SuiteCRM. */
class SuiteCRMApiClient
{
    public const LINK_CLIENT_ID = '789aa2c1-b3d0-4e01-8c99-ddac7afa01c9';

    public const ALLOWED_MODULES = ['Leads', 'Cases'];

    public function __construct(array $config)
    {
    }

    public static function isAllowedModule($moduleName): bool
    {
        return is_string($moduleName) && in_array($moduleName, self::ALLOWED_MODULES, true);
    }

    // As the real client's: the real DatabaseSchema.php, which the scripts test copies in, checks each stored mapping
    // with it (D503-934).
    public static function isFieldName($fieldName): bool
    {
        return is_string($fieldName) && preg_match('/^[A-Za-z0-9_]+$/D', $fieldName) === 1;
    }

    public function getModuleFields(string $moduleName): array
    {
        if (!self::isAllowedModule($moduleName)) {
            throw new InvalidArgumentException('The plugin does not read or write this SuiteCRM module');
        }
        if (is_file(dirname(__DIR__, 2) . '/suitecrm-down')) {
            throw new Exception('cURL error: Could not resolve host: suitecrm');
        }
        $fields = array(
            'Leads' => array('first_name' => 'First Name', 'last_name' => 'Last Name', 'email1' => 'Email Address',
                'phone_work' => 'Office Phone', 'account_name' => 'Account Name', 'description' => 'Description'),
            'Cases' => array('name' => 'Subject', 'description' => 'Description', 'priority' => 'Priority', 'case_number' => 'Number'),
        );
        $types = array('description' => 'text', 'priority' => 'enum', 'case_number' => 'int');
        $out = array();
        foreach ($fields[$moduleName] as $name => $label) {
            $out[$name] = array('name' => $name, 'module' => $moduleName, 'type' => isset($types[$name]) ? $types[$name] : 'varchar', 'label' => $label);
        }
        return $out;
    }
}
