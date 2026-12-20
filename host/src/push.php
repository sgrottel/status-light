<?php
/*
 * Status Light push API endpoint
 *
 * A source pushes one event into its existing signal.
 *
 * Request: HTTP POST, form fields (application/x-www-form-urlencoded or multipart/form-data)
 *   signal   required  slug of the signal
 *   token    required  the signal's secret push token
 *   status   required  0 black, 1 grey, 2 green, 3 yellow, 4 red
 *   message  optional  UTF-8 text, up to max_message_length characters
 *
 * Response: status code only, no body
 *   204  event stored
 *   400  missing or invalid field
 *   403  unknown signal or wrong token
 *   405  method is not POST
 *   500  server or database error
 *
 * After storing the event, the signal's old events are deleted according to
 * its retention_s and max_events (see host/sql/README.md).
 *
 * Errors are written to the web server's error log.
 *
 * Examples:
 *   curl -X POST -d signal=test-server -d token=test-token-server -d status=2 https://.../push.php
 *
 *   PowerShell 7 and Windows PowerShell 5.1 (non-2xx status codes throw an exception):
 *   (Invoke-WebRequest -UseBasicParsing -Method Post -Uri https://.../push.php -Body @{
 *       signal = 'test-server'; token = 'test-token-server'; status = 2; message = 'All good'
 *   }).StatusCode
 */

declare(strict_types=1);

header('Cache-Control: no-store');

function respond(int $code, ?string $logMessage = null): never
{
    if ($logMessage !== null) {
        $ip = $_SERVER['REMOTE_ADDR'] ?? '?';
        error_log("status-light push: [$code] $logMessage (from $ip)");
    }
    http_response_code($code);
    exit;
}

/** Quotes a client-supplied value for the log, escaping control characters */
function q(string $value): string
{
    return '"' . addcslashes(substr($value, 0, 64), "\0..\37\"\\\177") . '"';
}

/** Returns the string value of a POST field, or null if absent; rejects non-string values */
function postField(string $name): ?string
{
    if (!isset($_POST[$name])) {
        return null;
    }
    if (!is_string($_POST[$name])) {
        respond(400, "invalid field \"$name\"");
    }
    return $_POST[$name];
}

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    header('Allow: POST');
    respond(405, 'method ' . ($_SERVER['REQUEST_METHOD'] ?? '?') . ' not allowed');
}

$configFile = __DIR__ . '/inc/config.php';
if (!is_file($configFile)) {
    respond(500, "configuration file $configFile missing");
}
$config = require $configFile;
$maxMessageLength = (int)($config['max_message_length'] ?? 1024);

// Table names are put into SQL text directly, so the prefix must be strictly limited
$tablePrefix = $config['table_prefix'] ?? 'sl_';
if (!is_string($tablePrefix) || preg_match('/^[A-Za-z0-9_]{0,32}$/D', $tablePrefix) !== 1) {
    respond(500, 'invalid table_prefix in configuration, allowed are up to 32 letters, digits and underscores');
}
$tableSignals = "`{$tablePrefix}signals`";
$tableEvents = "`{$tablePrefix}events`";

// --- validate input -------------------------------------------------------

$slug = postField('signal');
if ($slug === null || $slug === '') {
    respond(400, 'missing field "signal"');
}
if (!mb_check_encoding($slug, 'UTF-8') || mb_strlen($slug, 'UTF-8') > 64) {
    respond(400, 'invalid field "signal"');
}
$s = q($slug);

$token = postField('token');
if ($token === null || $token === '') {
    respond(400, "missing field \"token\" for signal $s");
}

$statusText = postField('status');
if ($statusText === null || $statusText === '') {
    respond(400, "missing field \"status\" for signal $s");
}
if (preg_match('/^[0-4]$/D', $statusText) !== 1) {
    respond(400, "invalid status " . q($statusText) . " for signal $s, expected 0 to 4");
}
$status = (int)$statusText;

$message = postField('message');
if ($message === '') {
    $message = null;
}
if ($message !== null) {
    if (!mb_check_encoding($message, 'UTF-8')) {
        respond(400, "message for signal $s is not valid UTF-8");
    }
    $length = mb_strlen($message, 'UTF-8');
    if ($length > $maxMessageLength) {
        respond(400, "message for signal $s too long: $length characters, max $maxMessageLength");
    }
}

// --- store event ----------------------------------------------------------

try {
    $db = $config['db'];
    $pdo = new PDO(
        "mysql:host={$db['host']};port={$db['port']};dbname={$db['name']};charset=utf8mb4",
        $db['user'],
        $db['password'],
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_EMULATE_PREPARES => false,
        ]
    );

    $pdo->beginTransaction();

    $query = $pdo->prepare("SELECT id, push_token_hash, retention_s, max_events FROM $tableSignals
                            WHERE slug = ? FOR UPDATE");
    $query->execute([$slug]);
    $signal = $query->fetch(PDO::FETCH_ASSOC);

    if ($signal === false) {
        $pdo->rollBack();
        respond(403, "unknown signal $s");
    }
    if (!hash_equals(strtolower($signal['push_token_hash']), hash('sha256', $token))) {
        $pdo->rollBack();
        respond(403, "wrong token for signal $s");
    }

    $now = (new DateTimeImmutable('now', new DateTimeZone('UTC')))->format('Y-m-d H:i:s.v');

    $pdo->prepare("INSERT INTO $tableEvents (signal_id, status, message, received_at) VALUES (?, ?, ?, ?)")
        ->execute([$signal['id'], $status, $message, $now]);

    // Only move the signal's state forward in time
    $pdo->prepare("UPDATE $tableSignals SET last_status = ?, last_event_at = ?
                   WHERE id = ? AND (last_event_at IS NULL OR last_event_at <= ?)")
        ->execute([$status, $now, $signal['id'], $now]);

    // Retention: delete this signal's events that are too old, or beyond the newest max_events
    if ($signal['retention_s'] !== null) {
        $pdo->prepare("DELETE FROM $tableEvents WHERE signal_id = ? AND received_at < ? - INTERVAL ? SECOND")
            ->execute([$signal['id'], $now, (int)$signal['retention_s']]);
    }
    if ($signal['max_events'] !== null) {
        // MariaDB has no DELETE ... OFFSET: find the oldest event to keep, then delete everything older.
        // Ordered by (received_at, id), so events with equal times are counted exactly.
        $query = $pdo->prepare("SELECT received_at, id FROM $tableEvents WHERE signal_id = ?
                                ORDER BY received_at DESC, id DESC LIMIT 1 OFFSET ?");
        $query->bindValue(1, $signal['id'], PDO::PARAM_INT);
        $query->bindValue(2, (int)$signal['max_events'] - 1, PDO::PARAM_INT);
        $query->execute();
        $oldestKept = $query->fetch(PDO::FETCH_ASSOC);
        if ($oldestKept !== false) {
            $pdo->prepare("DELETE FROM $tableEvents WHERE signal_id = ?
                           AND (received_at < ? OR (received_at = ? AND id < ?))")
                ->execute([$signal['id'], $oldestKept['received_at'], $oldestKept['received_at'], $oldestKept['id']]);
        }
    }

    $pdo->commit();
} catch (Throwable $e) {
    if (isset($pdo) && $pdo->inTransaction()) {
        $pdo->rollBack();
    }
    respond(500, "failed to store event for signal $s: " . get_class($e) . ': ' . $e->getMessage());
}

respond(204);
