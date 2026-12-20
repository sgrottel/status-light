<?php
/*
 * Status Light view API endpoint
 *
 * Returns the evaluated status of the enabled signals, ordered by slug.
 *
 * Request: HTTP GET
 *   Header X-Status-Light-Token: the access token (see VIEW_TOKEN), required
 *   Query parameters, all optional:
 *   limit  number of signals per page, 1 to 1000, default 100
 *   after  slug of the last signal of the previous page: returns the signals after it.
 *          Pass the "next" value of the previous response. Signals added or removed in
 *          between do not shift the pages: no signal is returned twice or skipped.
 *   now    the time to evaluate the signals' timeouts for, mainly for testing.
 *          ISO 8601 with time zone, e.g. 2026-12-24T18:00:00Z or 2026-12-24T19:00:00.000+01:00.
 *          Default: the current time. Only the timeouts are evaluated for this time;
 *          the last event is always the newest stored one.
 *
 * Response:
 *   200  JSON, application/json:
 *        {
 *          "now": "2026-12-24T18:00:00.000Z",        evaluation time, UTC
 *          "signals": [
 *            {
 *              "slug": "nas-backup",
 *              "name": "NAS Backup",
 *              "status": 3,                             0 black, 1 grey, 2 green, 3 yellow, 4 red
 *              "status_at": "2026-12-24T02:00:00.000Z"  when this status went into effect, UTC; null if never pushed
 *            }
 *          ],
 *          "next": "nas-backup"                       "after" value for the next page; null on the last page
 *        }
 *   400  invalid parameter (no body)
 *   403  missing or wrong access token (no body)
 *   405  method is not GET (no body)
 *   500  server or database error (no body)
 *
 * Status evaluation:
 *   - no event yet:                              status 0, status_at null
 *   - now >= last_event_at + timeout2_s:         timeout2_status, status_at = last_event_at + timeout2_s
 *   - else now >= last_event_at + timeout1_s:    timeout1_status, status_at = last_event_at + timeout1_s
 *   - else:                                      last_status, status_at = last_event_at
 *
 * Errors are written to the web server's error log.
 *
 * Example:
 *   curl -H "X-Status-Light-Token: <token>" "https://.../view.php?limit=50"
 *   Invoke-RestMethod -Headers @{ "X-Status-Light-Token" = "<token>" } "https://.../view.php?limit=50"
 */

declare(strict_types=1);

require __DIR__ . '/inc/common.php';

const DEFAULT_LIMIT = 100;
const MAX_LIMIT = 1000;

// Access token, required in the request header X-Status-Light-Token.
// Hard coded for now; to be moved into the configuration.
const VIEW_TOKEN = '80c3cba16af75c7c2f9e2a70c0efb7ea37c18c916b23848f';

const TIME_FORMAT = 'Y-m-d\TH:i:s.v\Z';
const DB_TIME_FORMAT = 'Y-m-d H:i:s.v';

/** Returns the string value of a GET parameter, or null if absent or empty; rejects non-string values */
function getParam(string $name): ?string
{
    if (!isset($_GET[$name])) {
        return null;
    }
    if (!is_string($_GET[$name])) {
        respond(400, "invalid parameter \"$name\"");
    }
    return $_GET[$name] === '' ? null : $_GET[$name];
}

/** Parses a DATETIME(3) value from the database, which is UTC */
function parseDbTime(string $value): DateTimeImmutable
{
    $time = DateTimeImmutable::createFromFormat(DB_TIME_FORMAT, $value, new DateTimeZone('UTC'));
    if ($time === false) {
        // DATETIME values without fractional digits
        $time = DateTimeImmutable::createFromFormat('Y-m-d H:i:s', $value, new DateTimeZone('UTC'));
    }
    if ($time === false) {
        throw new RuntimeException("unexpected time value from database: $value");
    }
    return $time;
}

/**
 * Evaluates a signal's status at the time $now.
 * Returns [status, status_at], status_at being null if the signal never received an event.
 */
