<#
.SYNOPSIS
    Builds a fake Oracle 19c client media folder (client\setup.exe, response\client_install.rsp,
    stage\oci.dll, stage\deinstall.bat) for the integration tests. Windows PowerShell 5.1 only
    (Add-Type -OutputType ConsoleApplication needs the .NET Framework compiler).
#>
[CmdletBinding()]
param
(
    # Folder that becomes the "client" folder of the media.
    [Parameter(Mandatory = $true)]
    [System.String]$Destination
)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop')
{
    throw 'Run New-FakeOracleMedia.ps1 in Windows PowerShell 5.1.'
}

$null = New-Item -Path (Join-Path $Destination 'stage') -ItemType Directory -Force
$null = New-Item -Path (Join-Path $Destination 'response') -ItemType Directory -Force

# setup.exe
Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'FakeOracleSetup.cs') -Raw) -OutputAssembly (Join-Path $Destination 'setup.exe') -OutputType ConsoleApplication

# oci.dll with file version 19.3.0.0
$ociSource = @'
[assembly: System.Reflection.AssemblyFileVersion("19.3.0.0")]
[assembly: System.Reflection.AssemblyVersion("19.3.0.0")]
[assembly: System.Reflection.AssemblyProduct("Fake Oracle Call Interface")]
public static class FakeOci { public static int Version() { return 19; } }
'@
Add-Type -TypeDefinition $ociSource -OutputAssembly (Join-Path $Destination 'stage\oci.dll') -OutputType Library

Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fake-deinstall.bat') -Destination (Join-Path $Destination 'stage\deinstall.bat') -Force

# Shape of client\response\client_install.rsp on the 19.3 media (comments shortened).
Set-Content -LiteralPath (Join-Path $Destination 'response\client_install.rsp') -Encoding Ascii -Value @(
    '###############################################################################'
    '## Copyright(c) Oracle Corporation 1998,2019. All rights reserved.           ##'
    '###############################################################################'
    'oracle.install.responseFileVersion=/oracle/install/rspfmt_clientinstall_response_schema_v19.0.0'
    'UNIX_GROUP_NAME='
    'INVENTORY_LOCATION='
    'ORACLE_HOME='
    'ORACLE_BASE='
    'oracle.install.IsBuiltInAccount='
    'oracle.install.OracleHomeUserName='
    'oracle.install.OracleHomeUserPassword='
    'oracle.install.client.installType='
    'oracle.install.client.customComponents='
    'oracle.install.client.schedulerAgentHostName='
    'oracle.install.client.schedulerAgentPortNumber='
)

Get-Item -LiteralPath (Join-Path $Destination 'setup.exe'), (Join-Path $Destination 'stage\oci.dll') | Select-Object FullName, @{ n = 'FileVersion'; e = { $_.VersionInfo.FileVersion } }
