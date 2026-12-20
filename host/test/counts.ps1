#Requires -Version 7.5
<#
.SYNOPSIS
Tests of the counts API endpoint, host/src/counts.php.

.DESCRIPTION
Runs against the local docker setup, which must be running.
Resets the tables to the state of host/sql/test-data.sql before and after the tests.
Checks the counts along a timeline of fixed times, along a sequence of real pushes,
and against the statuses view.php returns for the same times.
Prints each test and its result, and returns a result object for RUNALL.ps1.
#>

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

$run = New-TestRun 'counts'
Assert-TestEnvironment
Reset-TestData

# view.php's access token, to compare against view.php
$viewPhp = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\src\view.php') -Raw
$viewToken = [regex]::Match($viewPhp, "const VIEW_TOKEN = '([^']+)';").Groups[1].Value
if (-not $viewToken) { throw 'VIEW_TOKEN not found in view.php' }

$tokens = @{ 'test-server' = 'test-token-server'; 'test-backup' = 'test-token-backup'; 'test-sensor' = 'test-token-sensor' }

<#
Requests counts.php, asserts a 200 JSON response,
and returns the counts as compact string "c0,c1,c2,c3,c4|total".
#>
function Get-Counts([string]$Now) {
    $response = Invoke-Api -Path "counts.php$(if ($Now) { "?now=$([uri]::EscapeDataString($Now))" })" -Method Get
    Assert-Equal 200 ([int]$response.StatusCode) 'HTTP status'
    $counts = $response.Content | ConvertFrom-Json -AsHashtable
    "$(($counts['0'], $counts['1'], $counts['2'], $counts['3'], $counts['4']) -join ',')|$($counts['total'])"
}

