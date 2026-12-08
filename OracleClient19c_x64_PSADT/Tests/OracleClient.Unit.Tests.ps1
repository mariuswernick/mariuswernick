<#
    Unit tests for the Oracle 19c client package (Pester 5).
    Run on Windows PowerShell 5.1, PowerShell 7 on Windows, or PowerShell 7 on Linux/macOS:

        Invoke-Pester -Path .\Tests\OracleClient.Unit.Tests.ps1 -Output Detailed

    PSAppDeployToolkit itself is not needed: its functions are replaced by stubs/mocks.
#>

BeforeAll {
    $script:root = Split-Path -Path $PSScriptRoot -Parent
    $script:package = Join-Path -Path $root -ChildPath 'Package'
    $script:extension = Join-Path -Path $package -ChildPath 'PSAppDeployToolkit.Extensions\PSAppDeployToolkit.Extensions.psm1'
    $script:deployScript = Join-Path -Path $package -ChildPath 'Invoke-AppDeployToolkit.ps1'
    $script:detection = Join-Path -Path $root -ChildPath 'Detection\Detect-OracleClient19c.ps1'

    # Stubs for the PSADT functions the extension module calls (same parameter names as PSADT 4.1, so mocks can filter on them).
    $stubs = @{
        'Write-ADTLogEntry' = { param([System.String[]]$Message, [System.Nullable[System.UInt32]]$Severity, [System.String]$Source, [System.String]$ScriptSection, [switch]$PassThru) }
        'Start-ADTProcess' = { param([System.String]$FilePath, [System.String[]]$ArgumentList, [System.String]$WorkingDirectory, [System.Diagnostics.ProcessWindowStyle]$WindowStyle, [switch]$CreateNoWindow, [System.Int32[]]$SuccessExitCodes, [System.Int32[]]$RebootExitCodes, [System.String[]]$IgnoreExitCodes, [System.TimeSpan]$Timeout, [switch]$PassThru) }
        'Remove-ADTFolder' = { param([System.String[]]$Path, [System.String[]]$LiteralPath) }
        'Remove-ADTRegistryKey' = { param([System.String]$Path, [System.String]$LiteralPath, [switch]$Recurse) }
        'Set-ADTEnvironmentVariable' = { param([System.String]$Variable, [System.String]$Value, [System.EnvironmentVariableTarget]$Target) }
    }
    # Always use the stubs, even where the real PSAppDeployToolkit module is installed (no auto-loading of it).
    foreach ($name in $stubs.Keys)
    {
        Set-Item -Path "Function:\global:$name" -Value $stubs[$name]
    }
    Import-Module -Name $extension -Force -DisableNameChecking
    $script:moduleName = 'PSAppDeployToolkit.Extensions'

    function script:Get-ErrorExitCode([System.Management.Automation.ErrorRecord]$ErrorRecord)
    {
        return ([System.Runtime.InteropServices.ExternalException]$ErrorRecord.Exception).ErrorCode
    }
}

AfterAll {
    Remove-Module -Name PSAppDeployToolkit.Extensions -Force -ErrorAction SilentlyContinue
    foreach ($name in 'Write-ADTLogEntry', 'Start-ADTProcess', 'Remove-ADTFolder', 'Remove-ADTRegistryKey', 'Set-ADTEnvironmentVariable')
    {
        Remove-Item -Path "Function:\global:$name" -ErrorAction SilentlyContinue
    }
}

