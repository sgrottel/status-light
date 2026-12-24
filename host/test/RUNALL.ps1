#Requires -Version 7
<#
.SYNOPSIS
Runs all test scripts in this directory and prints a summary.

.DESCRIPTION
Runs every *.ps1 file in this directory, except this one, in alphabetical order.
Each test script returns a result object (see TestHelpers.psm1, Complete-TestRun).
A script that stops with an error, or returns no result, counts as one failed test.
Exit code 0 if all tests passed, 1 otherwise.
#>

$results = foreach ($script in Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' |
        Where-Object Name -ne 'RUNALL.ps1' | Sort-Object Name) {
    $name = $script.BaseName
    try {
        $result = & $script.FullName |
            Where-Object { $_ -and $_.PSObject.TypeNames -contains 'StatusLight.TestResult' } |
            Select-Object -Last 1
        if (-not $result) {
            throw 'the script returned no test result'
        }
        $result
    } catch {
        Write-Host "--- $name stopped with an error: $($_.Exception.Message)" -ForegroundColor Red
        [pscustomobject]@{ Script = $name; Passed = 0; Failed = 1; FailedTests = @('(script error)') }
    }
}

$passed = ($results | Measure-Object -Property Passed -Sum).Sum
$failed = ($results | Measure-Object -Property Failed -Sum).Sum

Write-Host ''
Write-Host '=== Summary' -ForegroundColor Cyan
foreach ($result in $results) {
    $color = if ($result.Failed -eq 0) { 'Green' } else { 'Red' }
    Write-Host ('  {0,-20} {1,4} passed {2,4} failed' -f $result.Script, $result.Passed, $result.Failed) -ForegroundColor $color
    foreach ($test in $result.FailedTests) {
        Write-Host "      FAIL  $test" -ForegroundColor Red
    }
}
$color = if ($failed -eq 0) { 'Green' } else { 'Red' }
Write-Host ('  {0,-20} {1,4} passed {2,4} failed' -f 'TOTAL', $passed, $failed) -ForegroundColor $color

exit [int]($failed -gt 0)
