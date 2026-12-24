#Requires -Version 7.5
<#
.SYNOPSIS
Tests of the database logins: the read and write logins of host/src/inc/config.php
have only the rights they need, and each endpoint uses the right one.

.DESCRIPTION
Runs against the local docker setup, which must be running.
Some tests temporarily take rights away from a login with the database root login,
and restore them afterwards with docker/mysql-init/10-app-users.sh.
Resets the tables to the state of host/sql/test-data.sql before and after the tests.
Prints each test and its result, and returns a result object for RUNALL.ps1.
#>

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

$run = New-TestRun 'dbaccess'
Assert-TestEnvironment
Reset-TestData

$dockerEnv = Get-DockerEnv
$read = Get-DbLogin 'read'
$write = Get-DbLogin 'write'

$accessToken = Get-AccessToken

<#
Runs SQL with the given login; returns $null on success, or the error text.
#>
function Get-SqlError([string]$Sql, [string]$Login) {
    try {
        Invoke-Sql $Sql -Login $Login | Out-Null
        $null
    } catch {
        $_.Exception.Message
    }
}

<#
Asserts that the SQL is denied for the login by missing rights.
#>
function Assert-Denied([string]$Sql, [string]$Login) {
    $errorText = Get-SqlError $Sql $Login
    Assert-True ($null -ne $errorText) "'$Sql' should be denied for the $Login login, but worked"
    Assert-Match 'denied' $errorText "error of '$Sql'"
}

<#
Asserts that the SQL works for the login.
#>
function Assert-Allowed([string]$Sql, [string]$Login) {
    $errorText = Get-SqlError $Sql $Login
    Assert-True ($null -eq $errorText) "'$Sql' should work for the $Login login, but failed: $errorText"
}

<#
Runs SQL with the database root login.
#>
function Invoke-RootSql([string]$Sql) {
    $output = $Sql | docker exec -i sgr-statuslight-mysql mariadb -uroot "-p$($dockerEnv.MYSQL_ROOT_PASSWORD)" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "root SQL failed: $output" }
}

<#
Restores the rights of the read and write logins.
#>
function Restore-Rights {
    $output = docker exec sgr-statuslight-mysql sh /docker-entrypoint-initdb.d/10-app-users.sh 2>&1
    if ($LASTEXITCODE -ne 0) { throw "restoring rights failed: $output" }
}

function Get-ViewStatus { [int](Invoke-Api -Path 'view.php' -Method Get -Headers @{ 'X-Status-Light-Token' = $accessToken }).StatusCode }
function Get-VersionStatus { [int](Invoke-Api -Path 'version.php' -Method Get -Headers @{ 'X-Status-Light-Token' = $accessToken }).StatusCode }
function Get-CountsStatus { [int](Invoke-Api -Path 'counts.php' -Method Get).StatusCode }
function Get-PushStatus { [int](Invoke-Push @{ signal = 'test-server'; token = 'test-token-server'; status = 2 }).StatusCode }

# --- configuration -------------------------------------------------------------------

Test-Case $run 'config has separate read and write logins' {
    Assert-True ($read.User) 'no read login in config.php'
    Assert-True ($write.User) 'no write login in config.php'
    Assert-True ($read.User -ne $write.User) "read and write use the same login '$($read.User)'"
}

Test-Case $run 'config has no admin login' {
    $db = (Get-AppConfig).db
    Assert-True (-not $db.ContainsKey('user')) "config.php has a 'user' entry at db level"
    Assert-True ($read.User -ne $dockerEnv.MYSQL_USER) 'the read login is the admin login'
    Assert-True ($write.User -ne $dockerEnv.MYSQL_USER) 'the write login is the admin login'
}

# --- read login ----------------------------------------------------------------------

Test-Case $run 'read login can read all tables' {
    Assert-Allowed 'SELECT COUNT(*) FROM {prefix}signals' 'read'
    Assert-Allowed 'SELECT COUNT(*) FROM {prefix}events' 'read'
    Assert-Allowed 'SELECT COUNT(*) FROM {prefix}meta' 'read'
}