Describe 'Package scripts' {
    It '<_> has no syntax errors' -ForEach @(
        'Package\Invoke-AppDeployToolkit.ps1'
        'Package\PSAppDeployToolkit.Extensions\PSAppDeployToolkit.Extensions.psm1'
        'Detection\Detect-OracleClient19c.ps1'
        'Build-Package.ps1'
    ) {
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path -Path $root -ChildPath $_), [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }

    It 'Extensions manifest is valid and requires PSAppDeployToolkit 4.1.8' {
        $manifest = Import-PowerShellDataFile -Path (Join-Path -Path $package -ChildPath 'PSAppDeployToolkit.Extensions\PSAppDeployToolkit.Extensions.psd1')
        $manifest.RootModule | Should -Be 'PSAppDeployToolkit.Extensions.psm1'
        $manifest.RequiredModules[0].ModuleName | Should -Be 'PSAppDeployToolkit'
        $manifest.RequiredModules[0].ModuleVersion | Should -Be '4.1.8'
    }

    Context 'Invoke-AppDeployToolkit.ps1 settings' {
        BeforeAll {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($deployScript, [ref]$null, [ref]$null)
            function Get-HashtableValue([System.String]$VariableName, [System.String]$Key)
            {
                $assign = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq "`$$VariableName" }, $false) | Select-Object -First 1
                $hashtable = $assign.Right.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
                $pair = $hashtable.KeyValuePairs | Where-Object { $_.Item1.Value -eq $Key }
                return $pair.Item2.Extent.Text.Trim("'")
            }
        }

        It 'disables Zero-Config MSI by setting AppName' {
            Get-HashtableValue -VariableName 'adtSession' -Key 'AppName' | Should -Not -BeNullOrEmpty
        }

        It 'targets the same toolkit version as the manifest (4.1.8)' {
            Get-HashtableValue -VariableName 'adtSession' -Key 'DeployAppScriptVersion' | Should -Be '4.1.8'
        }

        It 'uses the same ORACLE_HOME as the detection script' {
            $deployHome = Get-HashtableValue -VariableName 'oracleConfig' -Key 'OracleHome'
            $detectionAst = [System.Management.Automation.Language.Parser]::ParseFile($detection, [ref]$null, [ref]$null)
            $param = $detectionAst.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'OracleHome' }
            $param.DefaultValue.Value | Should -Be $deployHome
        }

        It 'puts ORACLE_HOME below ORACLE_BASE and uses no spaces' {
            $base = Get-HashtableValue -VariableName 'oracleConfig' -Key 'OracleBase'
            $oraHome = Get-HashtableValue -VariableName 'oracleConfig' -Key 'OracleHome'
            $oraHome | Should -BeLike "$base\*"
            $oraHome | Should -Not -Match '\s'
        }

        It 'uses a valid Oracle install type' {
            Get-HashtableValue -VariableName 'oracleConfig' -Key 'InstallType' | Should -BeIn 'Administrator', 'Runtime', 'InstantClient', 'Custom'
        }
    }
}

