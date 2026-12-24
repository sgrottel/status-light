<?php
/*
 * Status Light version API endpoint
 *
 * Returns the versions of the software and of the database schema,
 * e.g. to check after an update that the code and the tables fit together.
 *
 * Request: HTTP GET
 *   Header X-Status-Light-Token: the access token (see ACCESS_TOKEN in inc/common.php), required
 *
 * Response:
 *   200  JSON, application/json:
 *        {
 *          "version": "0.2.0",      version of the software
 *          "schema": 2,             schema version of the database; null if unknown, i.e. older than 2
 *          "schema_required": 2     schema version the software needs
 *        }
 *        If "schema" is lower than "schema_required", migrations are missing (see host/sql/README.md).
 *   403  missing or wrong access token (no body)
 *   405  method is not GET (no body)
 *   500  server or database error (no body)
 *
 * Errors are written to the web server's error log.
 *
 * Example:
 *   curl -H "X-Status-Light-Token: <token>" "https://.../version.php"
 *   Invoke-RestMethod -Headers @{ "X-Status-Light-Token" = "<token>" } "https://.../version.php"
 */

declare(strict_types=1);

require __DIR__ . '/inc/common.php';
require __DIR__ . '/inc/version.php';

const SQLSTATE_TABLE_NOT_FOUND = '42S02';

/** Returns the schema version stored in the database, or null if there is none */
function readSchemaVersion(PDO $pdo, string $tableMeta): ?int
{
    try {
        $value = $pdo->query("SELECT value FROM $tableMeta WHERE name = 'schema_version'")->fetchColumn();
    } catch (PDOException $e) {
        if ($e->getCode() === SQLSTATE_TABLE_NOT_FOUND) {
            return null; // the meta table was added with schema version 2
        }
        throw $e;
    }
    return $value === false ? null : (int)$value;
}

requireMethod('GET');
requireAccessToken();
$config = loadConfig();

try {
    respondJson([
        'version'         => VERSION,
        'schema'          => readSchemaVersion(connectDb($config, 'read'), $config['tables']['meta']),
        'schema_required' => SCHEMA_VERSION,
    ]);
} catch (Throwable $e) {
    respond(500, 'failed to read the schema version: ' . get_class($e) . ': ' . $e->getMessage());
}
