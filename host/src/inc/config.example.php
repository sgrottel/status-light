<?php
// Status Light host configuration.
// Copy this file to config.php and adjust the values. config.php is not committed.
// The values below match the local docker test setup (see docker/.env).
return [
    'db' => [
        'host'     => 'mysql',
        'port'     => 3306,
        'name'     => 'statuslight',
        'user'     => 'sgrdbuser',
        'password' => 'sgrdbpassword',
    ],
    // Prefix of all database table names. Letters, digits and underscores only.
    // Must match the prefix used when creating the tables from host/sql/schema.sql.
    'table_prefix' => 'sl_',
    // Maximum length of an event message, in characters
    'max_message_length' => 1024,
];
