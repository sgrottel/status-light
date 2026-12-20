#Requires -Version 7.5
<#
.SYNOPSIS
Tests of the view API endpoint, host/src/view.php.

.DESCRIPTION
Runs against the local docker setup, which must be running.
Resets the tables to the state of host/sql/test-data.sql before and after the tests.
Most tests set fixed event times in the database and pass a fixed "now", so the results do not
depend on the current time.
Prints each test and its result, and returns a result object for RUNALL.ps1.
#>

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

$run = New-TestRun 'view'
Assert-TestEnvironment
Reset-TestData

# Fixed reference time of the last event in most tests
$lastEvent = '2026-06-01 12:00:00.123'
$lastEventIso = '2026-06-01T12:00:00.123Z'

# The access token, as hard coded in view.php
$viewPhp = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\src\view.php') -Raw
$viewToken = [regex]::Match($viewPhp, "const VIEW_TOKEN = '([^']+)';").Groups[1].Value
if (-not $viewToken) { throw 'VIEW_TOKEN not found in view.php' }

<#
Sends a GET request to view.php with the given query string.
Sends the access token, unless other headers are given.
#>
function Invoke-View([string]$Query = '', [hashtable]$Headers = @{ 'X-Status-Light-Token' = $viewToken }) {
    Invoke-Api -Path "view.php$(if ($Query) { "?$Query" })" -Method Get -Headers $Headers
}

<#
Requests view.php, asserts a 200 JSON response, and returns the parsed JSON.
#>
function Get-View([string]$Query = '') {
    $response = Invoke-View $Query
    Assert-Equal 200 ([int]$response.StatusCode) 'HTTP status'
    Assert-Equal 'application/json; charset=utf-8' "$($response.Headers['Content-Type'])" 'Content-Type'
    # -DateKind String: keep time values as the exact strings sent
    $response.Content | ConvertFrom-Json -DateKind String
}

<#
Returns the signal with the given slug from a view.php response.
#>
function Get-ViewSignal($View, [string]$Slug) {
    $signal = @($View.signals | Where-Object slug -eq $Slug)
    Assert-Equal 1 $signal.Count "number of signals with slug $Slug"
    $signal[0]
}

<#
Sets the signal's last event and timeouts; $null values become NULL.
#>
function Set-Signal([string]$Slug, $LastStatus = 2, $LastEventAt = $lastEvent,
                    $Timeout1 = $null, $Status1 = $null, $Timeout2 = $null, $Status2 = $null) {
    $values = foreach ($value in $LastEventAt, $Timeout1, $Status1, $Timeout2, $Status2) {
        if ($null -eq $value) { 'NULL' } elseif ($value -is [string]) { "'$value'" } else { $value }
    }
    Invoke-Sql "UPDATE {prefix}signals SET last_status = $LastStatus, last_event_at = $($values[0]),
                timeout1_s = $($values[1]), timeout1_status = $($values[2]),
                timeout2_s = $($values[3]), timeout2_status = $($values[4])
                WHERE slug = '$Slug'" | Out-Null
}

<#
Asserts status and status_at of a signal, evaluated at the given time.
#>
function Assert-SignalAt([string]$Slug, [string]$Now, [int]$Status, $StatusAt) {
    $signal = Get-ViewSignal (Get-View "now=$Now") $Slug
    Assert-Equal $Status $signal.status 'status'
    Assert-Equal $StatusAt $signal.status_at 'status_at'
}

# --- response format -----------------------------------------------------------

Test-Case $run 'returns JSON with now, signals and next' {
    $view = Get-View
    Assert-Equal 'now,signals,next' (($view.PSObject.Properties.Name) -join ',') 'top-level fields'
    Assert-Equal 3 @($view.signals).Count 'number of signals'
    Assert-Equal $null $view.next 'next'
}

Test-Case $run 'signals have slug, name, status, status_at' {
    $signal = Get-ViewSignal (Get-View) 'test-backup'
    Assert-Equal 'slug,name,status,status_at' (($signal.PSObject.Properties.Name) -join ',') 'signal fields'
    Assert-Equal 'Test Backup' $signal.name 'name'
}

Test-Case $run 'UTF-8 names are returned exactly' {
    $name = "Temperatur K$([char]0xFC)hlraum $([char]0x2744)"
    Invoke-Sql "UPDATE {prefix}signals SET name = '$name' WHERE slug = 'test-sensor'" | Out-Null
    Assert-Equal $name (Get-ViewSignal (Get-View) 'test-sensor').name 'name'
}

