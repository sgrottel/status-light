<?php
/*
 * Shared status evaluation of the Status Light API endpoints.
 * Only included by the endpoint scripts, never served (see .htaccess).
 *
 * Status evaluation of a signal at the time "now":
 *   - no event yet:                              status 0, status_at null
 *   - now >= last_event_at + timeout2_s:         timeout2_status, status_at = last_event_at + timeout2_s
 *   - else now >= last_event_at + timeout1_s:    timeout1_status, status_at = last_event_at + timeout1_s
 *   - else:                                      last_status, status_at = last_event_at
 */

declare(strict_types=1);

/** Format of times in API responses: ISO 8601, UTC, milliseconds */
const TIME_FORMAT = 'Y-m-d\TH:i:s.v\Z';

/** Format of DATETIME(3) values in the database, which are UTC */
const DB_TIME_FORMAT = 'Y-m-d H:i:s.v';

/** Columns of the signals table evaluateSignal() needs */
const EVALUATION_COLUMNS = 'last_status, last_event_at, timeout1_s, timeout1_status, timeout2_s, timeout2_status';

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
 * Evaluates a signal's status at the time $now; $signal holds the EVALUATION_COLUMNS.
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

/**
 * Returns the time to evaluate the signals for: the GET parameter "now", or the current time.
 * "now" is ISO 8601 with time zone, e.g. 2026-12-24T18:00:00Z or 2026-12-24T19:00:00.000+01:00.
 * Ends the request with 400 if it is invalid. The result is in UTC.
 */
function getNowParam(): DateTimeImmutable
{
    $utc = new DateTimeZone('UTC');
    $nowText = getParam('now');
    if ($nowText === null) {
        return new DateTimeImmutable('now', $utc);
    }
    // ISO 8601 / RFC 3339 date and time, optional milliseconds, mandatory time zone
    $valid = preg_match('/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?(Z|[+-]\d{2}:\d{2})$/D', $nowText) === 1;
    $now = $valid ? date_create_immutable($nowText) : false;
    $errors = DateTimeImmutable::getLastErrors();
    if ($now === false || ($errors !== false && $errors['warning_count'] > 0)) {
        respond(400, 'invalid parameter "now" ' . q($nowText) . ', expected e.g. 2026-12-24T18:00:00Z');
    }
    return $now->setTimezone($utc);
}
