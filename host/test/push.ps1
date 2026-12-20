#Requires -Version 7
<#
.SYNOPSIS
Tests of the push API endpoint, host/src/push.php.

.DESCRIPTION
Runs against the local docker setup, which must be running.
Resets the tables to the state of host/sql/test-data.sql before and after the tests.
Prints each test and its result, and returns a result object for RUNALL.ps1.
#>

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

$run = New-TestRun 'push'
Assert-TestEnvironment
Reset-TestData

$server = @{ signal = 'test-server'; token = 'test-token-server' }

function New-Body([hashtable]$Fields) {
    $body = $server.Clone()
    foreach ($key in $Fields.Keys) { $body[$key] = $Fields[$key] }
    $body
}

function Get-EventCount {
    [int](Invoke-Sql 'SELECT COUNT(*) FROM {prefix}events')
}

function Get-LastEvent {
    # status, message as hex (exact bytes), signal slug
    Invoke-Sql "SELECT e.status, IFNULL(HEX(e.message), 'NULL'), s.slug FROM {prefix}events e
                JOIN {prefix}signals s ON s.id = e.signal_id ORDER BY e.id DESC LIMIT 1"
}

function ConvertTo-Hex([string]$Text) {
    [Convert]::ToHexString([System.Text.Encoding]::UTF8.GetBytes($Text))
}

# --- valid pushes -------------------------------------------------------------

Test-Case $run 'valid push returns 204 without body' {
    Assert-Response (Invoke-Push (New-Body @{ status = 2 })) 204
}

Test-Case $run 'valid push stores the event' {
    Assert-Response (Invoke-Push (New-Body @{ status = 3; message = 'Disk almost full' })) 204
    Assert-Equal "3`t$(ConvertTo-Hex 'Disk almost full')`ttest-server" (Get-LastEvent) 'last event'
}

Test-Case $run 'valid push updates the signal' {
    Assert-Response (Invoke-Push (New-Body @{ status = 4 })) 204
    $row = Invoke-Sql "SELECT last_status, TIMESTAMPDIFF(SECOND, last_event_at, UTC_TIMESTAMP(3)) FROM {prefix}signals WHERE slug = 'test-server'"
    $status, $age = $row -split "`t"
    Assert-Equal 4 $status 'last_status'
    Assert-True ([int]$age -ge 0 -and [int]$age -le 10) "last_event_at should be now (UTC), but is $age seconds old"
}

Test-Case $run 'all status values 0 to 4 are accepted' {
    foreach ($status in 0..4) {
        Assert-Response (Invoke-Push (New-Body @{ status = $status })) 204
        Assert-Match "^$status`t" (Get-LastEvent) "last event for status $status"
    }
}

Test-Case $run 'UTF-8 message is stored exactly' {
    $message = "Temperatur zu hoch: 41$([char]0xB0)C $([char]0x26A0) $([char]::ConvertFromUtf32(0x1F525))"
    Assert-Response (Invoke-Push (New-Body @{ status = 3; message = $message })) 204
    Assert-Equal "3`t$(ConvertTo-Hex $message)`ttest-server" (Get-LastEvent) 'last event'
}

Test-Case $run 'empty message is stored as NULL' {
    Assert-Response (Invoke-Push (New-Body @{ status = 2; message = '' })) 204
    Assert-Equal "2`tNULL`ttest-server" (Get-LastEvent) 'last event'
}

Test-Case $run 'message of 1024 characters is accepted' {
    $message = [string][char]0xE4 * 1024   # 'ä', 2 bytes each in UTF-8
    Assert-Response (Invoke-Push (New-Body @{ status = 2; message = $message })) 204
    Assert-Equal "2`t$(ConvertTo-Hex $message)`ttest-server" (Get-LastEvent) 'last event'
}

Test-Case $run 'multipart/form-data is accepted' {
    Assert-Response (Invoke-Push -Form (New-Body @{ status = 1; message = 'multipart' })) 204
    Assert-Equal "1`t$(ConvertTo-Hex 'multipart')`ttest-server" (Get-LastEvent) 'last event'
}

Test-Case $run 'push to a disabled signal is accepted' {
    Invoke-Sql "UPDATE {prefix}signals SET enabled = 0 WHERE slug = 'test-sensor'" | Out-Null
    try {
        Assert-Response (Invoke-Push @{ signal = 'test-sensor'; token = 'test-token-sensor'; status = 2 }) 204
    } finally {
        Invoke-Sql "UPDATE {prefix}signals SET enabled = 1 WHERE slug = 'test-sensor'" | Out-Null
    }
}

# --- rejected requests --------------------------------------------------------

Test-Case $run 'GET is rejected with 405 and Allow: POST' {
    $response = Invoke-Api -Path 'push.php?signal=test-server&token=test-token-server&status=2' -Method Get
    Assert-Response $response 405
    Assert-Equal 'POST' "$($response.Headers['Allow'])" 'Allow header'
}

