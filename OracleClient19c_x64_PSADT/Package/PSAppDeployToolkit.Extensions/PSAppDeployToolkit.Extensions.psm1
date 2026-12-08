<#

.SYNOPSIS
PSAppDeployToolkit.Extensions - Oracle Database 19c Client (x64) helper functions.

.DESCRIPTION
Helper functions used by Invoke-AppDeployToolkit.ps1 to install, detect and remove the
Oracle Database 19c Client (x64) for Microsoft Windows.

The Oracle-specific logic lives here, so that it can be unit-tested on its own (see ..\..\Tests).

Exit codes raised by this module (69000-69999 = user range of PSAppDeployToolkit):
  69001  Oracle home folder exists but is not a registered Oracle home (leftover / conflict)
  69002  Oracle installer (setup.exe / WINDOWS.X64_193000_client.zip) not found in Files
  69003  SHA256 of the installer zip does not match the expected value
  69004  Operating system is not 64-bit
  69005  Installation finished but oci.dll was not found in the Oracle home
  69006  The image-based client (client_home.zip) was supplied; this package needs the client installer

#>

##*===============================================
##* MARK: MODULE GLOBAL SETUP
##*===============================================

# Set strict error handling across entire module.
$ErrorActionPreference = [System.Management.Automation.ActionPreference]::Stop
$ProgressPreference = [System.Management.Automation.ActionPreference]::SilentlyContinue
Set-StrictMode -Version 1

# Values published by Oracle for "Oracle Database 19c Client (19.3) for Microsoft Windows x64".
$Script:OracleClientZipName = 'WINDOWS.X64_193000_client.zip'
$Script:OracleClientZipSha256 = '3FA278FE33E0CD3BBED6C84F34B5698962C1FEEB74CCED1C9713435EBDB2A24F'
$Script:OracleClientHomeZipName = 'WINDOWS.X64_193000_client_home.zip'


##*===============================================
##* MARK: INTERNAL HELPERS
##*===============================================

function New-OracleClientError
{
    # Creates a terminating error that carries an exit code, so Invoke-AppDeployToolkit.ps1 can pass it on.
    [CmdletBinding()]
    [OutputType([System.Management.Automation.ErrorRecord])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$Message,

        [Parameter(Mandatory = $true)]
        [System.Int32]$ExitCode,

        [Parameter(Mandatory = $false)]
        [System.String]$ErrorId = 'OracleClientDeploymentError'
    )

    $exception = [System.Runtime.InteropServices.ExternalException]::new($Message, $ExitCode)
    return [System.Management.Automation.ErrorRecord]::new($exception, $ErrorId, [System.Management.Automation.ErrorCategory]::InvalidResult, $null)
}

