<#
    End-to-end tests of the built package with the real PSAppDeployToolkit 4.1.8 and a fake Oracle installer.

    Needs: Windows, an elevated Windows PowerShell 5.1, Pester 5, internet access to the PowerShell Gallery
    (or PSAppDeployToolkit 4.1.8 already installed). Changes the machine (C:\app\client, HKLM\SOFTWARE\ORACLE,
    machine PATH): run it in a VM, Windows Sandbox or CI runner, not on a workstation that has an Oracle client.

        Invoke-Pester -Path .\Tests\Integration\Package.Integration.Tests.ps1 -Output Detailed
#>

BeforeDiscovery {
    $script:isWindowsAdmin = $false
    if ($env:OS -eq 'Windows_NT')
    {
        $principal = [System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()
        $script:isWindowsAdmin = $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

Describe 'Oracle 19c client package (PSADT, fake Oracle media)' -Skip:(!$isWindowsAdmin) {
    BeforeAll {
        $root = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
        $script:oracleBase = 'C:\app\client'
        $script:oracleHome = 'C:\app\client\product\19.0.0\client_1'
        $script:fakeLog = 'C:\FakeOracleTest'
        $script:psadtLogDir = "$env:SystemRoot\Logs\Software"
        $script:detection = Join-Path -Path $root -ChildPath 'Detection\Detect-OracleClient19c.ps1'

        foreach ($path in $fakeLog, $oracleBase, 'C:\OraPkgTest', 'C:\OraClient19c_Setup')
        {
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
        }
        $null = New-Item -Path $fakeLog -ItemType Directory -Force

        # Build the package and drop the fake media + a tnsnames.ora into it.
        $script:pkg = & (Join-Path -Path $root -ChildPath 'Build-Package.ps1') -OutputPath 'C:\OraPkgTest' -Name 'OracleClient19c_x64' | Select-Object -Last 1
        $script:filesDir = Join-Path -Path $pkg -ChildPath 'Files'
        $script:mediaDir = Join-Path -Path $filesDir -ChildPath 'client'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path -Path $PSScriptRoot -ChildPath 'New-FakeOracleMedia.ps1') -Destination $mediaDir | Out-Host
        Set-Content -LiteralPath (Join-Path -Path $pkg -ChildPath 'SupportFiles\network\admin\tnsnames.ora') -Value 'ORCL = (DESCRIPTION = (ADDRESS = (PROTOCOL = TCP)(HOST = db.example.com)(PORT = 1521))(CONNECT_DATA = (SERVICE_NAME = ORCL)))'

        function script:Invoke-Package([System.String]$DeploymentType)
        {
            $process = Start-Process -FilePath (Join-Path -Path $pkg -ChildPath 'Invoke-AppDeployToolkit.exe') -ArgumentList "-DeploymentType $DeploymentType -DeployMode Silent" -Wait -PassThru -WindowStyle Hidden
            Write-Host "Invoke-AppDeployToolkit.exe -DeploymentType $DeploymentType -> exit code $($process.ExitCode)"
            return $process.ExitCode
        }

        function script:Invoke-Detection
        {
            $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $detection
            return ($output -join '')
        }

        function script:Get-SetupCallCount
        {
            $log = Join-Path -Path $fakeLog -ChildPath 'setup-calls.log'
            if (Test-Path -LiteralPath $log) { return @(Get-Content -LiteralPath $log).Count }
            return 0
        }

        function script:Set-FakeExitCode([System.Int32]$Code)
        {
            Set-Content -LiteralPath (Join-Path -Path $fakeLog -ChildPath 'exitcode.txt') -Value $Code
        }

        function script:Test-OracleRegistryKey
        {
            $hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
            try { return $null -ne $hklm.OpenSubKey('SOFTWARE\ORACLE\KEY_OraClient19Home1') } finally { $hklm.Dispose() }
        }

        function script:Test-MachinePathHasOracle
        {
            $machinePath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
            return @($machinePath.Split(';') | Where-Object { $_.TrimEnd('\') -ieq "$oracleHome\bin" }).Count -gt 0
        }
    }

    AfterAll {
        # Leave the machine clean even if a test failed half-way.
        $hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
        try { $hklm.DeleteSubKeyTree('SOFTWARE\ORACLE\KEY_OraClient19Home1', $false) } finally { $hklm.Dispose() }
        if (Test-Path -LiteralPath $oracleBase) { Remove-Item -LiteralPath $oracleBase -Recurse -Force }
    }

    Context 'Build' {
        It 'produced a PSADT 4.1.8 package with the Oracle extension' {
            Test-Path -LiteralPath (Join-Path -Path $pkg -ChildPath 'Invoke-AppDeployToolkit.exe') | Should -BeTrue
            (Import-PowerShellDataFile -Path (Join-Path -Path $pkg -ChildPath 'PSAppDeployToolkit\PSAppDeployToolkit.psd1')).ModuleVersion | Should -Be '4.1.8'
            Get-Content -LiteralPath (Join-Path -Path $pkg -ChildPath 'PSAppDeployToolkit.Extensions\PSAppDeployToolkit.Extensions.psm1') -Raw | Should -Match 'function Invoke-OracleClientSetup'
            Get-Content -LiteralPath (Join-Path -Path $pkg -ChildPath 'Invoke-AppDeployToolkit.ps1') -Raw | Should -Match 'Install-OracleClientCore'
            Get-ChildItem -LiteralPath $pkg -Recurse -Filter 'README.md' | Should -BeNullOrEmpty
        }

        It 'fake media has an oci.dll with file version 19' {
            (Get-Item -LiteralPath (Join-Path -Path $mediaDir -ChildPath 'stage\oci.dll')).VersionInfo.FileMajorPart | Should -Be 19
        }
    }

    Context 'Install' {
        BeforeAll {
            Set-FakeExitCode 0
            $script:installExit = Invoke-Package Install
        }

        It 'exits with 0' { $installExit | Should -Be 0 }
        It 'is detected by the detection script' { Invoke-Detection | Should -Be 'Detected' }
        It 'called setup.exe once, silently and with an absolute response file' {
            Get-SetupCallCount | Should -Be 1
            $call = Get-Content -LiteralPath (Join-Path -Path $fakeLog -ChildPath 'setup-calls.log') | Select-Object -Last 1
            $call | Should -Match '-silent \| -nowait \| -noconsole \| -waitforcompletion \| -ignorePrereqFailure \| -responseFile \| C:\\'
        }
        It 'wrote the response file into the PSADT log folder' {
            $rsp = Join-Path -Path $psadtLogDir -ChildPath 'Oracle_DatabaseClient_19.3.0_x64_client_install.rsp'
            $content = Get-Content -LiteralPath $rsp
            $content | Should -Contain "ORACLE_HOME=$oracleHome"
            $content | Should -Contain "ORACLE_BASE=$oracleBase"
            $content | Should -Contain 'oracle.install.client.installType=Administrator'
            $content | Should -Contain 'oracle.install.client.schedulerAgentHostName='
        }
        It 'copied tnsnames.ora into network\admin' {
            Get-Content -LiteralPath "$oracleHome\network\admin\tnsnames.ora" -Raw | Should -Match 'db\.example\.com'
        }
        It 'wrote a PSADT log and copied the Oracle installer log next to it' {
            Get-ChildItem -LiteralPath $psadtLogDir -Filter 'Oracle_DatabaseClient_19.3.0_x64_*Install*.log' | Should -Not -BeNullOrEmpty
            Get-ChildItem -LiteralPath (Join-Path -Path $psadtLogDir -ChildPath 'OracleInstallerLogs') -Filter 'installActions*.log' | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Install again (idempotent)' {
        It 'exits with 0 without running setup.exe again' {
            Invoke-Package Install | Should -Be 0
            Get-SetupCallCount | Should -Be 1
        }
    }

    Context 'Repair' {
        It 'removes and reinstalls the client' {
            Invoke-Package Repair | Should -Be 0
            Get-SetupCallCount | Should -Be 2
            Invoke-Detection | Should -Be 'Detected'
            Get-Content -LiteralPath (Join-Path -Path $fakeLog -ChildPath 'deinstall-calls.log') | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Uninstall' {
        BeforeAll {
            $script:uninstallExit = Invoke-Package Uninstall
        }

        It 'exits with 0' { $uninstallExit | Should -Be 0 }
        It 'is no longer detected' { Invoke-Detection | Should -BeNullOrEmpty }
        It 'ran deinstall.bat with -checkonly and then with -paramfile' {
            $calls = Get-Content -LiteralPath (Join-Path -Path $fakeLog -ChildPath 'deinstall-calls.log')
            ($calls | Select-Object -Last 2)[0] | Should -Match '-silent -checkonly -o C:\\OraClient19c_Deinstall'
            ($calls | Select-Object -Last 1) | Should -Match '-silent -paramfile C:\\OraClient19c_Deinstall\\deinstall_OraClient19Home1\.rsp'
        }
        It 'removed the registry key' { Test-OracleRegistryKey | Should -BeFalse }
        It 'removed the leftovers the deinstall tool left behind' {
            Test-Path -LiteralPath $oracleHome | Should -BeFalse
            Test-MachinePathHasOracle | Should -BeFalse
            Test-Path -LiteralPath "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Oracle - OraClient19Home1" | Should -BeFalse
        }
        It 'removed the empty ORACLE_BASE and the deinstall working folder' {
            Test-Path -LiteralPath $oracleBase | Should -BeFalse
            Test-Path -LiteralPath 'C:\OraClient19c_Deinstall' | Should -BeFalse
        }
        It 'exits with 0 when run again with nothing installed' {
            Invoke-Package Uninstall | Should -Be 0
        }
    }

    Context 'Installer exit codes' {
        AfterEach {
            Set-FakeExitCode 0
            $null = Invoke-Package Uninstall
        }

        It 'treats exit code 6 (prerequisite warnings) as success' {
            Set-FakeExitCode 6
            Invoke-Package Install | Should -Be 0
            Invoke-Detection | Should -Be 'Detected'
        }

        It 'passes a failing installer exit code (1) through' {
            Set-FakeExitCode 1
            Invoke-Package Install | Should -Be 1
            Invoke-Detection | Should -BeNullOrEmpty
        }
    }

    Context 'Pre-checks' {
        It 'fails with 69001 when ORACLE_HOME exists but is not an Oracle home' {
            $null = New-Item -Path "$oracleHome\something.txt" -ItemType File -Force
            try
            {
                Invoke-Package Install | Should -Be 69001
                Test-Path -LiteralPath "$oracleHome\something.txt" | Should -BeTrue
            }
            finally
            {
                Remove-Item -LiteralPath $oracleBase -Recurse -Force
            }
        }

        It 'fails with 69002 when Files holds no Oracle installer' {
            Rename-Item -LiteralPath $mediaDir -NewName 'client_hidden'
            try
            {
                Invoke-Package Install | Should -Be 69002
            }
            finally
            {
                Rename-Item -LiteralPath (Join-Path -Path $filesDir -ChildPath 'client_hidden') -NewName 'client'
            }
        }
    }

    Context 'Installer as zip in Files' {
        BeforeAll {
            $script:zip = Join-Path -Path $filesDir -ChildPath 'WINDOWS.X64_193000_client.zip'
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $staging = 'C:\OraPkgTest\zipstaging'
            $null = New-Item -Path $staging -ItemType Directory -Force
            Copy-Item -LiteralPath $mediaDir -Destination $staging -Recurse
            [System.IO.Compression.ZipFile]::CreateFromDirectory($staging, $zip)
            Rename-Item -LiteralPath $mediaDir -NewName 'client_hidden'
            $script:deployScript = Join-Path -Path $pkg -ChildPath 'Invoke-AppDeployToolkit.ps1'
            $script:originalScript = Get-Content -LiteralPath $deployScript -Raw
        }

        AfterAll {
            Set-Content -LiteralPath $deployScript -Value $originalScript -NoNewline -Encoding UTF8
            Remove-Item -LiteralPath $zip -Force
            Rename-Item -LiteralPath (Join-Path -Path $filesDir -ChildPath 'client_hidden') -NewName 'client'
            $null = Invoke-Package Uninstall
        }

        It 'fails with 69003 when the zip is not the original Oracle download' {
            Invoke-Package Install | Should -Be 69003
            Test-Path -LiteralPath 'C:\OraClient19c_Setup' | Should -BeFalse
        }

        It 'installs from the zip with SkipHashCheck and removes the extracted media' {
            Set-Content -LiteralPath $deployScript -Value ($originalScript -replace 'SkipHashCheck = \$false', 'SkipHashCheck = $true') -NoNewline -Encoding UTF8
            Invoke-Package Install | Should -Be 0
            Invoke-Detection | Should -Be 'Detected'
            Test-Path -LiteralPath 'C:\OraClient19c_Setup' | Should -BeFalse
        }
    }
}