Test-Case $run 'signals are ordered by slug' {
    Assert-Equal 'test-backup,test-sensor,test-server' ((Get-View).signals.slug -join ',') 'slugs'
}

Test-Case $run 'disabled signals are not returned' {
    Invoke-Sql "UPDATE {prefix}signals SET enabled = 0 WHERE slug = 'test-sensor'" | Out-Null
    try {
        Assert-Equal 'test-backup,test-server' ((Get-View).signals.slug -join ',') 'slugs'
    } finally {
        Invoke-Sql "UPDATE {prefix}signals SET enabled = 1 WHERE slug = 'test-sensor'" | Out-Null
    }
}

# --- now --------------------------------------------------------------------------

Test-Case $run 'now defaults to the current time' {
    $now = [datetimeoffset]::Parse((Get-View).now)
    $diff = [math]::Abs(([datetimeoffset]::UtcNow - $now).TotalSeconds)
    Assert-True ($diff -lt 10) "now is $diff seconds off the current time"
}

Test-Case $run 'now parameter is returned in UTC' {
    Assert-Equal '2026-12-24T18:00:00.000Z' (Get-View 'now=2026-12-24T18:00:00Z').now 'now'
    Assert-Equal '2026-12-24T17:00:00.250Z' (Get-View 'now=2026-12-24T19:00:00.25%2B02:00').now 'now with offset'
    Assert-Equal '2026-12-24T20:30:00.000Z' (Get-View 'now=2026-12-24T18:00:00-02:30').now 'now with negative offset'
}

# --- status evaluation ---------------------------------------------------------

Test-Case $run 'never pushed: status 0, status_at null' {
    Set-Signal 'test-server' -LastStatus 0 -LastEventAt $null -Timeout1 60 -Status1 3
    Assert-SignalAt 'test-server' '2026-06-01T12:00:00Z' 0 $null
}

Test-Case $run 'before timeout1: last status at last event' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 3600 -Status1 3 -Timeout2 7200 -Status2 4
    Assert-SignalAt 'test-server' '2026-06-01T12:59:59Z' 2 $lastEventIso
}

Test-Case $run 'exactly at timeout1: timeout1 status' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 3600 -Status1 3 -Timeout2 7200 -Status2 4
    Assert-SignalAt 'test-server' '2026-06-01T13:00:00.123Z' 3 '2026-06-01T13:00:00.123Z'
}

Test-Case $run '1 ms before timeout1: still last status' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 3600 -Status1 3 -Timeout2 7200 -Status2 4
    Assert-SignalAt 'test-server' '2026-06-01T13:00:00.122Z' 2 $lastEventIso
}

Test-Case $run 'between timeouts: timeout1 status at timeout1' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 3600 -Status1 3 -Timeout2 7200 -Status2 4
    Assert-SignalAt 'test-server' '2026-06-01T13:30:00Z' 3 '2026-06-01T13:00:00.123Z'
}

Test-Case $run 'after timeout2: timeout2 status at timeout2' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 3600 -Status1 3 -Timeout2 7200 -Status2 4
    Assert-SignalAt 'test-server' '2026-06-02T00:00:00Z' 4 '2026-06-01T14:00:00.123Z'
}

Test-Case $run 'only timeout1 configured: timeout1 status forever' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 3600 -Status1 1
    Assert-SignalAt 'test-server' '2030-01-01T00:00:00Z' 1 '2026-06-01T13:00:00.123Z'
}

Test-Case $run 'no timeouts: last status forever' {
    Set-Signal 'test-server' -LastStatus 3
    Assert-SignalAt 'test-server' '2030-01-01T00:00:00Z' 3 $lastEventIso
}

Test-Case $run 'timeouts can switch to a better status' {
    Set-Signal 'test-server' -LastStatus 4 -Timeout1 86400 -Status1 1
    Assert-SignalAt 'test-server' '2026-06-03T00:00:00Z' 1 '2026-06-02T12:00:00.123Z'
}

Test-Case $run 'now before the last event: last status' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 3600 -Status1 3
    Assert-SignalAt 'test-server' '2026-01-01T00:00:00Z' 2 $lastEventIso
}

Test-Case $run 'timeouts of 2 months add up correctly' {
    Set-Signal 'test-server' -LastStatus 2 -Timeout1 (60 * 86400) -Status1 4
    Assert-SignalAt 'test-server' '2026-09-01T00:00:00Z' 4 '2026-07-31T12:00:00.123Z'
}

