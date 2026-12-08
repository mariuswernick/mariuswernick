<#
.SYNOPSIS
    Builds the deployable PSADT 4.1 package for the Oracle Database 19c Client (x64).

.DESCRIPTION
    1. Makes sure the PSAppDeployToolkit module (default 4.1.8) is available (installs it from the PowerShell Gallery for the current user if needed).
    2. Creates a fresh PSADT v4 template with New-ADTTemplate.
    3. Copies this package's files (Invoke-AppDeployToolkit.ps1, PSAppDeployToolkit.Extensions, SupportFiles, Files) over the template.
    4. Optionally copies the Oracle media into Files.

    Run on Windows (PowerShell 5.1 or 7). The result is ready for IntuneWinAppUtil.exe or a ConfigMgr content share.

.PARAMETER OutputPath
    Folder that receives the package folder. Default: .\out

.PARAMETER Name
    Name of the package folder. Default: OracleClient19c_x64

.PARAMETER OracleMediaPath
    Optional. Either WINDOWS.X64_193000_client.zip, or a folder that contains client\setup.exe (the extracted zip).

.PARAMETER ExtractMedia
    With a zip in -OracleMediaPath: extract it into Files\client at build time instead of copying the zip.
    Faster installs (no extraction on the client) but more files in the package.

.EXAMPLE
    .\Build-Package.ps1 -OracleMediaPath 'D:\Downloads\WINDOWS.X64_193000_client.zip'

.EXAMPLE
    .\Build-Package.ps1 -OracleMediaPath 'D:\Downloads\WINDOWS.X64_193000_client.zip' -ExtractMedia
#>
[CmdletBinding()]
param
(
    [System.String]$OutputPath = (Join-Path -Path $PSScriptRoot -ChildPath 'out'),
    [System.String]$Name = 'OracleClient19c_x64',
    [System.String]$OracleMediaPath,
    [System.Management.Automation.SwitchParameter]$ExtractMedia,
    [System.String]$PSADTVersion = '4.1.8'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# 1. PSAppDeployToolkit module.
$module = Get-Module -ListAvailable -Name PSAppDeployToolkit | Where-Object { $_.Version -eq [System.Version]$PSADTVersion } | Select-Object -First 1
if (!$module)
{
    Write-Host "Installing PSAppDeployToolkit $PSADTVersion from the PowerShell Gallery (CurrentUser)..."
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    Install-Module -Name PSAppDeployToolkit -RequiredVersion $PSADTVersion -Scope CurrentUser -Force -AllowClobber -Repository PSGallery
    $module = Get-Module -ListAvailable -Name PSAppDeployToolkit | Where-Object { $_.Version -eq [System.Version]$PSADTVersion } | Select-Object -First 1
}
Import-Module -Name $module.Path -Force

# 2. Fresh template.
if (!(Test-Path -LiteralPath $OutputPath))
{
    $null = New-Item -Path $OutputPath -ItemType Directory -Force
}
$OutputPath = (Resolve-Path -LiteralPath $OutputPath).ProviderPath
$packagePath = Join-Path -Path $OutputPath -ChildPath $Name
if (Test-Path -LiteralPath $packagePath)
{
    Remove-Item -LiteralPath $packagePath -Recurse -Force
}
New-ADTTemplate -Destination $OutputPath -Name $Name -Version 4

# 3. Overlay this package's files.
$overlay = Join-Path -Path $PSScriptRoot -ChildPath 'Package'
Copy-Item -Path (Join-Path -Path $overlay -ChildPath '*') -Destination $packagePath -Recurse -Force

# 4. Oracle media.
if ($OracleMediaPath)
{
    $files = Join-Path -Path $packagePath -ChildPath 'Files'
    $media = Get-Item -LiteralPath $OracleMediaPath
    if ($media.PSIsContainer)
    {
        $source = if (Test-Path -LiteralPath (Join-Path -Path $media.FullName -ChildPath 'client\setup.exe')) { Join-Path -Path $media.FullName -ChildPath 'client' }
        elseif (Test-Path -LiteralPath (Join-Path -Path $media.FullName -ChildPath 'setup.exe')) { $media.FullName }
        else { throw "No setup.exe found in [$($media.FullName)] or [$($media.FullName)\client]." }
        Write-Host "Copying Oracle media from [$source]..."
        Copy-Item -LiteralPath $source -Destination (Join-Path -Path $files -ChildPath 'client') -Recurse -Force
    }
    elseif ($ExtractMedia)
    {
        Write-Host "Extracting [$($media.FullName)] into Files..."
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($media.FullName, $files)
    }
    else
    {
        Write-Host "Copying [$($media.Name)] into Files..."
        Copy-Item -LiteralPath $media.FullName -Destination $files -Force
    }
}

# Remove placeholder readmes from the deployable package.
Get-ChildItem -LiteralPath $packagePath -Recurse -File -Filter 'README.md' | Remove-Item -Force

Write-Host "Package ready: $packagePath"
if (!(Get-ChildItem -LiteralPath (Join-Path -Path $packagePath -ChildPath 'Files') -Recurse -File | Where-Object { $_.Name -in 'setup.exe', 'WINDOWS.X64_193000_client.zip' }))
{
    Write-Warning 'Files does not contain the Oracle installer yet. Copy WINDOWS.X64_193000_client.zip (or the extracted client folder) into Files before deploying.'
}
return $packagePath