function Test-OraclePathEqual
{
    # Case-insensitive comparison of two paths, ignoring trailing slashes and slash direction.
    [CmdletBinding()]
    [OutputType([System.Boolean])]
    param
    (
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [System.String]$Path,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [System.String]$OtherPath
    )

    $normalise = { param($p) $p.Replace('/', '\').TrimEnd('\') }
    return [System.String]::Equals((& $normalise $Path), (& $normalise $OtherPath), [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-OracleHomeRegistryEntry
{
    <#
    .SYNOPSIS
        Returns every Oracle home registered under HKLM\SOFTWARE\ORACLE\KEY_* (64-bit registry view).
    #>
    [CmdletBinding()]
    param
    (
    )

    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    try
    {
        $oracleKey = $baseKey.OpenSubKey('SOFTWARE\ORACLE')
        if ($null -eq $oracleKey)
        {
            return
        }
        try
        {
            foreach ($subKeyName in $oracleKey.GetSubKeyNames())
            {
                if ($subKeyName -notlike 'KEY_*')
                {
                    continue
                }
                $homeKey = $oracleKey.OpenSubKey($subKeyName)
                try
                {
                    $oracleHome = $homeKey.GetValue('ORACLE_HOME')
                    if ([System.String]::IsNullOrWhiteSpace($oracleHome))
                    {
                        continue
                    }
                    [pscustomobject]@{
                        KeyName = $subKeyName
                        RegistryKey = "HKLM:\SOFTWARE\ORACLE\$subKeyName"
                        HomeName = $(if ($v = $homeKey.GetValue('ORACLE_HOME_NAME')) { $v } else { $subKeyName.Substring(4) })
                        OracleHome = $oracleHome
                    }
                }
                finally
                {
                    $homeKey.Dispose()
                }
            }
        }
        finally
        {
            $oracleKey.Dispose()
        }
    }
    finally
    {
        $baseKey.Dispose()
    }
}

function Get-OracleFileVersion
{
    # Returns the file version of a file as [System.Version], or $null if it has none.
    [CmdletBinding()]
    [OutputType([System.Version])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$Path
    )

    $info = (Get-Item -LiteralPath $Path).VersionInfo
    if ($info -and $info.FileMajorPart -gt 0)
    {
        return [System.Version]::new($info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart, $info.FilePrivatePart)
    }
    return $null
}


##*===============================================
##* MARK: FUNCTION LISTINGS
##*===============================================

function Get-OracleClientHome
{
    <#
    .SYNOPSIS
        Lists installed Oracle homes, optionally filtered to one ORACLE_HOME path.

    .OUTPUTS
        PSCustomObject with HomeName, OracleHome, RegistryKey, OciDllPath, OciDllExists, Version.
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $false)]
        [System.String]$OracleHome
    )

    foreach ($entry in @(Get-OracleHomeRegistryEntry))
    {
        if ($null -eq $entry)
        {
            continue
        }
        if ($OracleHome -and !(Test-OraclePathEqual -Path $entry.OracleHome -OtherPath $OracleHome))
        {
            continue
        }
        $ociDll = Join-Path -Path $entry.OracleHome -ChildPath 'bin\oci.dll'
        $ociExists = Test-Path -LiteralPath $ociDll -PathType Leaf
        [pscustomobject]@{
            HomeName = $entry.HomeName
            OracleHome = $entry.OracleHome
            RegistryKey = $entry.RegistryKey
            OciDllPath = $ociDll
            OciDllExists = $ociExists
            Version = $(if ($ociExists) { Get-OracleFileVersion -Path $ociDll })
        }
    }
}

function Test-OracleClientInstalled
{
    <#
    .SYNOPSIS
        Returns $true if an Oracle client of the given major version is registered at the given ORACLE_HOME and oci.dll exists.
    #>
    [CmdletBinding()]
    [OutputType([System.Boolean])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$OracleHome,

        [Parameter(Mandatory = $false)]
        [System.Int32]$MajorVersion = 19
    )

    foreach ($oraHome in @(Get-OracleClientHome -OracleHome $OracleHome))
    {
        if ($oraHome -and $oraHome.OciDllExists -and $oraHome.Version -and $oraHome.Version.Major -eq $MajorVersion)
        {
            return $true
        }
    }
    return $false
}

function Find-OracleClientSetup
{
    <#
    .SYNOPSIS
        Locates the Oracle 19c client installer in the package Files folder.

    .DESCRIPTION
        Supported layouts in Files:
          - Files\client\setup.exe           (WINDOWS.X64_193000_client.zip extracted into Files)
          - Files\setup.exe                  (content of the "client" folder copied directly into Files)
          - Files\WINDOWS.X64_193000_client.zip  (zip is verified and extracted to -ExtractPath at runtime)

        Returns a PSCustomObject with SetupPath, MediaRoot and Extracted ($true if the zip was extracted).
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$FilesPath,

        [Parameter(Mandatory = $true)]
        [System.String]$ExtractPath,

        [Parameter(Mandatory = $false)]
        [System.Management.Automation.SwitchParameter]$SkipHashCheck
    )

    # 1. Already extracted media.
    foreach ($candidate in @((Join-Path -Path $FilesPath -ChildPath 'client\setup.exe'), (Join-Path -Path $FilesPath -ChildPath 'setup.exe')))
    {
        if (Test-Path -LiteralPath $candidate -PathType Leaf)
        {
            Write-ADTLogEntry -Message "Found Oracle installer [$candidate]."
            return [pscustomobject]@{ SetupPath = $candidate; MediaRoot = (Split-Path -Path $candidate -Parent); Extracted = $false }
        }
    }

    # 2. Wrong media (image-based client home).
    if (Test-Path -LiteralPath (Join-Path -Path $FilesPath -ChildPath $Script:OracleClientHomeZipName) -PathType Leaf)
    {
        throw (New-OracleClientError -ExitCode 69006 -Message "Found [$Script:OracleClientHomeZipName] (image-based client home). This package needs the client installer [$Script:OracleClientZipName].")
    }

    # 3. Zip file.
    $zipPath = Join-Path -Path $FilesPath -ChildPath $Script:OracleClientZipName
    if (!(Test-Path -LiteralPath $zipPath -PathType Leaf))
    {
        throw (New-OracleClientError -ExitCode 69002 -Message "Oracle installer not found. Put [$Script:OracleClientZipName] or its extracted [client] folder into [$FilesPath].")
    }

    if ($SkipHashCheck)
    {
        Write-ADTLogEntry -Message "Skipping SHA256 check of [$zipPath]." -Severity 2
    }
    else
    {
        Write-ADTLogEntry -Message "Verifying SHA256 of [$zipPath]..."
        $hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
        if ($hash -ne $Script:OracleClientZipSha256)
        {
            throw (New-OracleClientError -ExitCode 69003 -Message "SHA256 of [$zipPath] is [$hash], expected [$Script:OracleClientZipSha256]. The download is corrupt or not the 19.3 client.")
        }
        Write-ADTLogEntry -Message 'SHA256 matches the value published by Oracle.' -Severity 0
    }

    if (Test-Path -LiteralPath $ExtractPath)
    {
        Remove-Item -LiteralPath $ExtractPath -Recurse -Force
    }
    Write-ADTLogEntry -Message "Extracting [$zipPath] to [$ExtractPath]..."
    Expand-OracleZip -ZipPath $zipPath -Destination $ExtractPath

    $setupPath = Join-Path -Path $ExtractPath -ChildPath 'client\setup.exe'
    if (!(Test-Path -LiteralPath $setupPath -PathType Leaf))
    {
        throw (New-OracleClientError -ExitCode 69002 -Message "The zip was extracted but [$setupPath] does not exist.")
    }
    return [pscustomobject]@{ SetupPath = $setupPath; MediaRoot = (Split-Path -Path $setupPath -Parent); Extracted = $true }
}

function Expand-OracleZip
{
    # Uses System.IO.Compression directly: much faster than Expand-Archive on Windows PowerShell 5.1 for a 1 GB zip.
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$ZipPath,

        [Parameter(Mandatory = $true)]
        [System.String]$Destination
    )

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $ZipPath).ProviderPath, $Destination)
}

