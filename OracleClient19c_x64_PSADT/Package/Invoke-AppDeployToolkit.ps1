<#

.SYNOPSIS
Oracle Database 19c Client (19.3) x64 - install, uninstall or repair with PSAppDeployToolkit 4.1.

.DESCRIPTION
- Install:   silent install of the Oracle 19c client (WINDOWS.X64_193000_client.zip) with a generated
             response file, optional tnsnames.ora/sqlnet.ora and TNS_ADMIN.
- Uninstall: Oracle's deinstall tool (deinstall.bat -silent) plus cleanup of leftovers.
- Repair:    uninstall + install of the same Oracle home.

Put the Oracle installer into the Files folder, either as WINDOWS.X64_193000_client.zip or extracted
(Files\client\setup.exe). See README.md.

.PARAMETER DeploymentType
The type of deployment to perform.

.PARAMETER DeployMode
Specifies whether the installation should be run in Interactive (shows dialogs), Silent (no dialogs), NonInteractive (dialogs without prompts) mode, or Auto (shows dialogs if a user is logged on, device is not in the OOBE, and there's no running apps to close).

.PARAMETER SuppressRebootPassThru
Suppresses the 3010 return code (requires restart) from being passed back to the parent process (e.g. SCCM) if detected from an installation.

.PARAMETER TerminalServerMode
Changes to "user install mode" and back to "user execute mode" for installing/uninstalling applications for Remote Desktop Session Hosts/Citrix servers.

.PARAMETER DisableLogging
Disables logging to file for the script.

.EXAMPLE
Invoke-AppDeployToolkit.exe -DeploymentType Install -DeployMode Silent

.EXAMPLE
Invoke-AppDeployToolkit.exe -DeploymentType Uninstall -DeployMode Silent

.NOTES
Exit codes:
- 0          Success
- 3010       Success, restart required
- 60001      Unhandled error (see log)
- 69001      Oracle home folder exists but is not a registered Oracle home
- 69002      Oracle installer not found in Files
- 69003      SHA256 of WINDOWS.X64_193000_client.zip does not match Oracle's published value
- 69004      Operating system is not 64-bit
- 69005      Installer finished, but oci.dll is missing in the Oracle home
- 69006      Wrong media: WINDOWS.X64_193000_client_home.zip (image) instead of the client installer
- any other  Exit code of the Oracle installer / deinstall tool

Logs: C:\Windows\Logs\Software (PSADT default), Oracle installer logs are copied into
<LogPath>\OracleInstallerLogs.

.LINK
https://psappdeploytoolkit.com

#>

[CmdletBinding()]
param
(
    # Default is 'Install'.
    [Parameter(Mandatory = $false)]
    [ValidateSet('Install', 'Uninstall', 'Repair')]
    [System.String]$DeploymentType,

    # Default is 'Auto'. Don't hard-code this unless required.
    [Parameter(Mandatory = $false)]
    [ValidateSet('Auto', 'Interactive', 'NonInteractive', 'Silent')]
    [System.String]$DeployMode,

    [Parameter(Mandatory = $false)]
    [System.Management.Automation.SwitchParameter]$SuppressRebootPassThru,

    [Parameter(Mandatory = $false)]
    [System.Management.Automation.SwitchParameter]$TerminalServerMode,

    [Parameter(Mandatory = $false)]
    [System.Management.Automation.SwitchParameter]$DisableLogging
)


##================================================
## MARK: Variables
##================================================

$adtSession = @{
    # App variables.
    AppVendor = 'Oracle'
    AppName = 'Database Client 19c'
    AppVersion = '19.3.0.0.0'
    AppArch = 'x64'
    AppLang = 'EN'
    AppRevision = '01'
    AppSuccessExitCodes = @(0)
    AppRebootExitCodes = @(1641, 3010)
    # Closed (with a 60 s countdown) before uninstall/repair. Processes running from the Oracle home are added automatically.
    AppProcessesToClose = @('sqlplus', 'sqlldr', 'tnsping')
    AppScriptVersion = '1.0.0'
    AppScriptDate = '2026-12-08'
    AppScriptAuthor = 'Marius Wernick'
    RequireAdmin = $true

    # Install Titles (Only set here to override defaults set by the toolkit).
    InstallName = 'Oracle_DatabaseClient_19.3.0_x64'
    InstallTitle = 'Oracle Database 19c Client (x64)'

    # Script variables.
    DeployAppScriptFriendlyName = $MyInvocation.MyCommand.Name
    DeployAppScriptParameters = $PSBoundParameters
    DeployAppScriptVersion = '4.1.8'
}

# Oracle settings - adjust here.
$oracleConfig = [ordered]@{
    # Where the client goes. Must not contain spaces.
    OracleBase = 'C:\app\client'
    OracleHome = 'C:\app\client\product\19.0.0\client_1'

    # Administrator | Runtime | InstantClient | Custom
    InstallType = 'Administrator'

    # Only for InstallType 'Custom', e.g. '"oracle.sqlplus:19.0.0.0.0","oracle.rdbms.oci:19.0.0.0.0","oracle.network.client:19.0.0.0.0","oracle.odbc:19.0.0.0.0"'
    CustomComponents = ''

    # Optional: machine-wide TNS_ADMIN (e.g. '\\fileserver\oracle\tns'). Empty = not set.
    # *.ora files in SupportFiles\network\admin are always copied to <OracleHome>\network\admin.
    TnsAdmin = ''

    # A zip in Files is extracted here (short path: the media has deep folders).
    ExtractPath = "$env:SystemDrive\OraClient19c_Setup"

    # Set to $true only if you knowingly use a different build of WINDOWS.X64_193000_client.zip.
    SkipHashCheck = $false

    # Free space checked before install (MB): zip extract + Administrator install + temp.
    RequiredDiskSpaceMB = 6144

    # Maximum run time of the Oracle installer / deinstall tool.
    SetupTimeoutMinutes = 60
    DeinstallTimeoutMinutes = 30
}


##================================================
## MARK: Oracle helper (uses $adtSession / $oracleConfig)
##================================================

function Install-OracleClientCore
{
    [CmdletBinding()]
    param
    (
    )

    # Idempotent: nothing to do if this 19c home is already installed.
    if (Test-OracleClientInstalled -OracleHome $oracleConfig.OracleHome -MajorVersion 19)
    {
        Write-ADTLogEntry -Message "Oracle 19c client is already installed in [$($oracleConfig.OracleHome)], skipping setup." -Severity 0
        return
    }

    # The Oracle installer refuses a non-empty, unregistered ORACLE_HOME. Do not delete unknown data: stop with a clear exit code.
    if ((Test-Path -LiteralPath $oracleConfig.OracleHome) -and @(Get-ChildItem -LiteralPath $oracleConfig.OracleHome -Force).Count -gt 0 -and !@(Get-OracleClientHome -OracleHome $oracleConfig.OracleHome))
    {
        throw (New-OracleClientError -ExitCode 69001 -Message "[$($oracleConfig.OracleHome)] exists, is not empty and is not a registered Oracle home. Remove it or change OracleHome.")
    }

    $media = Find-OracleClientSetup -FilesPath $adtSession.DirFiles -ExtractPath $oracleConfig.ExtractPath -SkipHashCheck:$oracleConfig.SkipHashCheck
    $startTime = [System.DateTime]::Now
    try
    {
        # Base response file: SupportFiles override first, then the media's own template.
        $baseRsp = Join-Path -Path $adtSession.DirSupportFiles -ChildPath 'client_install.rsp'
        if (!(Test-Path -LiteralPath $baseRsp -PathType Leaf))
        {
            $baseRsp = Join-Path -Path $media.MediaRoot -ChildPath 'response\client_install.rsp'
        }

        $rspSettings = [ordered]@{
            'oracle.install.responseFileVersion' = '/oracle/install/rspfmt_clientinstall_response_schema_v19.0.0'
            'ORACLE_HOME' = $oracleConfig.OracleHome
            'ORACLE_BASE' = $oracleConfig.OracleBase
            'oracle.install.IsBuiltInAccount' = 'true'
            'oracle.install.client.installType' = $oracleConfig.InstallType
        }
        if ($oracleConfig.InstallType -eq 'Custom')
        {
            $rspSettings['oracle.install.client.customComponents'] = $oracleConfig.CustomComponents
        }
        $rspFile = New-OracleClientResponseFile -BaseResponseFile $baseRsp -Settings $rspSettings -Destination (Join-Path -Path $adtSession.LogPath -ChildPath "$($adtSession.InstallName)_client_install.rsp")

        Show-ADTInstallationProgress -StatusMessage "Installing $($adtSession.InstallTitle).`nThis can take 10 to 20 minutes, please wait..."
        $null = Invoke-OracleClientSetup -SetupPath $media.SetupPath -ResponseFile $rspFile -OracleHome $oracleConfig.OracleHome -Timeout ([System.TimeSpan]::FromMinutes($oracleConfig.SetupTimeoutMinutes))
    }
    finally
    {
        Copy-OracleInstallerLog -Destination $adtSession.LogPath -Since $startTime
        if ($media.Extracted -and (Test-Path -LiteralPath $oracleConfig.ExtractPath))
        {
            Write-ADTLogEntry -Message "Removing extracted media [$($oracleConfig.ExtractPath)]."
            Remove-ADTFolder -LiteralPath $oracleConfig.ExtractPath
        }
    }
}

function Set-OracleClientConfiguration
{
    [CmdletBinding()]
    param
    (
    )

    Copy-OracleNetworkConfig -SourcePath (Join-Path -Path $adtSession.DirSupportFiles -ChildPath 'network\admin') -OracleHome $oracleConfig.OracleHome
    if ($oracleConfig.TnsAdmin)
    {
        Set-ADTEnvironmentVariable -Variable 'TNS_ADMIN' -Value $oracleConfig.TnsAdmin -Target Machine
    }
}

function Uninstall-OracleClientCore
{
    [CmdletBinding()]
    param
    (
    )

    if (!@(Get-OracleClientHome -OracleHome $oracleConfig.OracleHome) -and !(Test-Path -LiteralPath $oracleConfig.OracleHome))
    {
        Write-ADTLogEntry -Message "No Oracle client found in [$($oracleConfig.OracleHome)], nothing to uninstall." -Severity 0
        return
    }

    $startTime = [System.DateTime]::Now
    try
    {
        Show-ADTInstallationProgress -StatusMessage "Removing $($adtSession.InstallTitle).`nThis can take several minutes, please wait..."
        Invoke-OracleClientDeinstall -OracleHome $oracleConfig.OracleHome -WorkingPath "$env:SystemDrive\OraClient19c_Deinstall" -Timeout ([System.TimeSpan]::FromMinutes($oracleConfig.DeinstallTimeoutMinutes))
    }
    finally
    {
        Copy-OracleInstallerLog -Destination $adtSession.LogPath -Since $startTime
        if (Test-Path -LiteralPath "$env:SystemDrive\OraClient19c_Deinstall")
        {
            Remove-ADTFolder -LiteralPath "$env:SystemDrive\OraClient19c_Deinstall"
        }
    }

    # TNS_ADMIN only if this package set it.
    if ($oracleConfig.TnsAdmin -and ([System.Environment]::GetEnvironmentVariable('TNS_ADMIN', 'Machine') -eq $oracleConfig.TnsAdmin))
    {
        Remove-ADTEnvironmentVariable -Variable 'TNS_ADMIN' -Target Machine
    }

    # Empty parent folders (product\19.0.0, product, ORACLE_BASE) - only if nothing else is left in them.
    Remove-OracleEmptyFolder -Path (Split-Path -Path $oracleConfig.OracleHome -Parent) -StopAt $oracleConfig.OracleBase
}

function Get-OracleProcessesToClose
{
    # AppProcessesToClose plus every process that runs from the Oracle home.
    [CmdletBinding()]
    param
    (
    )

    $names = [System.Collections.Generic.List[System.String]]::new()
    foreach ($name in $adtSession.AppProcessesToClose)
    {
        $names.Add($name)
    }
    $homePrefix = $oracleConfig.OracleHome.TrimEnd('\') + '\'
    foreach ($process in (Get-Process -ErrorAction SilentlyContinue))
    {
        $path = $process.Path
        if ($path -and $path.StartsWith($homePrefix, [System.StringComparison]::OrdinalIgnoreCase) -and !$names.Contains($process.ProcessName))
        {
            $names.Add($process.ProcessName)
        }
    }
    return , $names.ToArray()
}

function Close-OracleProcesses
{
    [CmdletBinding()]
    param
    (
    )

    $processes = Get-OracleProcessesToClose
    if ($processes.Count -gt 0)
    {
        Show-ADTInstallationWelcome -CloseProcesses $processes -CloseProcessesCountdown 60
    }
}


function Install-ADTDeployment
{
    [CmdletBinding()]
    param
    (
    )

    ##================================================
    ## MARK: Pre-Install
    ##================================================
    $adtSession.InstallPhase = "Pre-$($adtSession.DeploymentType)"

    if (![System.Environment]::Is64BitOperatingSystem)
    {
        throw (New-OracleClientError -ExitCode 69004 -Message 'The Oracle 19c x64 client needs a 64-bit Windows.')
    }

    ## Check free disk space (no dialog is shown when there is nothing to close or defer).
    Show-ADTInstallationWelcome -CheckDiskSpace -RequiredDiskSpace $oracleConfig.RequiredDiskSpaceMB

    ## Show Progress Message (with the default message).
    Show-ADTInstallationProgress


    ##================================================
    ## MARK: Install
    ##================================================
    $adtSession.InstallPhase = $adtSession.DeploymentType

    Install-OracleClientCore


    ##================================================
    ## MARK: Post-Install
    ##================================================
    $adtSession.InstallPhase = "Post-$($adtSession.DeploymentType)"

    Set-OracleClientConfiguration
}

function Uninstall-ADTDeployment
{
    [CmdletBinding()]
    param
    (
    )

    ##================================================
    ## MARK: Pre-Uninstall
    ##================================================
    $adtSession.InstallPhase = "Pre-$($adtSession.DeploymentType)"

    ## Close Oracle tools with a 60 second countdown.
    Close-OracleProcesses

    ## Show Progress Message (with the default message).
    Show-ADTInstallationProgress


    ##================================================
    ## MARK: Uninstall
    ##================================================
    $adtSession.InstallPhase = $adtSession.DeploymentType

    Uninstall-OracleClientCore


    ##================================================
    ## MARK: Post-Uninstallation
    ##================================================
    $adtSession.InstallPhase = "Post-$($adtSession.DeploymentType)"
}

function Repair-ADTDeployment
{
    [CmdletBinding()]
    param
    (
    )

    ##================================================
    ## MARK: Pre-Repair
    ##================================================
    $adtSession.InstallPhase = "Pre-$($adtSession.DeploymentType)"

    if (![System.Environment]::Is64BitOperatingSystem)
    {
        throw (New-OracleClientError -ExitCode 69004 -Message 'The Oracle 19c x64 client needs a 64-bit Windows.')
    }
    Close-OracleProcesses
    Show-ADTInstallationWelcome -CheckDiskSpace -RequiredDiskSpace $oracleConfig.RequiredDiskSpaceMB
    Show-ADTInstallationProgress


    ##================================================
    ## MARK: Repair
    ##================================================
    $adtSession.InstallPhase = $adtSession.DeploymentType

    ## The Oracle client has no in-place repair: remove the home and install it again.
    Uninstall-OracleClientCore
    Install-OracleClientCore


    ##================================================
    ## MARK: Post-Repair
    ##================================================
    $adtSession.InstallPhase = "Post-$($adtSession.DeploymentType)"

    Set-OracleClientConfiguration
}


##================================================
## MARK: Initialization
##================================================

# Set strict error handling across entire operation.
$ErrorActionPreference = [System.Management.Automation.ActionPreference]::Stop
$ProgressPreference = [System.Management.Automation.ActionPreference]::SilentlyContinue
Set-StrictMode -Version 1

# Import the module and instantiate a new session.
try
{
    # Import the module locally if available, otherwise try to find it from PSModulePath.
    if (Test-Path -LiteralPath "$PSScriptRoot\PSAppDeployToolkit\PSAppDeployToolkit.psd1" -PathType Leaf)
    {
        Get-ChildItem -LiteralPath "$PSScriptRoot\PSAppDeployToolkit" -Recurse -File | Unblock-File -ErrorAction Ignore
        Import-Module -FullyQualifiedName @{ ModuleName = "$PSScriptRoot\PSAppDeployToolkit\PSAppDeployToolkit.psd1"; Guid = '8c3c366b-8606-4576-9f2d-4051144f7ca2'; ModuleVersion = '4.1.8' } -Force
    }
    else
    {
        Import-Module -FullyQualifiedName @{ ModuleName = 'PSAppDeployToolkit'; Guid = '8c3c366b-8606-4576-9f2d-4051144f7ca2'; ModuleVersion = '4.1.8' } -Force
    }

    # Open a new deployment session, replacing $adtSession with a DeploymentSession.
    $iadtParams = Get-ADTBoundParametersAndDefaultValues -Invocation $MyInvocation
    $adtSession = Remove-ADTHashtableNullOrEmptyValues -Hashtable $adtSession
    $adtSession = Open-ADTSession @adtSession @iadtParams -PassThru
}
catch
{
    $Host.UI.WriteErrorLine((Out-String -InputObject $_ -Width ([System.Int32]::MaxValue)))
    exit 60008
}


##================================================
## MARK: Invocation
##================================================

# Commence the actual deployment operation.
try
{
    # Import any found extensions before proceeding with the deployment.
    Get-ChildItem -LiteralPath $PSScriptRoot -Directory | & {
        process
        {
            if ($_.Name -match 'PSAppDeployToolkit\..+$')
            {
                Get-ChildItem -LiteralPath $_.FullName -Recurse -File | Unblock-File -ErrorAction Ignore
                Import-Module -Name $_.FullName -Force
            }
        }
    }

    # Invoke the deployment and close out the session.
    & "$($adtSession.DeploymentType)-ADTDeployment"
    Close-ADTSession
}
catch
{
    # An unhandled error has been caught.
    $mainErrorMessage = "An unhandled error within [$($MyInvocation.MyCommand.Name)] has occurred.`n$(Resolve-ADTErrorRecord -ErrorRecord $_)"
    Write-ADTLogEntry -Message $mainErrorMessage -Severity 3

    # Pass on the exit code of the Oracle installer / deinstall tool or of this package (69xxx), else 60001.
    $exitCode = 60001
    $exception = $_.Exception
    while ($exception)
    {
        if ($exception -is [System.Runtime.InteropServices.ExternalException] -and $exception.ErrorCode -gt 0)
        {
            $exitCode = $exception.ErrorCode
            break
        }
        $exception = $exception.InnerException
    }
    Close-ADTSession -ExitCode $exitCode
}