Describe 'Test-OraclePathEqual' {
    It 'compares <a> and <b> as <expected>' -ForEach @(
        @{ a = 'C:\app\client\product\19.0.0\client_1'; b = 'c:\APP\client\product\19.0.0\client_1\'; expected = $true }
        @{ a = 'C:\app\client\product\19.0.0\client_1'; b = 'C:/app/client/product/19.0.0/client_1'; expected = $true }
        @{ a = 'C:\app\client\product\19.0.0\client_1'; b = 'C:\app\client\product\19.0.0\client_2'; expected = $false }
    ) {
        InModuleScope $moduleName -Parameters $_ {
            Test-OraclePathEqual -Path $a -OtherPath $b | Should -Be $expected
        }
    }
}

Describe 'New-OracleClientResponseFile' {
    BeforeAll {
        $settings = [ordered]@{
            'oracle.install.responseFileVersion' = '/oracle/install/rspfmt_clientinstall_response_schema_v19.0.0'
            'ORACLE_HOME' = 'C:\app\client\product\19.0.0\client_1'
            'ORACLE_BASE' = 'C:\app\client'
            'oracle.install.IsBuiltInAccount' = 'true'
            'oracle.install.client.installType' = 'Administrator'
        }
    }

    It 'replaces keys of the base file, keeps other keys and drops comments' {
        $base = Join-Path -Path $TestDrive -ChildPath 'base.rsp'
        Set-Content -LiteralPath $base -Value @(
            '#######################################'
            '# Oracle client response file'
            'oracle.install.responseFileVersion=/oracle/install/rspfmt_clientinstall_response_schema_v19.0.0'
            'UNIX_GROUP_NAME='
            'INVENTORY_LOCATION='
            'ORACLE_HOME='
            'ORACLE_BASE='
            'oracle.install.IsBuiltInAccount='
            'oracle.install.OracleHomeUserName='
            'oracle.install.OracleHomeUserPassword='
            ''
            'oracle.install.client.installType=InstantClient'
            'oracle.install.client.customComponents='
        )
        $out = Join-Path -Path $TestDrive -ChildPath 'out\client_install.rsp'

        $result = New-OracleClientResponseFile -BaseResponseFile $base -Settings $settings -Destination $out

        $result | Should -Be $out
        $lines = Get-Content -LiteralPath $out
        $lines | Should -Contain 'ORACLE_HOME=C:\app\client\product\19.0.0\client_1'
        $lines | Should -Contain 'ORACLE_BASE=C:\app\client'
        $lines | Should -Contain 'oracle.install.IsBuiltInAccount=true'
        $lines | Should -Contain 'oracle.install.client.installType=Administrator'
        $lines | Should -Contain 'oracle.install.OracleHomeUserName='
        $lines | Should -Contain 'oracle.install.client.customComponents='
        @($lines | Where-Object { $_ -like 'ORACLE_HOME=*' }).Count | Should -Be 1
        @($lines | Where-Object { $_ -like '#*' -or $_ -eq '' }).Count | Should -Be 0
    }

    It 'builds the file from the settings alone when there is no base file' {
        $out = Join-Path -Path $TestDrive -ChildPath 'nobase.rsp'
        New-OracleClientResponseFile -BaseResponseFile (Join-Path -Path $TestDrive -ChildPath 'missing.rsp') -Settings $settings -Destination $out
        $lines = Get-Content -LiteralPath $out
        $lines.Count | Should -Be 5
        $lines[0] | Should -Be 'oracle.install.responseFileVersion=/oracle/install/rspfmt_clientinstall_response_schema_v19.0.0'
    }

    It 'writes the file without a byte order mark' {
        $out = Join-Path -Path $TestDrive -ChildPath 'bom.rsp'
        New-OracleClientResponseFile -Settings $settings -Destination $out
        $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $out).ProviderPath)
        $bytes[0] | Should -Be ([System.Byte][System.Char]'o')
    }

    It 'never writes a password to the log' {
        Mock -ModuleName $moduleName Write-ADTLogEntry {}
        $out = Join-Path -Path $TestDrive -ChildPath 'pw.rsp'
        $pwSettings = [ordered]@{ 'oracle.install.OracleHomeUserPassword' = 'S3cret!' }
        New-OracleClientResponseFile -Settings $pwSettings -Destination $out
        Should -Invoke -ModuleName $moduleName Write-ADTLogEntry -ParameterFilter { $Message -like '*S3cret!*' } -Times 0 -Exactly
        Should -Invoke -ModuleName $moduleName Write-ADTLogEntry -ParameterFilter { $Message -like '*OracleHomeUserPassword=`*`*`*`*`*`*`*`*' } -Times 1 -Exactly
    }
}

Describe 'Get-OracleSetupArgumentList' {
    It 'runs setup.exe silently and synchronously with the response file' {
        $argList = Get-OracleSetupArgumentList -ResponseFile 'C:\Windows\Logs\Software\x.rsp'
        $argList | Should -Contain '-silent'
        $argList | Should -Contain '-waitforcompletion'
        $argList | Should -Contain '-nowait'
        $argList | Should -Contain '-noconsole'
        $argList | Should -Contain '-ignorePrereqFailure'
        $argList[[System.Array]::IndexOf($argList, '-responseFile') + 1] | Should -Be 'C:\Windows\Logs\Software\x.rsp'
    }
}

