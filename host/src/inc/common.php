<?php
/*
 * Shared code of the Status Light API endpoints.
 * Only included by the endpoint scripts, never served (see .htaccess).
 */

declare(strict_types=1);

// Access token of the protected endpoints, required in the request header X-Status-Light-Token.
// Hard coded for now; to be moved into the configuration.
const ACCESS_TOKEN = '80c3cba16af75c7c2f9e2a70c0efb7ea37c18c916b23848f';

header('Cache-Control: no-store');

/**
 * Ends the request with the status code and no body.
 * If $logMessage is given, it is written to the error log, tagged with the endpoint name.
 */
function respond(int $code, ?string $logMessage = null): never
{
    if ($logMessage !== null) {
        $endpoint = basename($_SERVER['SCRIPT_FILENAME'] ?? 'unknown', '.php');
        $ip = $_SERVER['REMOTE_ADDR'] ?? '?';
        error_log("status-light $endpoint: [$code] $logMessage (from $ip)");
    }
    http_response_code($code);
    exit;
}

/** Quotes a client-supplied value for the log, escaping control characters */
function q(string $value): string
{
    return '"' . addcslashes(substr($value, 0, 64), "\0..\37\"\\\177") . '"';
}

/** Returns the string value of a GET parameter, or null if absent or empty; rejects non-string values with 400 */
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

/**
 * Ends the request with status 200 and $data as JSON body.
 * Throws JsonException if $data cannot be encoded; nothing is sent then.
 */
function respondJson(array $data): never
{
    $json = json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
    header('Content-Type: application/json; charset=utf-8');
    echo $json;
    exit;
}

/** Ends the request with 405 unless it uses the given HTTP method */
function requireMethod(string $method): void
{
    if (($_SERVER['REQUEST_METHOD'] ?? '') !== $method) {
        header("Allow: $method");
        respond(405, 'method ' . ($_SERVER['REQUEST_METHOD'] ?? '?') . ' not allowed');
    }
}

/** Ends the request with 403 unless it has the access token in the header X-Status-Light-Token */
function requireAccessToken(): void
{
    // PHP's name for the header X-Status-Light-Token (header names are case-insensitive)
    $token = $_SERVER['HTTP_X_STATUS_LIGHT_TOKEN'] ?? null;
    if (!is_string($token) || $token === '') {
        respond(403, 'missing access token');
    }
    if (!hash_equals(ACCESS_TOKEN, $token)) {
        respond(403, 'wrong access token');
    }
}

/**
 * Loads inc/config.php, and adds the quoted table names as $config['tables']['signals'|'events'|'meta'].
 * Ends the request with 500 if the configuration is missing or invalid.
 */
function loadConfig(): array
{
    $configFile = __DIR__ . '/config.php';
    if (!is_file($configFile)) {
        respond(500, "configuration file $configFile missing");
    }
    $config = require $configFile;

    // Table names are put into SQL text directly, so the prefix must be strictly limited
    $prefix = $config['table_prefix'] ?? 'sl_';
    if (!is_string($prefix) || preg_match('/^[A-Za-z0-9_]{0,32}$/D', $prefix) !== 1) {
        respond(500, 'invalid table_prefix in configuration, allowed are up to 32 letters, digits and underscores');
    }
    $config['tables'] = [
        'signals' => "`{$prefix}signals`",
        'events'  => "`{$prefix}events`",
        'meta'    => "`{$prefix}meta`",
    ];
    return $config;
}

/**
 * Connects to the configured database with the login for $access, 'read' or 'write'.
 * Reading falls back to the 'write' login if no 'read' login is configured.
 * If 'ssl_ca' is configured, the connection is encrypted and the server certificate is verified against that CA.
 * Throws PDOException on failure, RuntimeException if the login is not configured or the CA file is missing.
 */
function connectDb(array $config, string $access): PDO
{
    $db = $config['db'];
    $login = match ($access) {
        'write' => $db['write'] ?? null,
        'read'  => $db['read'] ?? $db['write'] ?? null,
        default => throw new InvalidArgumentException("unknown database access '$access'"),
    };
    if (!is_array($login) || !is_string($login['user'] ?? null) || !is_string($login['password'] ?? null)) {
        throw new RuntimeException("no database login for '$access' in the configuration");
    }
    $options = [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_EMULATE_PREPARES => false,
    ];
    $sslCa = $db['ssl_ca'] ?? null;
    if ($sslCa !== null) {
        if (!is_string($sslCa) || !is_file($sslCa)) {
            throw new RuntimeException('database ssl_ca file ' . var_export($sslCa, true) . ' not found');
        }
        $options[Pdo\Mysql::ATTR_SSL_CA] = $sslCa;
        $options[Pdo\Mysql::ATTR_SSL_VERIFY_SERVER_CERT] = true;
    }
    return new PDO(
        "mysql:host={$db['host']};port={$db['port']};dbname={$db['name']};charset=utf8mb4",
        $login['user'],
        $login['password'],
        $options
    );
}