<#
Returns the counts computed from view.php's statuses for the same time, as "c0,c1,c2,c3,c4|total".
#>
function Get-CountsFromView([string]$Now) {
    $response = Invoke-Api -Path "view.php?limit=1000&now=$([uri]::EscapeDataString($Now))" -Method Get `
        -Headers @{ 'X-Status-Light-Token' = $viewToken }
    Assert-Equal 200 ([int]$response.StatusCode) 'view.php HTTP status'
    $view = $response.Content | ConvertFrom-Json -DateKind String
    Assert-Equal $null $view.next 'view.php next, all signals on one page'
    $statuses = @($view.signals.status)
    "$((0..4 | ForEach-Object { $s = $_; @($statuses | Where-Object { $_ -eq $s }).Count }) -join ',')|$($statuses.Count)"
}

<#
Sets the signal's last event and timeouts; $null values become NULL.
#>
function Set-Signal([string]$Slug, $LastStatus = 2, $LastEventAt = $null,
                    $Timeout1 = $null, $Status1 = $null, $Timeout2 = $null, $Status2 = $null) {
    $values = foreach ($value in $LastEventAt, $Timeout1, $Status1, $Timeout2, $Status2) {
        if ($null -eq $value) { 'NULL' } elseif ($value -is [string]) { "'$value'" } else { $value }
    }
    Invoke-Sql "UPDATE {prefix}signals SET last_status = $LastStatus, last_event_at = $($values[0]),
                timeout1_s = $($values[1]), timeout1_status = $($values[2]),
                timeout2_s = $($values[3]), timeout2_status = $($values[4])
                WHERE slug = '$Slug'" | Out-Null
}

function Invoke-SignalPush([string]$Slug, [int]$Status, [string]$Token = $tokens[$Slug]) {
    Invoke-Push @{ signal = $Slug; token = $Token; status = $Status }
}

<#
Returns the current time plus the given seconds, in the format of the "now" parameter.
#>
function Get-NowPlus([double]$Seconds) {
    [datetimeoffset]::UtcNow.AddSeconds($Seconds).ToString("yyyy-MM-ddTHH:mm:ss.fff'Z'")
}

# --- response format -----------------------------------------------------------

Test-Case $run 'returns a JSON object with 0 to 4 and total' {
    $response = Invoke-Api -Path 'counts.php' -Method Get
    Assert-Equal 200 ([int]$response.StatusCode) 'HTTP status'
    Assert-Equal 'application/json; charset=utf-8' "$($response.Headers['Content-Type'])" 'Content-Type'
    Assert-Match '^\{"0":\d+,"1":\d+,"2":\d+,"3":\d+,"4":\d+,"total":\d+\}$' $response.Content 'body'
}

Test-Case $run 'response must not be cached' {
    Assert-Equal 'no-store' "$((Invoke-Api -Path 'counts.php' -Method Get).Headers['Cache-Control'])" 'Cache-Control'
}

Test-Case $run 'no access token needed, and a token header is ignored' {
    $without = Get-Counts
    $response = Invoke-Api -Path 'counts.php' -Method Get -Headers @{ 'X-Status-Light-Token' = 'anything' }
    Assert-Equal 200 ([int]$response.StatusCode) 'HTTP status with token header'
    Assert-Equal $without (Get-Counts) 'counts'
}

Test-Case $run 'test data counts: 2 yellow, 1 green' {
    Assert-Equal '0,0,1,2,0|3' (Get-Counts) 'counts'
}

# --- timeline with fixed times -------------------------------------------------------
#   test-server: green at 12:00, yellow after 1 h (13:00), red after 2 h (14:00)
#   test-backup: green at 12:10, grey after 30 min (12:40)
#   test-sensor: never pushed (black)

Test-Case $run 'timeline: counts change as timeouts expire' {
    Set-Signal 'test-server' -LastStatus 2 -LastEventAt '2026-06-01 12:00:00.000' -Timeout1 3600 -Status1 3 -Timeout2 7200 -Status2 4
    Set-Signal 'test-backup' -LastStatus 2 -LastEventAt '2026-06-01 12:10:00.000' -Timeout1 1800 -Status1 1
    Set-Signal 'test-sensor' -LastStatus 0 -Timeout1 60 -Status1 4
    $timeline = [ordered]@{
        '2026-06-01T12:20:00Z'     = '1,0,2,0,0|3'   # both green
        '2026-06-01T12:39:59.999Z' = '1,0,2,0,0|3'   # 1 ms before backup turns grey
        '2026-06-01T12:40:00Z'     = '1,1,1,0,0|3'   # backup grey
        '2026-06-01T13:00:00Z'     = '1,1,0,1,0|3'   # server yellow
        '2026-06-01T13:59:59Z'     = '1,1,0,1,0|3'
        '2026-06-01T14:00:00Z'     = '1,1,0,0,1|3'   # server red
        '2030-01-01T00:00:00Z'     = '1,1,0,0,1|3'   # stays so
        '2026-06-01T14:30:00+02:00' = '1,0,2,0,0|3'  # 12:30 UTC: both still green
    }
    foreach ($entry in $timeline.GetEnumerator()) {
        Assert-Equal $entry.Value (Get-Counts $entry.Key) "counts at $($entry.Key)"
    }
}

Test-Case $run 'timeline: now before the last events uses the last status' {
    Assert-Equal '1,0,2,0,0|3' (Get-Counts '2026-01-01T00:00:00Z') 'counts'
}

# --- sequence of real pushes ----------------------------------------------------------

Test-Case $run 'pushes: counts follow each new event' {
    foreach ($slug in $tokens.Keys) { Set-Signal $slug -LastStatus 0 }
    Assert-Equal '3,0,0,0,0|3' (Get-Counts) 'counts, nothing pushed'
    $steps = @(
        @('test-sensor', 3, '2,0,0,1,0|3'),
        @('test-server', 2, '1,0,1,1,0|3'),
        @('test-backup', 4, '0,0,1,1,1|3'),
        @('test-sensor', 2, '0,0,2,0,1|3'),   # newest event replaces the previous one
        @('test-backup', 2, '0,0,3,0,0|3'),
        @('test-server', 1, '0,1,2,0,0|3')
    )
    foreach ($step in $steps) {
        Assert-Response (Invoke-SignalPush $step[0] $step[1]) 204
        Assert-Equal $step[2] (Get-Counts) "counts after pushing $($step[1]) to $($step[0])"
    }
}

Test-Case $run 'pushes: rejected pushes do not change counts' {
    $before = Get-Counts
    Assert-Response (Invoke-SignalPush 'test-sensor' 4 -Token 'wrong-token') 403
    Assert-Response (Invoke-Push @{ signal = 'test-sensor'; token = 'test-token-sensor'; status = 7 }) 400
    Assert-Equal $before (Get-Counts) 'counts'
}

Test-Case $run 'pushes: timeouts expire after the push and restart with the next push' {
    foreach ($slug in $tokens.Keys) { Set-Signal $slug -LastStatus 0 }
    Invoke-Sql "UPDATE {prefix}signals SET timeout1_s = 60, timeout1_status = 3, timeout2_s = 120, timeout2_status = 4
                WHERE slug = 'test-server'" | Out-Null
    Assert-Response (Invoke-SignalPush 'test-server' 2) 204
    Assert-Equal '2,0,1,0,0|3' (Get-Counts) 'counts right after the push'
    Assert-Equal '2,0,1,0,0|3' (Get-Counts (Get-NowPlus 30)) 'counts after 30 s'
    Assert-Equal '2,0,0,1,0|3' (Get-Counts (Get-NowPlus 90)) 'counts after 90 s'
    Assert-Equal '2,0,0,0,1|3' (Get-Counts (Get-NowPlus 150)) 'counts after 150 s'
    Assert-Response (Invoke-SignalPush 'test-server' 2) 204
    Assert-Equal '2,0,1,0,0|3' (Get-Counts (Get-NowPlus 30)) 'counts 30 s after the next push'
}

# --- enabled signals ------------------------------------------------------------------

Test-Case $run 'disabled signals are not counted' {
    Reset-TestData
    Invoke-Sql "UPDATE {prefix}signals SET enabled = 0 WHERE slug = 'test-sensor'" | Out-Null
    Assert-Equal '0,0,1,1,0|2' (Get-Counts) 'counts'
}

Test-Case $run 'no enabled signals: all counts 0' {
    Invoke-Sql "UPDATE {prefix}signals SET enabled = 0" | Out-Null
    Assert-Equal '0,0,0,0,0|0' (Get-Counts) 'counts'
    Invoke-Sql "UPDATE {prefix}signals SET enabled = 1" | Out-Null
}

# --- consistency with view.php ------------------------------------------------------------

Test-Case $run 'counts match view.php for 60 signals over time' {
    Reset-TestData
    # 60 signals with all combinations of last status, last event time and timeouts
    $sql = foreach ($i in 1..60) {
        $lastStatus = $i % 5
        $lastEvent = if ($i % 7 -eq 0) { 'NULL' } else { "'2026-06-01 12:00:00.000' + INTERVAL $($i * 5) MINUTE" }
        $t1 = if ($i % 3 -eq 0) { 'NULL, NULL' } else { "$(1800 * ($i % 4 + 1)), $(($i + 1) % 5)" }
        $t2 = if ($i % 3 -ne 1) { 'NULL, NULL' } else { "$(1800 * ($i % 4 + 1) + 3600), $(($i + 3) % 5)" }
        "INSERT INTO {prefix}signals (slug, name, push_token_hash, last_status, last_event_at,
            timeout1_s, timeout1_status, timeout2_s, timeout2_status, enabled)
         VALUES ('bulk-$i', 'bulk $i', SHA2('x', 256), $lastStatus, $lastEvent, $t1, $t2, $([int]($i % 11 -ne 0)));"
    }
    Invoke-Sql ($sql -join "`n") | Out-Null
    foreach ($hour in 0, 1, 2, 3, 5, 8, 12, 24, 48) {
        $now = ([datetimeoffset]'2026-06-01T12:00:00Z').AddHours($hour).ToString("yyyy-MM-ddTHH:mm:ss'Z'")
        Assert-Equal (Get-CountsFromView $now) (Get-Counts $now) "counts at $now"
    }
    $total = [int](Invoke-Sql 'SELECT COUNT(*) FROM {prefix}signals WHERE enabled = 1')
    Assert-Match "\|$total$" (Get-Counts) 'total'
}

