<#
.SYNOPSIS
    Intune / ConfigMgr detection script for the Oracle Database 19c Client (x64) package.

.DESCRIPTION
    Detected = an Oracle home is registered under HKLM\SOFTWARE\ORACLE\KEY_* (64-bit view) with
    ORACLE_HOME = $OracleHome, and <ORACLE_HOME>\bin\oci.dll exists with file major version 19.

    Intune:   writes "Detected" to STDOUT and exits 0 when installed; writes nothing when not installed.
    ConfigMgr: same behaviour ("script detection": any STDOUT + exit 0 = installed).

    Keep $OracleHome in step with OracleHome in Invoke-AppDeployToolkit.ps1.
    The script reads the 64-bit registry view itself, so "Run script as 32-bit process" does not matter.
#>
[CmdletBinding()]
param
(
    [System.String]$OracleHome = 'C:\app\client\product\19.0.0\client_1',
    [System.Int32]$MajorVersion = 19
)

$ErrorActionPreference = 'Stop'

function Get-RegisteredOracleHome
{
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    try
    {
        $oracleKey = $baseKey.OpenSubKey('SOFTWARE\ORACLE')
        if ($null -eq $oracleKey) { return }
        try
        {
            foreach ($name in $oracleKey.GetSubKeyNames())
            {
                if ($name -notlike 'KEY_*') { continue }
                $key = $oracleKey.OpenSubKey($name)
                try
                {
                    $value = $key.GetValue('ORACLE_HOME')
                    if ($value) { [System.String]$value }
                }
                finally { $key.Dispose() }
            }
        }
        finally { $oracleKey.Dispose() }
    }
    finally { $baseKey.Dispose() }
}

function Test-OracleClient19c
{
    [CmdletBinding()]
    [OutputType([System.Boolean])]
    param
    (
        [System.String]$OracleHome,
        [System.Int32]$MajorVersion,
        [System.String[]]$RegisteredHomes
    )

    $wanted = $OracleHome.Replace('/', '\').TrimEnd('\')
    $registered = @($RegisteredHomes | Where-Object { $_ -and ($_.Replace('/', '\').TrimEnd('\') -ieq $wanted) })
    if ($registered.Count -eq 0) { return $false }

    $ociDll = Join-Path -Path $OracleHome -ChildPath 'bin\oci.dll'
    if (!(Test-Path -LiteralPath $ociDll -PathType Leaf)) { return $false }

    $info = (Get-Item -LiteralPath $ociDll).VersionInfo
    return ($null -ne $info -and $info.FileMajorPart -eq $MajorVersion)
}

# Allow dot-sourcing for tests without running the detection.
if ($MyInvocation.InvocationName -eq '.') { return }

try
{
    if (Test-OracleClient19c -OracleHome $OracleHome -MajorVersion $MajorVersion -RegisteredHomes @(Get-RegisteredOracleHome))
    {
        Write-Output 'Detected'
    }
    exit 0
}
catch
{
    # Not detected on any error; the message is visible in the IME log.
    [System.Console]::Error.WriteLine($_.Exception.Message)
    exit 0
}