$readDenied = [ordered]@{
    'insert events'  = "INSERT INTO {prefix}events (signal_id, status, received_at) VALUES (1, 2, UTC_TIMESTAMP(3))"
    'update signals' = "UPDATE {prefix}signals SET last_status = 4 WHERE id = 1"
    'delete events'  = "DELETE FROM {prefix}events WHERE id = 1"
    'create a table' = "CREATE TABLE {prefix}evil (id INT)"
    'drop a table'   = "DROP TABLE {prefix}events"
    'alter a table'  = "ALTER TABLE {prefix}signals ADD COLUMN evil INT"
}
foreach ($case in $readDenied.GetEnumerator()) {
    Test-Case $run "read login cannot $($case.Key)" {
        Assert-Denied $case.Value 'read'
    }
}

# --- write login ---------------------------------------------------------------------

Test-Case $run 'write login can select, insert, update and delete' {
    Assert-Allowed "START TRANSACTION;
        SELECT COUNT(*) FROM {prefix}signals;
        INSERT INTO {prefix}events (signal_id, status, received_at) VALUES (1, 2, UTC_TIMESTAMP(3));
        UPDATE {prefix}signals SET last_status = 2 WHERE id = 1;
        DELETE FROM {prefix}events WHERE id = LAST_INSERT_ID();
        ROLLBACK;" 'write'
}

$writeDenied = [ordered]@{
    'create a table'    = "CREATE TABLE {prefix}evil (id INT)"
    'drop a table'      = "DROP TABLE {prefix}events"
    'alter a table'     = "ALTER TABLE {prefix}signals ADD COLUMN evil INT"
    'truncate a table'  = "TRUNCATE TABLE {prefix}events"
    'read the user list' = "SELECT User FROM mysql.user"
    'grant rights'      = "GRANT SELECT ON *.* TO '$($read.User)'@'%'"
}
foreach ($case in $writeDenied.GetEnumerator()) {
    Test-Case $run "write login cannot $($case.Key)" {
        Assert-Denied $case.Value 'write'
    }
}

# --- endpoints use the right login ------------------------------------------------------

$database = $write.Database

Test-Case $run 'all endpoints work with both logins' {
    Assert-Equal 200 (Get-ViewStatus) 'view.php'
    Assert-Equal 200 (Get-CountsStatus) 'counts.php'
    Assert-Equal 200 (Get-VersionStatus) 'version.php'
    Assert-Equal 204 (Get-PushStatus) 'push.php'
}

Test-Case $run 'without the read login, view, counts and version fail, push works' {
    try {
        Invoke-RootSql "REVOKE SELECT ON ``$database``.* FROM '$($read.User)'@'%'"
        Assert-Equal 500 (Get-ViewStatus) 'view.php'
        Assert-Equal 500 (Get-CountsStatus) 'counts.php'
        Assert-Equal 500 (Get-VersionStatus) 'version.php'
        Assert-Equal 204 (Get-PushStatus) 'push.php'
    } finally {
        Restore-Rights
    }
}

Test-Case $run 'without the write login, push fails, view, counts and version work' {
    try {
        Invoke-RootSql "REVOKE SELECT, INSERT, UPDATE, DELETE ON ``$database``.* FROM '$($write.User)'@'%'"
        Assert-Equal 500 (Get-PushStatus) 'push.php'
        Assert-Equal 200 (Get-ViewStatus) 'view.php'
        Assert-Equal 200 (Get-CountsStatus) 'counts.php'
        Assert-Equal 200 (Get-VersionStatus) 'version.php'
    } finally {
        Restore-Rights
    }
}

Test-Case $run 'rights are restored afterwards' {
    Assert-Equal 200 (Get-ViewStatus) 'view.php'
    Assert-Equal 200 (Get-CountsStatus) 'counts.php'
    Assert-Equal 200 (Get-VersionStatus) 'version.php'
    Assert-Equal 204 (Get-PushStatus) 'push.php'
}

Reset-TestData
Complete-TestRun $run