Describe 'Find-OracleClientSetup' {
    BeforeEach {
        $files = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString('N'))
        $null = New-Item -Path $files -ItemType Directory
        $extract = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString('N'))
    }

    It 'finds Files\client\setup.exe' {
        $null = New-Item -Path (Join-Path -Path $files -ChildPath 'client\setup.exe') -ItemType File -Force
        $result = Find-OracleClientSetup -FilesPath $files -ExtractPath $extract
        $result.SetupPath | Should -Be (Join-Path -Path $files -ChildPath 'client\setup.exe')
        $result.MediaRoot | Should -Be (Join-Path -Path $files -ChildPath 'client')
        $result.Extracted | Should -BeFalse
    }

    It 'finds Files\setup.exe' {
        $null = New-Item -Path (Join-Path -Path $files -ChildPath 'setup.exe') -ItemType File -Force
        (Find-OracleClientSetup -FilesPath $files -ExtractPath $extract).SetupPath | Should -Be (Join-Path -Path $files -ChildPath 'setup.exe')
    }

    It 'fails with 69002 when there is no installer' {
        $err = { Find-OracleClientSetup -FilesPath $files -ExtractPath $extract } | Should -Throw -PassThru
        Get-ErrorExitCode $err | Should -Be 69002
    }

    It 'fails with 69006 for the image-based client home zip' {
        $null = New-Item -Path (Join-Path -Path $files -ChildPath 'WINDOWS.X64_193000_client_home.zip') -ItemType File
        $err = { Find-OracleClientSetup -FilesPath $files -ExtractPath $extract } | Should -Throw -PassThru
        Get-ErrorExitCode $err | Should -Be 69006
    }

    Context 'with WINDOWS.X64_193000_client.zip' {
        BeforeEach {
            $mediaSource = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString('N'))
            $null = New-Item -Path (Join-Path -Path $mediaSource -ChildPath 'client\response') -ItemType Directory -Force
            Set-Content -LiteralPath (Join-Path -Path $mediaSource -ChildPath 'client\setup.exe') -Value 'fake'
            Set-Content -LiteralPath (Join-Path -Path $mediaSource -ChildPath 'client\response\client_install.rsp') -Value 'ORACLE_HOME='
            $zip = Join-Path -Path $files -ChildPath 'WINDOWS.X64_193000_client.zip'
            Compress-Archive -Path (Join-Path -Path $mediaSource -ChildPath 'client') -DestinationPath $zip
        }

        It 'fails with 69003 when the SHA256 does not match' {
            $err = { Find-OracleClientSetup -FilesPath $files -ExtractPath $extract } | Should -Throw -PassThru
            Get-ErrorExitCode $err | Should -Be 69003
            Test-Path -LiteralPath $extract | Should -BeFalse
        }

        It 'extracts the zip when the SHA256 matches' {
            Mock -ModuleName $moduleName Get-FileHash { [pscustomobject]@{ Hash = '3FA278FE33E0CD3BBED6C84F34B5698962C1FEEB74CCED1C9713435EBDB2A24F' } }
            $result = Find-OracleClientSetup -FilesPath $files -ExtractPath $extract
            $result.Extracted | Should -BeTrue
            $result.SetupPath | Should -Be (Join-Path -Path $extract -ChildPath 'client\setup.exe')
            Test-Path -LiteralPath (Join-Path -Path $extract -ChildPath 'client\response\client_install.rsp') | Should -BeTrue
        }

        It 'skips the SHA256 check with -SkipHashCheck and replaces an old extract folder' {
            $null = New-Item -Path (Join-Path -Path $extract -ChildPath 'old.txt') -ItemType File -Force
            $result = Find-OracleClientSetup -FilesPath $files -ExtractPath $extract -SkipHashCheck
            Test-Path -LiteralPath $result.SetupPath | Should -BeTrue
            Test-Path -LiteralPath (Join-Path -Path $extract -ChildPath 'old.txt') | Should -BeFalse
        }
    }
}