function New-OracleClientResponseFile
{
    <#
    .SYNOPSIS
        Writes a silent-install response file for the Oracle 19c client.

    .DESCRIPTION
        Starts from -BaseResponseFile (an override in SupportFiles, or the media's own
        client\response\client_install.rsp), so the schema always matches the media. Every key in
        -Settings replaces the existing line of that key, or is appended if the key is missing.
        Comment lines are dropped to keep the file short.
    #>
    [CmdletBinding()]
    [OutputType([System.String])]
    param
    (
        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [System.String]$BaseResponseFile,

        [Parameter(Mandatory = $true)]
        [System.Collections.Specialized.OrderedDictionary]$Settings,

        [Parameter(Mandatory = $true)]
        [System.String]$Destination
    )

    $lines = [System.Collections.Generic.List[System.String]]::new()
    if ($BaseResponseFile -and (Test-Path -LiteralPath $BaseResponseFile -PathType Leaf))
    {
        Write-ADTLogEntry -Message "Using [$BaseResponseFile] as base response file."
        foreach ($line in (Get-Content -LiteralPath $BaseResponseFile))
        {
            if ($line -match '^\s*#' -or $line -match '^\s*$')
            {
                continue
            }
            $lines.Add($line.Trim())
        }
    }
    else
    {
        Write-ADTLogEntry -Message 'No base response file found, building the response file from the package defaults.' -Severity 2
    }

    foreach ($key in $Settings.Keys)
    {
        $newLine = "$key=$($Settings[$key])"
        $pattern = '^' + [System.Text.RegularExpressions.Regex]::Escape($key) + '\s*='
        $index = -1
        for ($i = 0; $i -lt $lines.Count; $i++)
        {
            if ($lines[$i] -match $pattern)
            {
                $index = $i
                break
            }
        }
        if ($index -ge 0)
        {
            $lines[$index] = $newLine
        }
        else
        {
            $lines.Add($newLine)
        }
    }

    $parent = Split-Path -Path $Destination -Parent
    if ($parent -and !(Test-Path -LiteralPath $parent))
    {
        $null = New-Item -Path $parent -ItemType Directory -Force
    }
    # OUI reads the file as ANSI; write it without a BOM.
    Set-Content -LiteralPath $Destination -Value $lines -Encoding Ascii
    foreach ($line in $lines)
    {
        $logLine = if ($line -match '(?i)password\s*=\s*\S') { ($line -replace '=.*$', '=********') } else { $line }
        Write-ADTLogEntry -Message "  rsp: $logLine"
    }
    return $Destination
}

