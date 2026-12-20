<?php
/*
 * Status Light counts API endpoint
 *
 * Returns how many enabled signals have each status. Freely accessible, no access token.
 *
 * Request: HTTP GET, query parameters, all optional
 *   now  the time to evaluate the signals' timeouts for, mainly for testing.
 *        ISO 8601 with time zone, e.g. 2026-12-24T18:00:00Z or 2026-12-24T19:00:00.000+01:00.
 *        Default: the current time.
 *
 * Response:
 *   200  JSON, application/json; number of signals per status, and in total:
 *        { "0": 1, "1": 0, "2": 5, "3": 1, "4": 0, "total": 7 }
 *        Status: 0 black, 1 grey, 2 green, 3 yellow, 4 red
 *   400  invalid parameter (no body)
 *   405  method is not GET (no body)
 *   500  server or database error (no body)
 *
 * The status of each signal is evaluated as by view.php (see inc/signals.php).
 *
 * Errors are written to the web server's error log.
 *
 * Example:
 *   curl "https://.../counts.php"
 *   Invoke-RestMethod "https://.../counts.php"
 */

declare(strict_types=1);

require __DIR__ . '/inc/common.php';
require __DIR__ . '/inc/signals.php';

requireMethod('GET');
$config = loadConfig();
$tableSignals = $config['tables']['signals'];

$now = getNowParam();

try {
    $pdo = connectDb($config, 'read');
    $rows = $pdo->query("SELECT " . EVALUATION_COLUMNS . " FROM $tableSignals WHERE enabled = 1")
        ->fetchAll(PDO::FETCH_ASSOC);

    $counts = ['0' => 0, '1' => 0, '2' => 0, '3' => 0, '4' => 0];
    foreach ($rows as $row) {
        [$status] = evaluateSignal($row, $now);
        $counts[(string)$status]++;
    }
    $counts['total'] = count($rows);

    // Encoded as JSON object, not as list, because of the "total" key
    respondJson($counts);
} catch (Throwable $e) {
    respond(500, 'failed to count signals: ' . get_class($e) . ': ' . $e->getMessage());
}