Describe 'Get-OracleClientHome / Test-OracleClientInstalled' {
    BeforeAll {
        $home19 = Join-Path -Path $TestDrive -ChildPath 'client_1'
        $home12 = Join-Path -Path $TestDrive -ChildPath 'client_12'
        foreach ($h in $home19, $home12)
        {
            $null = New-Item -Path (Join-Path -Path $h -ChildPath 'bin\oci.dll') -ItemType File -Force
        }
        $homeMissingDll = Join-Path -Path $TestDrive -ChildPath 'client_nodll'
        $null = New-Item -Path $homeMissingDll -ItemType Directory -Force
    }

    BeforeEach {
        Mock -ModuleName $moduleName Get-OracleHomeRegistryEntry {
            [pscustomobject]@{ KeyName = 'KEY_OraClient19Home1'; RegistryKey = 'HKLM:\SOFTWARE\ORACLE\KEY_OraClient19Home1'; HomeName = 'OraClient19Home1'; OracleHome = $home19 }
            [pscustomobject]@{ KeyName = 'KEY_OraClient12Home1'; RegistryKey = 'HKLM:\SOFTWARE\ORACLE\KEY_OraClient12Home1'; HomeName = 'OraClient12Home1'; OracleHome = $home12 }
            [pscustomobject]@{ KeyName = 'KEY_OraClient19Home2'; RegistryKey = 'HKLM:\SOFTWARE\ORACLE\KEY_OraClient19Home2'; HomeName = 'OraClient19Home2'; OracleHome = $homeMissingDll }
        }
        Mock -ModuleName $moduleName Get-OracleFileVersion {
            if ($Path -like '*client_12*') { [System.Version]'12.2.0.1' } else { [System.Version]'19.0.0.0' }
        }
    }

    It 'lists all registered homes' {
        @(Get-OracleClientHome).Count | Should -Be 3
    }

    It 'filters by ORACLE_HOME (case-insensitive, trailing slash)' {
        $result = @(Get-OracleClientHome -OracleHome ($home19.ToUpperInvariant() + '\'))
        if ($IsLinux -or $IsMacOS) { $result = @(Get-OracleClientHome -OracleHome ($home19 + '\')) }
        $result.Count | Should -Be 1
        $result[0].HomeName | Should -Be 'OraClient19Home1'
        $result[0].OciDllExists | Should -BeTrue
        $result[0].Version.Major | Should -Be 19
    }

    It 'returns <expected> for <name>' -ForEach @(
        @{ name = '19c home with oci.dll'; path = 'client_1'; expected = $true }
        @{ name = '12c home'; path = 'client_12'; expected = $false }
        @{ name = '19c home without oci.dll'; path = 'client_nodll'; expected = $false }
        @{ name = 'unregistered home'; path = 'client_x'; expected = $false }
    ) {
        Test-OracleClientInstalled -OracleHome (Join-Path -Path $TestDrive -ChildPath $path) | Should -Be $expected
    }

    It 'returns $false when no Oracle home is registered' {
        Mock -ModuleName $moduleName Get-OracleHomeRegistryEntry {}
        Test-OracleClientInstalled -OracleHome $home19 | Should -BeFalse
    }
}

Describe 'Invoke-OracleClientSetup' {
    BeforeAll {
        $oraHome = Join-Path -Path $TestDrive -ChildPath 'setup_home'
        $setup = Join-Path -Path $TestDrive -ChildPath 'media\client\setup.exe'
        $null = New-Item -Path $setup -ItemType File -Force
    }

    BeforeEach {
        if (Test-Path -LiteralPath $oraHome) { Remove-Item -LiteralPath $oraHome -Recurse -Force }
    }

    It 'starts setup.exe hidden, with the response file, 0/6 as success and a timeout' {
        Mock -ModuleName $moduleName Start-ADTProcess {
            $null = New-Item -Path (Join-Path -Path $oraHome -ChildPath 'bin\oci.dll') -ItemType File -Force
            [pscustomobject]@{ ExitCode = 0 }
        }
        $result = Invoke-OracleClientSetup -SetupPath $setup -ResponseFile 'C:\x.rsp' -OracleHome $oraHome -Timeout ([System.TimeSpan]::FromMinutes(5))
        $result.ExitCode | Should -Be 0
        Should -Invoke -ModuleName $moduleName Start-ADTProcess -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq $setup -and
            $ArgumentList -contains '-silent' -and
            $ArgumentList -contains 'C:\x.rsp' -and
            $WindowStyle -eq 'Hidden' -and
            $SuccessExitCodes -contains 0 -and $SuccessExitCodes -contains 6 -and
            $RebootExitCodes -contains 3010 -and
            $Timeout -eq [System.TimeSpan]::FromMinutes(5) -and
            $WorkingDirectory -eq (Split-Path -Path $setup -Parent)
        }
    }

    It 'logs a warning for exit code 6' {
        Mock -ModuleName $moduleName Write-ADTLogEntry {}
        Mock -ModuleName $moduleName Start-ADTProcess {
            $null = New-Item -Path (Join-Path -Path $oraHome -ChildPath 'bin\oci.dll') -ItemType File -Force
            [pscustomobject]@{ ExitCode = 6 }
        }
        $null = Invoke-OracleClientSetup -SetupPath $setup -ResponseFile 'C:\x.rsp' -OracleHome $oraHome
        Should -Invoke -ModuleName $moduleName Write-ADTLogEntry -ParameterFilter { $Severity -eq 2 -and $Message -like '*returned 6*' } -Times 1 -Exactly
    }

    It 'fails with 69005 when oci.dll is missing afterwards' {
        Mock -ModuleName $moduleName Start-ADTProcess { [pscustomobject]@{ ExitCode = 0 } }
        $err = { Invoke-OracleClientSetup -SetupPath $setup -ResponseFile 'C:\x.rsp' -OracleHome $oraHome } | Should -Throw -PassThru
        Get-ErrorExitCode $err | Should -Be 69005
    }

    It 'lets a failing installer error through' {
        Mock -ModuleName $moduleName Start-ADTProcess { throw [System.Runtime.InteropServices.ExternalException]::new('Execution failed with exit code [1].', 1) }
        { Invoke-OracleClientSetup -SetupPath $setup -ResponseFile 'C:\x.rsp' -OracleHome $oraHome } | Should -Throw '*exit code `[1`]*'
    }
}

Describe 'Invoke-OracleClientDeinstall' {
    BeforeEach {
        $oraHome = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString('N'))
        $work = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString('N'))
        $null = New-Item -Path (Join-Path -Path $oraHome -ChildPath 'deinstall\deinstall.bat') -ItemType File -Force
        Mock -ModuleName $moduleName Get-OracleClientHome { [pscustomobject]@{ HomeName = 'OraClient19Home1'; OracleHome = $oraHome; RegistryKey = 'HKLM:\SOFTWARE\ORACLE\KEY_OraClient19Home1' } }
        Mock -ModuleName $moduleName Remove-OracleClientLeftover {}
    }

    It 'generates a response file with -checkonly and deinstalls with -paramfile' {
        Mock -ModuleName $moduleName Start-ADTProcess {
            if ($ArgumentList -contains '-checkonly')
            {
                $outDir = $ArgumentList[[System.Array]::IndexOf([System.String[]]$ArgumentList, '-o') + 1]
                Set-Content -LiteralPath (Join-Path -Path $outDir -ChildPath 'deinstall_OraClient19Home1.rsp') -Value 'ORACLE_HOME=x'
                return [pscustomobject]@{ ExitCode = 0 }
            }
        }

        Invoke-OracleClientDeinstall -OracleHome $oraHome -WorkingPath $work

        $bat = Join-Path -Path $oraHome -ChildPath 'deinstall\deinstall.bat'
        Should -Invoke -ModuleName $moduleName Start-ADTProcess -Times 1 -Exactly -ParameterFilter {
            $FilePath -like '*cmd.exe' -and $ArgumentList[0] -eq '/c' -and $ArgumentList -contains $bat -and $ArgumentList -contains '-checkonly' -and $ArgumentList -contains '-silent' -and $IgnoreExitCodes -eq '*'
        }
        Should -Invoke -ModuleName $moduleName Start-ADTProcess -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -contains '-paramfile' -and $ArgumentList[-1] -like '*deinstall_OraClient19Home1.rsp' -and $ArgumentList -contains '-silent' -and $SuccessExitCodes -contains 0
        }
        Should -Invoke -ModuleName $moduleName Remove-OracleClientLeftover -Times 1 -Exactly -ParameterFilter {
            $OracleHome -eq $oraHome -and $HomeName -eq 'OraClient19Home1' -and $RegistryKey -eq 'HKLM:\SOFTWARE\ORACLE\KEY_OraClient19Home1'
        }
    }

    It 'falls back to deinstall -silent when -checkonly writes no response file' {
        Mock -ModuleName $moduleName Start-ADTProcess { [pscustomobject]@{ ExitCode = 0 } }
        Invoke-OracleClientDeinstall -OracleHome $oraHome -WorkingPath $work
        Should -Invoke -ModuleName $moduleName Start-ADTProcess -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -notcontains '-checkonly' -and $ArgumentList -notcontains '-paramfile' -and $ArgumentList[-1] -eq '-silent'
        }
    }

    It 'only cleans up leftovers when deinstall.bat is missing' {
        Mock -ModuleName $moduleName Start-ADTProcess {}
        Remove-Item -LiteralPath (Join-Path -Path $oraHome -ChildPath 'deinstall') -Recurse -Force
        Invoke-OracleClientDeinstall -OracleHome $oraHome -WorkingPath $work
        Should -Invoke -ModuleName $moduleName Start-ADTProcess -Times 0 -Exactly
        Should -Invoke -ModuleName $moduleName Remove-OracleClientLeftover -Times 1 -Exactly
    }

    It 'lets a failing deinstall error through' {
        Mock -ModuleName $moduleName Start-ADTProcess {
            if ($ArgumentList -notcontains '-checkonly') { throw [System.Runtime.InteropServices.ExternalException]::new('Execution failed with exit code [1].', 1) }
        }
        { Invoke-OracleClientDeinstall -OracleHome $oraHome -WorkingPath $work } | Should -Throw
        Should -Invoke -ModuleName $moduleName Remove-OracleClientLeftover -Times 0 -Exactly
    }
}