Test-Case $run 'counts add up to total' {
    $counts, $total = (Get-Counts '2026-06-02T00:00:00Z') -split '\|'
    Assert-Equal $total ((($counts -split ',') | Measure-Object -Sum).Sum) 'sum of counts'
}

# --- invalid requests ------------------------------------------------------------------

$invalid400 = [ordered]@{
    'now without time zone' = 'now=2026-12-24T18:00:00'
    'now February 30'       = 'now=2026-02-30T00:00:00Z'
    'now as words'          = 'now=tomorrow'
    'now as array'          = 'now[]=2026-12-24T18:00:00Z'
}

foreach ($case in $invalid400.GetEnumerator()) {
    Test-Case $run "$($case.Key) is rejected with 400" {
        Assert-Response (Invoke-Api -Path "counts.php?$($case.Value)" -Method Get) 400
    }
}

Test-Case $run 'POST is rejected with 405 and Allow: GET' {
    $response = Invoke-Api -Path 'counts.php' -Method Post -Body @{ now = '2026-12-24T18:00:00Z' }
    Assert-Response $response 405
    Assert-Equal 'GET' "$($response.Headers['Allow'])" 'Allow header'
}

Test-Case $run 'invalid now is logged' {
    $start = Get-Date
    Assert-Response (Invoke-Api -Path 'counts.php?now=marker-5678' -Method Get) 400
    Start-Sleep -Milliseconds 500
    $log = docker logs --since $start.ToUniversalTime().AddSeconds(-1).ToString('yyyy-MM-ddTHH:mm:ssZ') sgr-statuslight-httpd 2>&1 |
        ForEach-Object { "$_" } | Where-Object { $_ -match 'status-light counts: ' }
    Assert-True ($log -match '\[400\] invalid parameter "now" "marker-5678"') "log entry missing, log: $log"
}

Reset-TestData
Complete-TestRun $run