Test-Case $run 'PUT is rejected with 405' {
    Assert-Response (Invoke-Api -Path 'push.php' -Method Put -Body (New-Body @{ status = 2 })) 405
}

$invalid400 = [ordered]@{
    'missing signal'           = @{ token = 'test-token-server'; status = 2 }
    'empty signal'             = @{ signal = ''; token = 'test-token-server'; status = 2 }
    'missing token'            = @{ signal = 'test-server'; status = 2 }
    'empty token'              = @{ signal = 'test-server'; token = ''; status = 2 }
    'missing status'           = $server
    'empty status'             = New-Body @{ status = '' }
    'status 5'                 = New-Body @{ status = 5 }
    'status -1'                = New-Body @{ status = -1 }
    'status 22'                = New-Body @{ status = 22 }
    'status 2.0'               = New-Body @{ status = '2.0' }
    'status " 2"'              = New-Body @{ status = ' 2' }
    'status "2\n"'             = New-Body @{ status = "2`n" }
    'status "green"'           = New-Body @{ status = 'green' }
    'message of 1025 characters' = New-Body @{ status = 2; message = [string][char]0xE4 * 1025 }
    'signal slug of 65 characters' = @{ signal = 'x' * 65; token = 'x'; status = 2 }
    'status as array'          = 'signal=test-server&token=test-token-server&status[]=2'
    'message as array'         = 'signal=test-server&token=test-token-server&status=2&message[]=x'
    'message not valid UTF-8'  = 'signal=test-server&token=test-token-server&status=2&message=%FF%FE'
    'signal not valid UTF-8'   = 'signal=%FF%FE&token=x&status=2'
}

$invalid403 = [ordered]@{
    'unknown signal'             = @{ signal = 'no-such-signal'; token = 'test-token-server'; status = 2 }
    'wrong token'                = New-Body @{ token = 'wrong-token'; status = 2 }
    'token of another signal'    = New-Body @{ token = 'test-token-sensor'; status = 2 }
    'token in different case'    = New-Body @{ token = 'TEST-TOKEN-SERVER'; status = 2 }
}

$eventsBefore = Get-EventCount

foreach ($case in $invalid400.GetEnumerator()) {
    Test-Case $run "$($case.Key) is rejected with 400" {
        Assert-Response (Invoke-Push $case.Value) 400
    }
}

foreach ($case in $invalid403.GetEnumerator()) {
    Test-Case $run "$($case.Key) is rejected with 403" {
        Assert-Response (Invoke-Push $case.Value) 403
    }
}

Test-Case $run 'rejected requests store no events' {
    Assert-Equal $eventsBefore (Get-EventCount) 'number of events'
}

# --- logging ------------------------------------------------------------------

Test-Case $run 'wrong token is logged, without the token' {
    $start = Get-Date
    $token = "secret-$([guid]::NewGuid().ToString('N'))"
    Assert-Response (Invoke-Push (New-Body @{ token = $token; status = 2 })) 403
    Start-Sleep -Milliseconds 500
    $log = Get-PushLog $start
    Assert-True ($log -match '\[403\] wrong token for signal "test-server"') "log entry missing, log: $log"
    Assert-True (-not ($log -match $token)) 'the token was written to the log'
}

Test-Case $run 'invalid status is logged with the value' {
    $start = Get-Date
    Assert-Response (Invoke-Push (New-Body @{ status = 'status-marker-7' })) 400
    Start-Sleep -Milliseconds 500
    $log = Get-PushLog $start
    Assert-True ($log -match '\[400\] invalid status "status-marker-7" for signal "test-server"') "log entry missing, log: $log"
}

Test-Case $run 'line breaks in client values cannot fake log lines' {
    $start = Get-Date
    $marker = "fake-$([guid]::NewGuid().ToString('N'))"
    Assert-Response (Invoke-Push @{ signal = "evil`nstatus-light push: $marker"; token = 'x'; status = 2 }) 403
    Start-Sleep -Milliseconds 500
    $lines = @(Get-PushLog $start | Where-Object { $_ -match $marker })
    Assert-Equal 1 $lines.Count 'log lines with the marker'
    # PHP escapes the line break as \n; Apache's error log escapes that backslash once more
    Assert-Match ('unknown signal "evil(\\)+nstatus-light push: ' + $marker + '"') $lines[0] 'log line'
}

# --- configuration is not served ---------------------------------------------

foreach ($path in 'inc/config.php', 'inc/config.example.php', 'inc/.htaccess') {
    Test-Case $run "$path is not served (403)" {
        Assert-Equal 403 ([int](Invoke-Api -Path $path -Method Get).StatusCode) 'HTTP status'
    }
}

Reset-TestData
Complete-TestRun $run