Describe 'Remove-OracleClientLeftover' {
    It 'removes the Oracle home folder and the Start menu folder' {
        $oraHome = Join-Path -Path $TestDrive -ChildPath 'leftover_home'
        $null = New-Item -Path (Join-Path -Path $oraHome -ChildPath 'bin') -ItemType Directory -Force
        Mock -ModuleName $moduleName Remove-ADTFolder {}
        Mock -ModuleName $moduleName Test-Path { Microsoft.PowerShell.Management\Test-Path @PesterBoundParameters }
        Mock -ModuleName $moduleName Test-Path { $true } -ParameterFilter { $LiteralPath -like '*Oracle - OraClient19Home1' }
        Remove-OracleClientLeftover -OracleHome $oraHome -HomeName 'OraClient19Home1'
        Should -Invoke -ModuleName $moduleName Remove-ADTFolder -ParameterFilter { $LiteralPath -eq $oraHome } -Times 1 -Exactly
        Should -Invoke -ModuleName $moduleName Remove-ADTFolder -ParameterFilter { $LiteralPath -like '*Start Menu*Oracle - OraClient19Home1' } -Times 1 -Exactly
    }
}

Describe 'Remove-OracleEmptyFolder' {
    It 'removes empty parents up to ORACLE_BASE' {
        $base = Join-Path -Path $TestDrive -ChildPath 'empty_base'
        $null = New-Item -Path (Join-Path -Path $base -ChildPath 'product\19.0.0') -ItemType Directory -Force
        Remove-OracleEmptyFolder -Path (Join-Path -Path $base -ChildPath 'product\19.0.0') -StopAt $base
        Test-Path -LiteralPath $base | Should -BeFalse
        Test-Path -LiteralPath $TestDrive | Should -BeTrue
    }

    It 'stops at the first folder that is not empty' {
        $base = Join-Path -Path $TestDrive -ChildPath 'used_base'
        $null = New-Item -Path (Join-Path -Path $base -ChildPath 'product\19.0.0') -ItemType Directory -Force
        $null = New-Item -Path (Join-Path -Path $base -ChildPath 'product\12.2.0\client_1\keep.txt') -ItemType File -Force
        Remove-OracleEmptyFolder -Path (Join-Path -Path $base -ChildPath 'product\19.0.0') -StopAt $base
        Test-Path -LiteralPath (Join-Path -Path $base -ChildPath 'product\19.0.0') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path -Path $base -ChildPath 'product\12.2.0\client_1\keep.txt') | Should -BeTrue
    }
}

