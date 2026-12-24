# Shared helpers for the Status Light test scripts.
# Tests run against the local docker setup (see docker/README.md), which must be running.
# They reset the tables in the configured database: never point them at production data!
#
# Database logins:
#   admin (MYSQL_USER in docker/.env)       test setup and reset, like phpMyAdmin with the admin login
#   read / write (host/src/inc/config.php)  used by the PHP code; checked by dbaccess.ps1

$script:BaseUrl = 'http://localhost:48100'
$script:DbContainer = 'sgr-statuslight-mysql'
$script:WebContainer = 'sgr-statuslight-httpd'
$script:SqlDir = Join-Path $PSScriptRoot '..\sql'
$script:DockerEnvFile = Join-Path $PSScriptRoot '..\..\docker\.env'

<#
.SYNOPSIS
Returns the values of docker/.env as hashtable.
#>
function Get-DockerEnv {
    $values = @{}
    foreach ($line in Get-Content -LiteralPath $script:DockerEnvFile -Encoding UTF8) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$') {
            $values[$Matches[1]] = $Matches[2]
        }
    }
    $values
}

<#
.SYNOPSIS
Returns the PHP configuration, host/src/inc/config.php, as hashtable.
It is evaluated by PHP in the web server container, exactly as the endpoints see it.
#>
function Get-AppConfig {
    $json = docker exec $script:WebContainer php -r 'echo json_encode(require "/var/www/html/inc/config.php");'
    if ($LASTEXITCODE -ne 0) { throw "reading config.php failed: $json" }
    $json | ConvertFrom-Json -AsHashtable
}

<#
.SYNOPSIS
Returns user, password and database name of a login: 'admin', 'read' or 'write'.
#>
function Get-DbLogin([ValidateSet('admin', 'read', 'write')][string]$Login = 'admin') {
    $env = Get-DockerEnv
    if ($Login -eq 'admin') {
        return @{ User = $env.MYSQL_USER; Password = $env.MYSQL_PASSWORD; Database = $env.MYSQL_DATABASE }
    }
    $db = (Get-AppConfig).db
    @{ User = $db[$Login].user; Password = $db[$Login].password; Database = $db.name }
}

# --- test run bookkeeping ---------------------------------------------------

<#
.SYNOPSIS
Starts a test run; pass the returned object to Test-Case and Complete-TestRun.
#>
function New-TestRun([string]$Name) {
    Write-Host "--- $Name" -ForegroundColor Cyan
    [pscustomobject]@{
        Name   = $Name
        Passed = [System.Collections.Generic.List[string]]::new()
        Failed = [System.Collections.Generic.List[string]]::new()
    }
}

<#
.SYNOPSIS
Runs one test: the test fails if the script block throws, e.g. from an Assert-* function.
#>
function Test-Case($Run, [string]$Name, [scriptblock]$Test) {
    try {
        $ErrorActionPreference = 'Stop'
        $null = & $Test
        $Run.Passed.Add($Name)
        Write-Host "  PASS  $Name" -ForegroundColor Green
    } catch {
        $Run.Failed.Add($Name)
        Write-Host "  FAIL  $Name" -ForegroundColor Red
        Write-Host "        $($_.Exception.Message)" -ForegroundColor Red
    }
}

<#
.SYNOPSIS
Prints the run's summary and returns the result object for RUNALL.ps1.
#>
function Complete-TestRun($Run) {
    $color = if ($Run.Failed.Count -eq 0) { 'Green' } else { 'Red' }
    Write-Host "--- $($Run.Name): $($Run.Passed.Count) passed, $($Run.Failed.Count) failed" -ForegroundColor $color
    $result = [pscustomobject]@{
        Script      = $Run.Name
        Passed      = $Run.Passed.Count
        Failed      = $Run.Failed.Count
        FailedTests = @($Run.Failed)
    }
    $result.PSObject.TypeNames.Insert(0, 'StatusLight.TestResult')
    $result
}

# --- assertions ---------------------------------------------------------------

function Assert-Equal($Expected, $Actual, [string]$What = 'value') {
    if ("$Expected" -cne "$Actual") {
        throw "$What`: expected '$Expected', got '$Actual'"
    }
}

function Assert-Match([string]$Pattern, $Actual, [string]$What = 'value') {
    if ("$Actual" -notmatch $Pattern) {
        throw "$What`: expected to match '$Pattern', got '$Actual'"
    }
}

