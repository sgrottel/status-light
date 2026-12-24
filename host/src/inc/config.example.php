<?php
// Status Light host configuration.
// Copy this file to config.php and adjust the values. config.php is not committed.
// The values below match the local docker test setup (see docker/.env).
return [
    'db' => [
        'host' => 'mysql',
        'port' => 3306,
        'name' => 'statuslight',
        // Optional: CA certificate (PEM file) to connect with SSL and verify the server certificate.
        // Leave it out for an unencrypted connection, like in the local docker test setup.
        // Example for the hoster's database: 'ssl_ca' => __DIR__ . '/sqlca.pem',
        // Login with SELECT, INSERT, UPDATE, DELETE; used by push.php
        'write' => [
            'user'     => 'statuslight_rw',
            'password' => 'statuslight_rw_password',
        ],
        // Login with SELECT only; used by view.php, counts.php and version.php.
        // Optional: if missing, the 'write' login is used for reading, too.
        'read' => [
            'user'     => 'statuslight_ro',
            'password' => 'statuslight_ro_password',
        ],
        // No admin login here: creating and changing tables is done by hand, see host/sql/README.md
    ],
    // Prefix of all database table names. Letters, digits and underscores only.
    // Must match the prefix used when creating the tables from host/sql/schema.sql.
    'table_prefix' => 'sl_',
    // Maximum length of an event message, in characters
    'max_message_length' => 1024,
];