Describe 'Copy-OracleNetworkConfig' {
    It 'copies *.ora files to ORACLE_HOME\network\admin' {
        $src = Join-Path -Path $TestDrive -ChildPath 'netsrc'
        $null = New-Item -Path $src -ItemType Directory -Force
        Set-Content -LiteralPath (Join-Path -Path $src -ChildPath 'tnsnames.ora') -Value 'ORCL=(DESCRIPTION=)'
        Set-Content -LiteralPath (Join-Path -Path $src -ChildPath 'sqlnet.ora') -Value 'NAMES.DIRECTORY_PATH=(TNSNAMES)'
        Set-Content -LiteralPath (Join-Path -Path $src -ChildPath 'README.md') -Value 'x'
        $oraHome = Join-Path -Path $TestDrive -ChildPath 'nethome'

        Copy-OracleNetworkConfig -SourcePath $src -OracleHome $oraHome

        Test-Path -LiteralPath (Join-Path -Path $oraHome -ChildPath 'network\admin\tnsnames.ora') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path -Path $oraHome -ChildPath 'network\admin\sqlnet.ora') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path -Path $oraHome -ChildPath 'network\admin\README.md') | Should -BeFalse
    }

    It 'does nothing when there are no *.ora files' {
        $oraHome = Join-Path -Path $TestDrive -ChildPath 'nethome2'
        Copy-OracleNetworkConfig -SourcePath (Join-Path -Path $TestDrive -ChildPath 'nothing') -OracleHome $oraHome
        Test-Path -LiteralPath $oraHome | Should -BeFalse
    }
}