function Assert-True($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

# --- environment ----------------------------------------------------------------

<#
.SYNOPSIS
Throws if the docker containers of the test setup are not running.
#>
function Assert-TestEnvironment {
    foreach ($container in $script:DbContainer, $script:WebContainer) {
        $state = docker inspect --format '{{.State.Running}}' $container 2>$null
        if ($state -ne 'true') {
            throw "container $container is not running; start the docker setup first (see docker/README.md)"
        }
    }
    # The tests write test data through the API: never run them against another database
    $db = (Get-AppConfig).db
    $dbName = (Get-DockerEnv)['MYSQL_DATABASE']
    if ($db.host -ne 'mysql' -or $db.name -ne $dbName) {
        throw "config.php uses database '$($db.name)' on '$($db.host)', not the local test database '$dbName' on 'mysql'; tests refused"
    }
}

<#
.SYNOPSIS
Returns the access token of the protected endpoints, as hard coded in host/src/inc/common.php.
#>
function Get-AccessToken {
    $commonPhp = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\src\inc\common.php') -Raw
    $token = [regex]::Match($commonPhp, "const ACCESS_TOKEN = '([^']+)';").Groups[1].Value
    if (-not $token) { throw 'ACCESS_TOKEN not found in common.php' }
    $token
}

# --- HTTP -------------------------------------------------------------------------

<#
.SYNOPSIS
Sends a request to the test web server and returns the response; never throws on HTTP error codes.
.PARAMETER Body
A hashtable is sent as application/x-www-form-urlencoded; a string is sent as-is with that content type.
#>
function Invoke-Api {
    param(
        [string]$Path,
        [string]$Method = 'Post',
        $Body,
        [hashtable]$Form,
        [hashtable]$Headers = @{}
    )
    $params = @{
        Uri                = "$($script:BaseUrl)/$Path"
        Method             = $Method
        Headers            = $Headers
        SkipHttpErrorCheck = $true
    }
    if ($Form) {
        $params.Form = $Form
    } elseif ($null -ne $Body) {
        $params.Body = $Body
        $params.ContentType = 'application/x-www-form-urlencoded'
    }
    Invoke-WebRequest @params
}

<#
.SYNOPSIS
Posts to push.php and returns the response.
#>
function Invoke-Push($Body, [hashtable]$Form) {
    Invoke-Api -Path 'push.php' -Body $Body -Form $Form
}

<#
.SYNOPSIS
Asserts a response's status code, and that it has no body.
#>
function Assert-Response($Response, [int]$StatusCode) {
    Assert-Equal $StatusCode ([int]$Response.StatusCode) 'HTTP status'
    $length = if ($Response.RawContentLength) { $Response.RawContentLength } else { 0 }
    Assert-Equal 0 $length 'response body length'
}

# --- database ---------------------------------------------------------------------

<#
.SYNOPSIS
Runs SQL in the test database and returns the result rows as tab-separated strings, without header.
{prefix} in the SQL is replaced with the configured table prefix.
Uses the admin login, unless another is given. Throws if the SQL fails, with the error in the message.
#>
function Invoke-Sql([string]$Sql, [ValidateSet('admin', 'read', 'write')][string]$Login = 'admin') {
    $render = Join-Path $script:SqlDir 'render.ps1'
    $db = Get-DbLogin $Login
    $previousEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    try {
        $rows = $Sql | & $render | docker exec -i $script:DbContainer mariadb -N -B `
            "-u$($db.User)" "-p$($db.Password)" $db.Database 2>&1
        if ($LASTEXITCODE -ne 0) { throw "SQL failed: $rows" }
        $rows
    } finally {
        [Console]::OutputEncoding = $previousEncoding
    }
}

<#
.SYNOPSIS
Resets the tables to the defined state of host/sql/test-data.sql, using the admin login.
#>
function Reset-TestData {
    $render = Join-Path $script:SqlDir 'render.ps1'
    $db = Get-DbLogin 'admin'
    $output = & $render (Join-Path $script:SqlDir 'test-data.sql') |
        docker exec -i $script:DbContainer mariadb "-u$($db.User)" "-p$($db.Password)" $db.Database 2>&1
    if ($LASTEXITCODE -ne 0) { throw "resetting test data failed: $output" }
}

# --- logs -------------------------------------------------------------------------

<#
.SYNOPSIS
Returns the push.php log lines written by the web server since the given time.
#>
function Get-PushLog([datetime]$Since) {
    $sinceText = $Since.ToUniversalTime().AddSeconds(-1).ToString('yyyy-MM-ddTHH:mm:ssZ')
    docker logs --since $sinceText $script:WebContainer 2>&1 |
        ForEach-Object { "$_" } |
        Where-Object { $_ -match 'status-light push: ' }
}

Export-ModuleMember -Function New-TestRun, Test-Case, Complete-TestRun,
    Assert-Equal, Assert-Match, Assert-True, Assert-TestEnvironment, Assert-Response,
    Get-AccessToken, Invoke-Api, Invoke-Push, Invoke-Sql, Reset-TestData, Get-PushLog,
    Get-DockerEnv, Get-AppConfig, Get-DbLogin