function Get-OracleSetupArgumentList
{
    <#
    .SYNOPSIS
        Returns the command line arguments for a silent, synchronous run of the Oracle client setup.exe.
    #>
    [CmdletBinding()]
    [OutputType([System.String[]])]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$ResponseFile
    )

    # -waitforcompletion: setup.exe waits for the Java installer instead of returning at once.
    # -nowait:            do not wait for <Enter> at the end of the console session.
    # -noconsole:         no console window.
    # -ignorePrereqFailure: the 19.3 media predates Windows 11 / Server 2022 and would stop on INS-13001.
    return [System.String[]]@('-silent', '-nowait', '-noconsole', '-waitforcompletion', '-ignorePrereqFailure', '-responseFile', $ResponseFile)
}

function Invoke-OracleClientSetup
{
    <#
    .SYNOPSIS
        Runs the Oracle installer silently and checks that the client is installed afterwards.
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$SetupPath,

        [Parameter(Mandatory = $true)]
        [System.String]$ResponseFile,

        [Parameter(Mandatory = $true)]
        [System.String]$OracleHome,

        [Parameter(Mandatory = $false)]
        [System.TimeSpan]$Timeout = [System.TimeSpan]::FromMinutes(60)
    )

    # Exit code 6 = installed successfully, but some (ignored) prerequisite checks reported warnings.
    $spParams = @{
        FilePath = $SetupPath
        ArgumentList = (Get-OracleSetupArgumentList -ResponseFile $ResponseFile)
        WorkingDirectory = (Split-Path -Path $SetupPath -Parent)
        WindowStyle = 'Hidden'
        SuccessExitCodes = @(0, 6)
        RebootExitCodes = @(1641, 3010)
        Timeout = $Timeout
        PassThru = $true
    }
    $result = Start-ADTProcess @spParams
    if ($result -and $result.ExitCode -eq 6)
    {
        Write-ADTLogEntry -Message 'Oracle installer returned 6: installed with prerequisite warnings (see the installActions log).' -Severity 2
    }

    $ociDll = Join-Path -Path $OracleHome -ChildPath 'bin\oci.dll'
    if (!(Test-Path -LiteralPath $ociDll -PathType Leaf))
    {
        throw (New-OracleClientError -ExitCode 69005 -Message "Oracle installer finished, but [$ociDll] does not exist. Check the Oracle installActions log.")
    }
    Write-ADTLogEntry -Message "Verified [$ociDll]." -Severity 0
    return $result
}

function Copy-OracleNetworkConfig
{
    <#
    .SYNOPSIS
        Copies tnsnames.ora, sqlnet.ora, ldap.ora (any *.ora) from SupportFiles\network\admin to ORACLE_HOME\network\admin.
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$SourcePath,

        [Parameter(Mandatory = $true)]
        [System.String]$OracleHome
    )

    $files = @(Get-ChildItem -LiteralPath $SourcePath -Filter '*.ora' -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0)
    {
        Write-ADTLogEntry -Message "No *.ora files in [$SourcePath], network configuration left at Oracle defaults."
        return
    }
    $destination = Join-Path -Path $OracleHome -ChildPath 'network\admin'
    if (!(Test-Path -LiteralPath $destination))
    {
        $null = New-Item -Path $destination -ItemType Directory -Force
    }
    foreach ($file in $files)
    {
        Write-ADTLogEntry -Message "Copying [$($file.Name)] to [$destination]."
        Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
    }
}

