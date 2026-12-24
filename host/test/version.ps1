#Requires -Version 7.5
<#
.SYNOPSIS
Tests of the version API endpoint, host/src/version.php, and that all version numbers in the repository fit together.

.DESCRIPTION
Runs against the local docker setup, which must be running.
Some tests temporarily change or drop the meta table, and restore it afterwards.
Prints each test and its result, and returns a result object for RUNALL.ps1.
#>

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'TestHelpers.psm1') -Force

$run = New-TestRun 'version'
Assert-TestEnvironment

$accessToken = Get-AccessToken

# The versions, as hard coded in inc/version.php
$versionPhp = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\src\inc\version.php') -Raw
$softwareVersion = [regex]::Match($versionPhp, "const VERSION = '([^']+)';").Groups[1].Value
$schemaRequired = [regex]::Match($versionPhp, 'const SCHEMA_VERSION = (\d+);').Groups[1].Value

function Invoke-Version([hashtable]$Headers = @{ 'X-Status-Light-Token' = $accessToken }, [string]$Method = 'Get') {
    Invoke-Api -Path 'version.php' -Method $Method -Headers $Headers
}

<#
Asserts that version.php reports the given schema version, as JSON text: a number or null.
#>
function Assert-ReportedSchema([string]$Schema) {
    $response = Invoke-Version
    Assert-Equal 200 ([int]$response.StatusCode) 'HTTP status'
    Assert-Equal "{`"version`":`"$softwareVersion`",`"schema`":$Schema,`"schema_required`":$schemaRequired}" $response.Content 'body'
}

# --- version numbers in the repository -------------------------------------------------

Test-Case $run 'the software version is a semantic version' {
    Assert-Match '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$' $softwareVersion 'VERSION'
}

Test-Case $run 'the newest changelog entry is the software version' {
    $changelog = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\CHANGELOG.md') -Raw
    Assert-Equal $softwareVersion ([regex]::Match($changelog, '(?m)^## (\S+)').Groups[1].Value) 'newest changelog entry'
}

Test-Case $run 'the required schema version is the newest migration' {
    $newest = Get-ChildItem (Join-Path $PSScriptRoot '..\sql\migrations') -Filter '*.sql' | Sort-Object Name | Select-Object -Last 1
    Assert-Equal ([int]$schemaRequired) ([int]($newest.Name -split '-')[0]) 'number of the newest migration'
}

Test-Case $run 'schema.sql creates the required schema version' {
    $schemaSql = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\sql\schema.sql') -Raw
    Assert-Equal $schemaRequired ([regex]::Match($schemaSql, "'schema_version', '(\d+)'").Groups[1].Value) 'schema_version in schema.sql'
}

# --- response --------------------------------------------------------------------------

Test-Case $run 'returns software, database and required schema version' {
    Assert-ReportedSchema $schemaRequired
}

Test-Case $run 'response is JSON and not cached' {
    $response = Invoke-Version
    Assert-Equal 'application/json; charset=utf-8' "$($response.Headers['Content-Type'])" 'Content-Type'
    Assert-Equal 'no-store' "$($response.Headers['Cache-Control'])" 'Cache-Control'
}

Test-Case $run 'an outdated schema version is reported' {
    try {
        Invoke-Sql "UPDATE {prefix}meta SET value = '1' WHERE name = 'schema_version'" | Out-Null
        Assert-ReportedSchema '1'
    } finally {
        Invoke-Sql "UPDATE {prefix}meta SET value = '$schemaRequired' WHERE name = 'schema_version'" | Out-Null
    }
}

Test-Case $run 'schema is null without a schema_version row' {
    try {
        Invoke-Sql "UPDATE {prefix}meta SET name = 'hidden' WHERE name = 'schema_version'" | Out-Null
        Assert-ReportedSchema 'null'
    } finally {
        Invoke-Sql "UPDATE {prefix}meta SET name = 'schema_version' WHERE name = 'hidden'" | Out-Null
    }
}

Test-Case $run 'schema is null without the meta table, until migration 002 creates it' {
    $migration = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\sql\migrations\002-meta.sql') -Raw
    try {
        # not renamed instead: MariaDB can lose track of renamed files when dbdata is a Windows directory
        Invoke-Sql 'DROP TABLE {prefix}meta' | Out-Null
        Assert-ReportedSchema 'null'
    } finally {
        Invoke-Sql $migration | Out-Null
    }
    Assert-ReportedSchema '2'
    Invoke-Sql "UPDATE {prefix}meta SET value = '$schemaRequired' WHERE name = 'schema_version'" | Out-Null
}

# --- rejected requests -----------------------------------------------------------------

Test-Case $run 'missing access token: 403' {
    Assert-Response (Invoke-Version -Headers @{}) 403
}

Test-Case $run 'wrong access token: 403' {
    Assert-Response (Invoke-Version -Headers @{ 'X-Status-Light-Token' = 'wrong' }) 403
}

Test-Case $run 'POST: 405' {
    $response = Invoke-Version -Method Post
    Assert-Response $response 405
    Assert-Equal 'GET' "$($response.Headers['Allow'])" 'Allow'
}

Complete-TestRun $run