Describe 'Detection script' {
    BeforeAll {
        . $detection
        $detHome = Join-Path -Path $TestDrive -ChildPath 'det_home'
        $null = New-Item -Path (Join-Path -Path $detHome -ChildPath 'bin\oci.dll') -ItemType File -Force
    }

    It 'detects a registered 19c home with oci.dll' {
        Mock Get-Item { [pscustomobject]@{ VersionInfo = [pscustomobject]@{ FileMajorPart = 19 } } }
        Test-OracleClient19c -OracleHome $detHome -MajorVersion 19 -RegisteredHomes @('C:\other', "$detHome\") | Should -BeTrue
    }

    It 'does not detect a 12c oci.dll' {
        Mock Get-Item { [pscustomobject]@{ VersionInfo = [pscustomobject]@{ FileMajorPart = 12 } } }
        Test-OracleClient19c -OracleHome $detHome -MajorVersion 19 -RegisteredHomes @($detHome) | Should -BeFalse
    }

    It 'does not detect an unregistered home' {
        Test-OracleClient19c -OracleHome $detHome -MajorVersion 19 -RegisteredHomes @('C:\other') | Should -BeFalse
    }

    It 'does not detect a home without oci.dll' {
        Test-OracleClient19c -OracleHome (Join-Path -Path $TestDrive -ChildPath 'nope') -MajorVersion 19 -RegisteredHomes @((Join-Path -Path $TestDrive -ChildPath 'nope')) | Should -BeFalse
    }
}
