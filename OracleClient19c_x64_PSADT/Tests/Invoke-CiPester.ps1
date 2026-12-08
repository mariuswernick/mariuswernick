<#
.SYNOPSIS
    Runs a Pester test file in CI, writes NUnit XML and reports the result as GitHub Actions annotations.
#>
[CmdletBinding()]
param
(
    [Parameter(Mandatory = $true)]
    [System.String]$Path,

    [Parameter(Mandatory = $true)]
    [System.String]$Name,

    [Parameter(Mandatory = $true)]
    [System.String]$ResultFile
)

$ErrorActionPreference = 'Stop'
Import-Module Pester -MinimumVersion 5.5.0

$config = New-PesterConfiguration
$config.Run.Path = $Path
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
$config.TestResult.Enabled = $true
$config.TestResult.OutputPath = $ResultFile

$result = Invoke-Pester -Configuration $config

foreach ($test in $result.Failed)
{
    $message = if ($test.ErrorRecord) { ($test.ErrorRecord | Select-Object -First 1).Exception.Message } else { 'failed' }
    $message = ($message -replace '\r?\n', ' ') -replace '::', ': :'
    Write-Host "::error title=$Name - $($test.ExpandedPath -replace '[,:]', ' ')::$message"
}
foreach ($container in @($result.Containers | Where-Object { $_.Result -eq 'Failed' -and $_.ErrorRecord }))
{
    $message = (($container.ErrorRecord | Select-Object -First 1).Exception.Message -replace '\r?\n', ' ') -replace '::', ': :'
    Write-Host "::error title=$Name - container failed::$message"
}
foreach ($block in @($result.FailedBlocks))
{
    if ($block.ErrorRecord)
    {
        $message = (($block.ErrorRecord | Select-Object -First 1).Exception.Message -replace '\r?\n', ' ') -replace '::', ': :'
        Write-Host "::error title=$Name - block $($block.Name -replace '[,:]', ' ')::$message"
    }
}
Write-Host "::notice title=$Name::Passed $($result.PassedCount), Failed $($result.FailedCount), Skipped $($result.SkippedCount), NotRun $($result.NotRunCount) (PowerShell $($PSVersionTable.PSVersion))"

if ($result.Result -ne 'Passed')
{
    exit 1
}