Test-Case $run 'a push is reflected immediately' {
    Reset-TestData
    Assert-Response (Invoke-Push @{ signal = 'test-backup'; token = 'test-token-backup'; status = 4 }) 204
    $signal = Get-ViewSignal (Get-View) 'test-backup'
    Assert-Equal 4 $signal.status 'status'
    $age = ([datetimeoffset]::UtcNow - [datetimeoffset]::Parse($signal.status_at)).TotalSeconds
    Assert-True ($age -ge -2 -and $age -lt 10) "status_at should be now, but is $age seconds ago"
}

# --- pagination -----------------------------------------------------------------

Reset-TestData
$extraSlugs = 'page-a', 'page-b', 'page-c', 'page-d', 'page-e'
Invoke-Sql (($extraSlugs | ForEach-Object {
    "INSERT INTO {prefix}signals (slug, name, push_token_hash) VALUES ('$_', '$_', SHA2('x', 256));"
}) -join "`n") | Out-Null
$allSlugs = 'page-a,page-b,page-c,page-d,page-e,test-backup,test-sensor,test-server'

<#
Reads all pages with the given limit; returns the slugs of all pages, pages separated by '|'.
#>
function Get-AllPages([int]$Limit, [scriptblock]$BetweenPages = {}) {
    $pages = @()
    $after = $null
    do {
        $view = Get-View "limit=$Limit$(if ($after) { "&after=$after" })"
        Assert-True (@($view.signals).Count -le $Limit) "page has more than $Limit signals"
        $pages += ($view.signals.slug -join ',')
        $after = $view.next
        & $BetweenPages
        Assert-True ($pages.Count -le 20) 'too many pages, next never null?'
    } while ($after)
    $pages -join '|'
}

Test-Case $run 'default limit returns all 8 signals on one page' {
    $view = Get-View
    Assert-Equal $allSlugs ($view.signals.slug -join ',') 'slugs'
    Assert-Equal $null $view.next 'next'
}

Test-Case $run 'limit 3 returns pages of 3' {
    Assert-Equal 'page-a,page-b,page-c|page-d,page-e,test-backup|test-sensor,test-server' (Get-AllPages 3) 'pages'
}

Test-Case $run 'limit 1 returns one signal per page' {
    Assert-Equal ($allSlugs -replace ',', '|') (Get-AllPages 1) 'pages'
}

Test-Case $run 'next is the last slug of the page, null on the last page' {
    Assert-Equal 'page-b' (Get-View 'limit=2').next 'next of first page'
    Assert-Equal $null (Get-View 'limit=2&after=test-backup').next 'next of last page'
}

Test-Case $run 'exactly filled last page has next null' {
    Assert-Equal $null (Get-View 'limit=8').next 'next'
    Assert-Equal 'test-sensor' (Get-View 'limit=7').next 'next with one more signal'
}

Test-Case $run 'after a slug that does not exist continues at the next one' {
    Assert-Equal 'page-d,page-e' ((Get-View 'limit=2&after=page-c-removed').signals.slug -join ',') 'slugs'
}

Test-Case $run 'after the last slug returns no signals' {
    $view = Get-View 'after=test-server'
    Assert-Equal 0 @($view.signals).Count 'number of signals'
    Assert-Equal $null $view.next 'next'
}

Test-Case $run 'signals added before the cursor do not shift pages' {
    $script:added = $false
    $pages = Get-AllPages 3 {
        if (-not $script:added) {
            Invoke-Sql "INSERT INTO {prefix}signals (slug, name, push_token_hash) VALUES ('page-0', 'page-0', SHA2('x', 256))" | Out-Null
            $script:added = $true
        }
    }
    Invoke-Sql "DELETE FROM {prefix}signals WHERE slug = 'page-0'" | Out-Null
    Assert-Equal 'page-a,page-b,page-c|page-d,page-e,test-backup|test-sensor,test-server' $pages 'pages'
}

Test-Case $run 'signals removed before the cursor do not shift pages' {
    $script:removed = $false
    $pages = Get-AllPages 3 {
        if (-not $script:removed) {
            Invoke-Sql "UPDATE {prefix}signals SET enabled = 0 WHERE slug IN ('page-a', 'page-b')" | Out-Null
            $script:removed = $true
        }
    }
    Invoke-Sql "UPDATE {prefix}signals SET enabled = 1 WHERE slug IN ('page-a', 'page-b')" | Out-Null
    Assert-Equal 'page-a,page-b,page-c|page-d,page-e,test-backup|test-sensor,test-server' $pages 'pages'
}

# --- access token ---------------------------------------------------------------