function Copy-OracleInstallerLog
{
    <#
    .SYNOPSIS
        Copies the newest Oracle installer/deinstaller logs into the PSADT log folder, to keep everything in one place.
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$Destination,

        [Parameter(Mandatory = $false)]
        [System.DateTime]$Since = [System.DateTime]::MinValue,

        [Parameter(Mandatory = $false)]
        [System.String[]]$SearchPath = @(
            "$env:ProgramFiles\Oracle\Inventory\logs"
            "$env:SystemRoot\Temp"
            $env:TEMP
        )
    )

    try
    {
        $logs = foreach ($path in ($SearchPath | Where-Object { $_ } | Select-Object -Unique))
        {
            if (Test-Path -LiteralPath $path)
            {
                Get-ChildItem -LiteralPath $path -Recurse -File -Include 'installActions*.log', 'deinstall*.log', 'silentInstall*.log', 'oraInstall*.err', 'oraInstall*.out' -ErrorAction SilentlyContinue |
                    Where-Object { $_.LastWriteTime -ge $Since }
            }
        }
        $logs = @($logs | Sort-Object -Property LastWriteTime -Descending | Select-Object -First 10)
        if ($logs.Count -eq 0)
        {
            return
        }
        $target = Join-Path -Path $Destination -ChildPath 'OracleInstallerLogs'
        if (!(Test-Path -LiteralPath $target))
        {
            $null = New-Item -Path $target -ItemType Directory -Force
        }
        foreach ($log in $logs)
        {
            Copy-Item -LiteralPath $log.FullName -Destination $target -Force -ErrorAction SilentlyContinue
        }
        Write-ADTLogEntry -Message "Copied $($logs.Count) Oracle installer log(s) to [$target]."
    }
    catch
    {
        Write-ADTLogEntry -Message "Could not collect Oracle installer logs: $($_.Exception.Message)" -Severity 2
    }
}

function Invoke-OracleClientDeinstall
{
    <#
    .SYNOPSIS
        Removes an Oracle client home with Oracle's own deinstall tool, then cleans up leftovers.

    .DESCRIPTION
        1. deinstall.bat -silent -checkonly -o <dir>  writes a deinstall_<HomeName>.rsp for this home
        2. deinstall.bat -silent -paramfile <rsp>     removes the home
        3. leftovers (folder, registry key, PATH entry, Start menu folder) are removed
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$OracleHome,

        [Parameter(Mandatory = $true)]
        [System.String]$WorkingPath,

        [Parameter(Mandatory = $false)]
        [System.TimeSpan]$Timeout = [System.TimeSpan]::FromMinutes(30)
    )

    $oraHome = @(Get-OracleClientHome -OracleHome $OracleHome) | Select-Object -First 1
    $deinstallBat = Join-Path -Path $OracleHome -ChildPath 'deinstall\deinstall.bat'

    if (Test-Path -LiteralPath $deinstallBat -PathType Leaf)
    {
        if (Test-Path -LiteralPath $WorkingPath)
        {
            Remove-Item -LiteralPath $WorkingPath -Recurse -Force
        }
        $null = New-Item -Path $WorkingPath -ItemType Directory -Force

        # Step 1: generate the response file. Failure here is not fatal: step 2 falls back to plain -silent.
        $checkParams = @{
            FilePath = "$env:SystemRoot\System32\cmd.exe"
            ArgumentList = @('/c', 'call', $deinstallBat, '-silent', '-checkonly', '-o', $WorkingPath)
            WorkingDirectory = (Split-Path -Path $deinstallBat -Parent)
            CreateNoWindow = $true
            Timeout = $Timeout
            IgnoreExitCodes = '*'
            PassThru = $true
        }
        $null = Start-ADTProcess @checkParams

        $paramFile = Get-ChildItem -LiteralPath $WorkingPath -Filter 'deinstall_*.rsp' -File -Recurse -ErrorAction SilentlyContinue |
            Sort-Object -Property LastWriteTime -Descending | Select-Object -First 1

        # Step 2: remove the home.
        $deinstallArgs = if ($paramFile)
        {
            Write-ADTLogEntry -Message "Using deinstall response file [$($paramFile.FullName)]."
            @('/c', 'call', $deinstallBat, '-silent', '-paramfile', $paramFile.FullName)
        }
        else
        {
            Write-ADTLogEntry -Message 'deinstall -checkonly did not create a response file, running deinstall -silent.' -Severity 2
            @('/c', 'call', $deinstallBat, '-silent')
        }
        $runParams = @{
            FilePath = "$env:SystemRoot\System32\cmd.exe"
            ArgumentList = $deinstallArgs
            WorkingDirectory = $WorkingPath
            CreateNoWindow = $true
            Timeout = $Timeout
            SuccessExitCodes = @(0)
            RebootExitCodes = @(1641, 3010)
        }
        Start-ADTProcess @runParams
    }
    else
    {
        Write-ADTLogEntry -Message "[$deinstallBat] not found, removing leftovers only." -Severity 2
    }

    Remove-OracleClientLeftover -OracleHome $OracleHome -HomeName $(if ($oraHome) { $oraHome.HomeName }) -RegistryKey $(if ($oraHome) { $oraHome.RegistryKey })
}

