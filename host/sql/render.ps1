<#
.SYNOPSIS
Renders a Status Light SQL script by replacing the {prefix} placeholder with the database table prefix.

.DESCRIPTION
Prints the SQL script with every {prefix} replaced by the table prefix.
The prefix is taken from -Prefix, or else from 'table_prefix' in the PHP configuration file.
Works with PowerShell 7 and Windows PowerShell 5.1.

.PARAMETER Path
SQL script to render. If omitted, the script is read from the pipeline.

.PARAMETER Prefix
Table prefix to use; overrides the configuration.

.PARAMETER Config
PHP configuration file to read 'table_prefix' from.
Default: ..\src\inc\config.php relative to this script.

.EXAMPLE
.\render.ps1 .\schema.sql | docker exec -i sgr-statuslight-mysql mariadb -usgrdbuser -psgrdbpassword statuslight

.EXAMPLE
.\render.ps1 .\schema.sql -Prefix abc_ > schema-abc.sql
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Path,

    [string]$Prefix,

    [string]$Config,

    [Parameter(ValueFromPipeline = $true)]
    [string[]]$InputObject
)

begin {
    $ErrorActionPreference = 'Stop'
    function Stop-Render([string]$Message) {
        [Console]::Error.WriteLine("render.ps1: $Message")
        exit 1
    }
    $pipedLines = New-Object System.Collections.Generic.List[string]
}

process {
    if ($null -ne $InputObject) {
        $pipedLines.AddRange($InputObject)
    }
}

end {
    if (-not $Config) {
        # set here, as Windows PowerShell 5.1 has no $PSScriptRoot in the param block when run with -File
        $Config = Join-Path $PSScriptRoot '..\src\inc\config.php'
    }
    if (-not $PSBoundParameters.ContainsKey('Prefix')) {
        if (-not (Test-Path -LiteralPath $Config -PathType Leaf)) {
            Stop-Render "configuration file $Config not found; create it or use -Prefix"
        }
        $configText = Get-Content -LiteralPath $Config -Raw -Encoding UTF8
        $match = [regex]::Match($configText, "'table_prefix'\s*=>\s*'([^']*)'")
        $Prefix = if ($match.Success) { $match.Groups[1].Value } else { 'sl_' }
    }
    if ($Prefix -cnotmatch '^[A-Za-z0-9_]{0,32}$') {
        Stop-Render "invalid table prefix '$Prefix', allowed are up to 32 letters, digits and underscores"
    }

    if ($Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
            Stop-Render "cannot read $Path"
        }
        $sql = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    } else {
        $sql = $pipedLines -join "`n"
    }

    $sql.Replace('{prefix}', $Prefix)
}