$invalid403 = [ordered]@{
    'missing token'                 = @{}
    'empty token'                   = @{ 'X-Status-Light-Token' = '' }
    'wrong token'                   = @{ 'X-Status-Light-Token' = 'wrong-token' }
    'token in upper case'           = @{ 'X-Status-Light-Token' = $viewToken.ToUpperInvariant() }
    'token with extra character'    = @{ 'X-Status-Light-Token' = "$($viewToken)x" }
    'token missing last character'  = @{ 'X-Status-Light-Token' = $viewToken.Substring(0, $viewToken.Length - 1) }
    'token as Authorization Bearer' = @{ 'Authorization' = "Bearer $viewToken" }
    'token in another header'       = @{ 'X-Token' = $viewToken }
}

foreach ($case in $invalid403.GetEnumerator()) {
    Test-Case $run "$($case.Key) is rejected with 403" {
        Assert-Response (Invoke-View -Headers $case.Value) 403
    }
}

Test-Case $run 'token as query parameter is rejected with 403' {
    Assert-Response (Invoke-View "token=$viewToken" -Headers @{}) 403
}

Test-Case $run 'token is checked before parameters' {
    Assert-Response (Invoke-View 'limit=0' -Headers @{}) 403
}

Test-Case $run 'header name is case-insensitive' {
    Assert-Equal 200 ([int](Invoke-View -Headers @{ 'x-status-light-token' = $viewToken }).StatusCode) 'HTTP status'
}

Test-Case $run 'wrong token is logged, without the token' {
    $start = Get-Date
    $token = "secret-$([guid]::NewGuid().ToString('N'))"
    Assert-Response (Invoke-View -Headers @{ 'X-Status-Light-Token' = $token }) 403
    Start-Sleep -Milliseconds 500
    $log = docker logs --since $start.ToUniversalTime().AddSeconds(-1).ToString('yyyy-MM-ddTHH:mm:ssZ') sgr-statuslight-httpd 2>&1 |
        ForEach-Object { "$_" } | Where-Object { $_ -match 'status-light view: ' }
    Assert-True ($log -match '\[403\] wrong access token') "log entry missing, log: $log"
    Assert-True (-not ($log -match $token)) 'the token was written to the log'
}

# --- invalid requests ------------------------------------------------------------

$invalid400 = [ordered]@{
    'limit 0'                 = 'limit=0'
    'limit 1001'              = 'limit=1001'
    'limit -1'                = 'limit=-1'
    'limit 01'                = 'limit=01'
    'limit 2.5'               = 'limit=2.5'
    'limit abc'               = 'limit=abc'
    'limit as array'          = 'limit[]=2'
    'after as array'          = 'after[]=x'
    'after of 65 characters'  = "after=$('x' * 65)"
    'after not valid UTF-8'   = 'after=%FF%FE'
    'now without time zone'   = 'now=2026-12-24T18:00:00'
    'now without time'        = 'now=2026-12-24'
    'now with space'          = 'now=2026-12-24%2018:00:00Z'
    'now February 30'         = 'now=2026-02-30T00:00:00Z'
    'now hour 25'             = 'now=2026-12-24T25:00:00Z'
    'now as words'            = 'now=yesterday'
    'now as Unix time'        = 'now=1798128000'
    'now as array'            = 'now[]=2026-12-24T18:00:00Z'
}

foreach ($case in $invalid400.GetEnumerator()) {
    Test-Case $run "$($case.Key) is rejected with 400" {
        Assert-Response (Invoke-View $case.Value) 400
    }
}

Test-Case $run 'empty parameters are ignored' {
    Assert-Equal $allSlugs ((Get-View 'limit=&after=&now=').signals.slug -join ',') 'slugs'
}

Test-Case $run 'POST is rejected with 405 and Allow: GET' {
    $response = Invoke-Api -Path 'view.php' -Method Post -Body @{ limit = 2 }
    Assert-Response $response 405
    Assert-Equal 'GET' "$($response.Headers['Allow'])" 'Allow header'
}

Test-Case $run 'invalid parameter is logged' {
    $start = Get-Date
    Assert-Response (Invoke-View 'limit=marker-1234') 400
    Start-Sleep -Milliseconds 500
    $log = docker logs --since $start.ToUniversalTime().AddSeconds(-1).ToString('yyyy-MM-ddTHH:mm:ssZ') sgr-statuslight-httpd 2>&1 |
        ForEach-Object { "$_" } | Where-Object { $_ -match 'status-light view: ' }
    Assert-True ($log -match '\[400\] invalid limit "marker-1234"') "log entry missing, log: $log"
}

Reset-TestData
Complete-TestRun $run