function Remove-OracleClientLeftover
{
    <#
    .SYNOPSIS
        Removes what Oracle's deinstall tool tends to leave behind for one home.
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$OracleHome,

        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [System.String]$HomeName,

        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [System.String]$RegistryKey
    )

    # Registry key of the home.
    if ($RegistryKey -and (Test-Path -LiteralPath $RegistryKey))
    {
        Write-ADTLogEntry -Message "Removing leftover registry key [$RegistryKey]."
        Remove-ADTRegistryKey -LiteralPath $RegistryKey -Recurse
    }

    # Machine PATH entry of the home.
    $binPath = Join-Path -Path $OracleHome -ChildPath 'bin'
    $machinePath = [System.Environment]::GetEnvironmentVariable('Path', [System.EnvironmentVariableTarget]::Machine)
    if ($machinePath)
    {
        $entries = $machinePath.Split(';')
        $kept = @($entries | Where-Object { $_ -and !(Test-OraclePathEqual -Path $_ -OtherPath $binPath) })
        if ($kept.Count -ne @($entries | Where-Object { $_ }).Count)
        {
            Write-ADTLogEntry -Message "Removing [$binPath] from the machine PATH."
            Set-ADTEnvironmentVariable -Variable 'Path' -Value ($kept -join ';') -Target Machine
        }
    }

    # Start menu folder ("Oracle - OraClient19Home1").
    if ($HomeName)
    {
        $startMenu = Join-Path -Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs" -ChildPath "Oracle - $HomeName"
        if (Test-Path -LiteralPath $startMenu)
        {
            Remove-ADTFolder -LiteralPath $startMenu
        }
    }

    # Oracle home folder.
    if (Test-Path -LiteralPath $OracleHome)
    {
        Write-ADTLogEntry -Message "Removing leftover Oracle home folder [$OracleHome]."
        Remove-ADTFolder -LiteralPath $OracleHome
    }
}

function Remove-OracleEmptyFolder
{
    <#
    .SYNOPSIS
        Removes a folder and its empty parents up to (and including) -StopAt, but only while they are empty.
    #>
    [CmdletBinding()]
    param
    (
        [Parameter(Mandatory = $true)]
        [System.String]$Path,

        [Parameter(Mandatory = $true)]
        [System.String]$StopAt
    )

    $current = $Path
    while ($current -and (Test-Path -LiteralPath $current -PathType Container))
    {
        if (@(Get-ChildItem -LiteralPath $current -Force).Count -gt 0)
        {
            break
        }
        Write-ADTLogEntry -Message "Removing empty folder [$current]."
        Remove-Item -LiteralPath $current -Force
        if (Test-OraclePathEqual -Path $current -OtherPath $StopAt)
        {
            break
        }
        $current = Split-Path -Path $current -Parent
    }
}


##*===============================================
##* MARK: SCRIPT BODY
##*===============================================

# Announce successful importation of module.
Write-ADTLogEntry -Message "Module [$($MyInvocation.MyCommand.ScriptBlock.Module.Name)] imported successfully." -ScriptSection Initialization
