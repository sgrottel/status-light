#Requires -Version 7
<#
.SYNOPSIS
Tests of the event retention: retention_s, max_events and min_events, applied by push.php.

.DESCRIPTION
Runs against the local docker setup, which must be running.
Resets the tables to the state of host/sql/test-data.sql before and after the tests.
Each test gives a signal a set of events with known ages, pushes one new event,
and checks which events are left.
Prints each test and its result, and returns a result object for RUNALL.ps1.
#>

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

$run = New-TestRun 'retention'
Assert-TestEnvironment
Reset-TestData

$tokens = @{ 'test-server' = 'test-token-server'; 'test-backup' = 'test-token-backup'; 'test-sensor' = 'test-token-sensor' }

<#
Sets the signal's retention settings; $null means no limit.
MinEvents defaults to 0, i.e. no guaranteed minimum, to test the limits on their own.
#>
function Set-Retention([string]$Slug, $RetentionSeconds, $MaxEvents, [int]$MinEvents = 0) {
    $retention = if ($null -eq $RetentionSeconds) { 'NULL' } else { [int]$RetentionSeconds }
    $max = if ($null -eq $MaxEvents) { 'NULL' } else { [int]$MaxEvents }
    Invoke-Sql "UPDATE {prefix}signals SET retention_s = $retention, max_events = $max, min_events = $MinEvents WHERE slug = '$Slug'" | Out-Null
}

<#
Replaces the signal's events. Each event is given as @(name, age in seconds); the name is stored as message.
#>
function Set-Events([string]$Slug, [object[]]$Events) {
    $sql = "DELETE e FROM {prefix}events e JOIN {prefix}signals s ON s.id = e.signal_id WHERE s.slug = '$Slug';"
    foreach ($event in $Events) {
        $sql += "`nINSERT INTO {prefix}events (signal_id, status, message, received_at)
                 SELECT id, 2, '$($event[0])', UTC_TIMESTAMP(3) - INTERVAL $($event[1]) SECOND
                 FROM {prefix}signals WHERE slug = '$Slug';"
    }
    Invoke-Sql $sql | Out-Null
}