function evaluateSignal(array $signal, DateTimeImmutable $now): array
{
    if ($signal['last_event_at'] === null) {
        return [0, null];
    }
    $lastEventAt = parseDbTime($signal['last_event_at']);
    foreach ([2, 1] as $n) {
        $timeout = $signal["timeout{$n}_s"];
        if ($timeout === null) {
            continue;
        }
        $timeoutAt = $lastEventAt->modify('+' . (int)$timeout . ' seconds');
        if ($now >= $timeoutAt) {
            return [(int)$signal["timeout{$n}_status"], $timeoutAt];
        }
    }
    return [(int)$signal['last_status'], $lastEventAt];
}

requireMethod('GET');

// HTTP_X_STATUS_LIGHT_TOKEN: PHP's name for the header X-Status-Light-Token (header names are case-insensitive)
$token = $_SERVER['HTTP_X_STATUS_LIGHT_TOKEN'] ?? null;
if (!is_string($token) || $token === '') {
    respond(403, 'missing access token');
}
if (!hash_equals(VIEW_TOKEN, $token)) {
    respond(403, 'wrong access token');
}

$config = loadConfig();
$tableSignals = $config['tables']['signals'];

// --- validate input -------------------------------------------------------

$limit = DEFAULT_LIMIT;
$limitText = getParam('limit');
if ($limitText !== null) {
    if (preg_match('/^[1-9][0-9]{0,3}$/D', $limitText) !== 1 || (int)$limitText > MAX_LIMIT) {
        respond(400, 'invalid limit ' . q($limitText) . ', expected 1 to ' . MAX_LIMIT);
    }
    $limit = (int)$limitText;
}

$after = getParam('after');
if ($after !== null && (!mb_check_encoding($after, 'UTF-8') || mb_strlen($after, 'UTF-8') > 64)) {
    respond(400, 'invalid parameter "after"');
}

$utc = new DateTimeZone('UTC');
$nowText = getParam('now');
if ($nowText === null) {
    $now = new DateTimeImmutable('now', $utc);
} else {
    // ISO 8601 / RFC 3339 date and time, optional milliseconds, mandatory time zone
    $valid = preg_match('/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?(Z|[+-]\d{2}:\d{2})$/D', $nowText) === 1;
    $now = $valid ? date_create_immutable($nowText) : false;
    $errors = DateTimeImmutable::getLastErrors();
    if ($now === false || ($errors !== false && $errors['warning_count'] > 0)) {
        respond(400, 'invalid parameter "now" ' . q($nowText) . ', expected e.g. 2026-12-24T18:00:00Z');
    }
    $now = $now->setTimezone($utc);
}

// --- query signals --------------------------------------------------------

try {
    $pdo = connectDb($config);

    // Keyset pagination: continue after the given slug, fetch one more to know if there is a next page
    $sql = "SELECT slug, name, last_status, last_event_at,
                   timeout1_s, timeout1_status, timeout2_s, timeout2_status
            FROM $tableSignals
            WHERE enabled = 1" . ($after !== null ? ' AND slug > :after' : '') . "
            ORDER BY slug
            LIMIT :limit";
    $query = $pdo->prepare($sql);
    if ($after !== null) {
        $query->bindValue('after', $after);
    }
    $query->bindValue('limit', $limit + 1, PDO::PARAM_INT);
    $query->execute();
    $rows = $query->fetchAll(PDO::FETCH_ASSOC);

    $hasMore = count($rows) > $limit;
    $rows = array_slice($rows, 0, $limit);

    $signals = [];
    foreach ($rows as $row) {
        [$status, $statusAt] = evaluateSignal($row, $now);
        $signals[] = [
            'slug'        => $row['slug'],
            'name'        => $row['name'],
            'status'      => $status,
            'status_at'   => $statusAt?->format(TIME_FORMAT),
        ];
    }

    $json = json_encode(
        [
            'now'     => $now->format(TIME_FORMAT),
            'signals' => $signals,
            'next'    => $hasMore ? end($signals)['slug'] : null,
        ],
        JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR
    );
} catch (Throwable $e) {
    respond(500, 'failed to query signals: ' . get_class($e) . ': ' . $e->getMessage());
}

header('Content-Type: application/json; charset=utf-8');
echo $json;