<#
Returns the names of the signal's events, oldest first, comma separated.
#>
function Get-EventNames([string]$Slug) {
    (Invoke-Sql "SELECT e.message FROM {prefix}events e JOIN {prefix}signals s ON s.id = e.signal_id
                 WHERE s.slug = '$Slug' ORDER BY e.received_at, e.id") -join ','
}

function Invoke-SignalPush([string]$Slug, [string]$Token = $tokens[$Slug], $Status = 2) {
    Invoke-Push @{ signal = $Slug; token = $Token; status = $Status; message = 'new' }
}

# --- schema defaults ----------------------------------------------------------

Test-Case $run 'new signals default to 4 weeks, max 1000 and min 10 events' {
    Invoke-Sql "INSERT INTO {prefix}signals (slug, name, push_token_hash) VALUES ('test-defaults', 'Defaults', SHA2('x', 256))" | Out-Null
    try {
        $row = Invoke-Sql "SELECT retention_s, max_events, min_events FROM {prefix}signals WHERE slug = 'test-defaults'"
        Assert-Equal "2419200`t1000`t10" $row 'retention_s, max_events, min_events'
    } finally {
        Invoke-Sql "DELETE FROM {prefix}signals WHERE slug = 'test-defaults'" | Out-Null
    }
}

# --- limits --------------------------------------------------------------------

Test-Case $run 'retention_s deletes events older than the limit' {
    Set-Retention 'test-server' 3600 $null
    Set-Events 'test-server' @(@('2h', 7200), @('62min', 3700), @('58min', 3500), @('1min', 60))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal '58min,1min,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'max_events keeps only the newest events' {
    Set-Retention 'test-server' $null 3
    Set-Events 'test-server' @(@('e1', 500), @('e2', 400), @('e3', 300), @('e4', 200), @('e5', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e4,e5,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'max_events 1 keeps only the new event' {
    Set-Retention 'test-server' $null 1
    Set-Events 'test-server' @(@('e1', 200), @('e2', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'both limits: the stricter max_events applies' {
    Set-Retention 'test-server' 3600 2
    Set-Events 'test-server' @(@('old', 7200), @('e1', 300), @('e2', 200), @('e3', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e3,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'both limits: the stricter retention_s applies' {
    Set-Retention 'test-server' 3600 10
    Set-Events 'test-server' @(@('old1', 7200), @('old2', 5000), @('e1', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e1,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'no limits keep all events' {
    Set-Retention 'test-server' $null $null
    Set-Events 'test-server' @(@('1year', 31536000), @('2h', 7200))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal '1year,2h,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'events within both limits are not deleted' {
    Set-Retention 'test-server' 3600 10
    Set-Events 'test-server' @(@('e1', 300), @('e2', 200), @('e3', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e1,e2,e3,new' (Get-EventNames 'test-server') 'remaining events'
}

# --- guaranteed minimum --------------------------------------------------------------

Test-Case $run 'min_events keeps the newest events although they are too old' {
    Set-Retention 'test-server' 3600 $null 3
    Set-Events 'test-server' @(@('5h', 18000), @('4h', 14400), @('3h', 10800), @('2h', 7200))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal '3h,2h,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'min_events does not limit events within retention_s' {
    Set-Retention 'test-server' 3600 $null 2
    Set-Events 'test-server' @(@('2h', 7200), @('e1', 300), @('e2', 200), @('e3', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e1,e2,e3,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'min_events has priority over a smaller max_events' {
    Set-Retention 'test-server' $null 2 4
    Set-Events 'test-server' @(@('e1', 500), @('e2', 400), @('e3', 300), @('e4', 200), @('e5', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e3,e4,e5,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'min_events has priority over both limits together' {
    Set-Retention 'test-server' 3600 1 3
    Set-Events 'test-server' @(@('4h', 14400), @('3h', 10800), @('2h', 7200))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal '3h,2h,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'all three: old events go down to min_events, max_events still applies' {
    Set-Retention 'test-server' 3600 4 2
    Set-Events 'test-server' @(@('2h', 7200), @('e1', 500), @('e2', 400), @('e3', 300), @('e4', 200))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e2,e3,e4,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'fewer events than min_events are all kept' {
    Set-Retention 'test-server' 3600 1 10
    Set-Events 'test-server' @(@('1year', 31536000), @('2h', 7200))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal '1year,2h,new' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'default settings keep the newest 10 events, even if all are expired' {
    Invoke-Sql "UPDATE {prefix}signals SET retention_s = DEFAULT, max_events = DEFAULT, min_events = DEFAULT WHERE slug = 'test-server'" | Out-Null
    # 12 events, 41 to 30 days old
    Set-Events 'test-server' @(1..12 | ForEach-Object { , @("e$_", ((42 - $_) * 86400)) })
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'e4,e5,e6,e7,e8,e9,e10,e11,e12,new' (Get-EventNames 'test-server') 'remaining events'
}

# --- scope -------------------------------------------------------------------------

Test-Case $run 'only the pushing signal is cleaned up' {
    Set-Retention 'test-server' 3600 1
    Set-Retention 'test-backup' 3600 1
    Set-Events 'test-server' @(, @('s1', 100))
    Set-Events 'test-backup' @(@('old', 7200), @('b1', 200), @('b2', 100))
    Assert-Response (Invoke-SignalPush 'test-server') 204
    Assert-Equal 'new' (Get-EventNames 'test-server') 'remaining events of test-server'
    Assert-Equal 'old,b1,b2' (Get-EventNames 'test-backup') 'remaining events of test-backup'
}

Test-Case $run 'rejected pushes do not clean up' {
    Set-Retention 'test-server' 3600 1
    Set-Events 'test-server' @(@('old', 7200), @('e1', 200), @('e2', 100))
    Assert-Response (Invoke-SignalPush 'test-server' -Token 'wrong-token') 403
    Assert-Response (Invoke-SignalPush 'test-server' -Status 9) 400
    Assert-Equal 'old,e1,e2' (Get-EventNames 'test-server') 'remaining events'
}

Test-Case $run 'signal state is updated after cleanup' {
    Set-Retention 'test-server' $null 1
    Set-Events 'test-server' @(, @('e1', 100))
    Assert-Response (Invoke-SignalPush 'test-server' -Status 4) 204
    Assert-Equal 4 (Invoke-Sql "SELECT last_status FROM {prefix}signals WHERE slug = 'test-server'") 'last_status'
}

Reset-TestData
Complete-TestRun $run
