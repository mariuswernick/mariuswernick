# Oracle Database 19c Client (19.3) x64 – PSAppDeployToolkit 4.1 package

Silent install, uninstall and repair of the **Oracle Database 19c Client for Microsoft Windows x64**
(`WINDOWS.X64_193000_client.zip`) with **PSAppDeployToolkit 4.1.8**, for Intune, ConfigMgr or any other
deployment tool.

```
OracleClient19c_x64_PSADT
├── Build-Package.ps1                 builds the deployable folder (PSADT template + this package + Oracle media)
├── Package\                          files laid over the PSADT 4.1.8 v4 template
│   ├── Invoke-AppDeployToolkit.ps1   install / uninstall / repair logic and settings ($oracleConfig)
│   ├── PSAppDeployToolkit.Extensions\  Oracle helper functions (response file, setup, deinstall, cleanup)
│   ├── Files\                        <- WINDOWS.X64_193000_client.zip (or the extracted client folder)
│   └── SupportFiles\network\admin\   <- optional tnsnames.ora / sqlnet.ora / ldap.ora
├── Detection\Detect-OracleClient19c.ps1   Intune / ConfigMgr detection script
└── Tests\                            Pester unit tests + Windows integration tests (fake Oracle media)
```

## Quick start

1. **Download** *Oracle Database 19c Client (19.3) for Microsoft Windows x64* from
   <https://www.oracle.com/database/technologies/oracle19c-windows-downloads.html> (Oracle account needed).
   Take **`WINDOWS.X64_193000_client.zip`** (1,043,502,535 bytes,
   SHA256 `3fa278fe33e0cd3bbed6c84f34b5698962c1feeb74cced1c9713435ebdb2a24f`), **not** `..._client_home.zip`.
2. **Build** on a Windows machine with internet access (PowerShell Gallery):
   ```powershell
   .\Build-Package.ps1 -OracleMediaPath 'D:\Downloads\WINDOWS.X64_193000_client.zip'
   # or extract the zip into the package at build time (no extraction on the client, faster install):
   .\Build-Package.ps1 -OracleMediaPath 'D:\Downloads\WINDOWS.X64_193000_client.zip' -ExtractMedia
   ```
   Result: `.\out\OracleClient19c_x64\`.
3. Optional: put `tnsnames.ora` / `sqlnet.ora` into `out\OracleClient19c_x64\SupportFiles\network\admin\`.
4. **Test locally** in an elevated prompt (VM or Windows Sandbox):
   ```powershell
   .\Invoke-AppDeployToolkit.exe -DeploymentType Install -DeployMode Silent
   .\Invoke-AppDeployToolkit.exe -DeploymentType Uninstall -DeployMode Silent
   ```

## Intune (Win32 app)

| Setting | Value |
|---|---|
| Package | `IntuneWinAppUtil.exe -c out\OracleClient19c_x64 -s Invoke-AppDeployToolkit.exe -o out` |
| Install command | `Invoke-AppDeployToolkit.exe -DeploymentType Install -DeployMode Silent` |
| Uninstall command | `Invoke-AppDeployToolkit.exe -DeploymentType Uninstall -DeployMode Silent` |
| Install behavior | System |
| Device restart behavior | Determine behavior based on return codes |
| Return codes | 0 success, 3010 soft reboot, 1641 hard reboot (defaults) |
| Detection | Custom script `Detection\Detect-OracleClient19c.ps1` (alternative: file `C:\app\client\product\19.0.0\client_1\bin\oci.dll` exists) |
| Requirements | Windows x64, ≥ 6 GB free disk space |

Use `-DeployMode Auto` instead of `Silent` if users should see the PSADT progress window and the
"close sqlplus" prompt on uninstall.

## ConfigMgr

Script installer, same command lines, detection method *Use a custom script* (PowerShell) with
`Detect-OracleClient19c.ps1`. Run as *Install for system*, *whether or not a user is logged on*.

## Settings (`$oracleConfig` in `Invoke-AppDeployToolkit.ps1`)

| Key | Default | Meaning |
|---|---|---|
| `OracleBase` | `C:\app\client` | `ORACLE_BASE` |
| `OracleHome` | `C:\app\client\product\19.0.0\client_1` | `ORACLE_HOME` – keep `Detection\Detect-OracleClient19c.ps1` in step |
| `InstallType` | `Administrator` | `Administrator`, `Runtime`, `InstantClient` or `Custom` |
| `CustomComponents` | empty | Components for `Custom`, e.g. `"oracle.sqlplus:19.0.0.0.0","oracle.rdbms.oci:19.0.0.0.0","oracle.network.client:19.0.0.0.0","oracle.odbc:19.0.0.0.0"` |
| `TnsAdmin` | empty | Sets machine-wide `TNS_ADMIN` (e.g. a central share) |
| `ExtractPath` | `C:\OraClient19c_Setup` | Where a zip in `Files` is extracted (short path on purpose) |
| `SkipHashCheck` | `$false` | Skip the SHA256 check of the zip |
| `RequiredDiskSpaceMB` | `6144` | Free space checked before installing |
| `SetupTimeoutMinutes` / `DeinstallTimeoutMinutes` | `60` / `30` | Stop the Oracle tools if they hang |

`AppProcessesToClose` (in `$adtSession`) lists the tools to close before uninstall/repair; every process running
from the Oracle home is added automatically.

## What the package does

**Install**
1. Checks for 64-bit Windows and free disk space.
2. Skips setup if a 19c client is already registered at `OracleHome` and `bin\oci.dll` exists (re-runs are safe).
3. Stops with 69001 if `OracleHome` exists, is not empty and is not a registered Oracle home (no blind deletes).
4. Finds the installer: `Files\client\setup.exe`, `Files\setup.exe`, or `Files\WINDOWS.X64_193000_client.zip`
   (SHA256 checked against Oracle's value, extracted to `ExtractPath`, removed afterwards).
5. Builds the response file from the media's own `client\response\client_install.rsp`
   (or `SupportFiles\client_install.rsp` if you add one) and sets `ORACLE_HOME`, `ORACLE_BASE`,
   `installType` and the Windows built-in account. Saved as
   `C:\Windows\Logs\Software\Oracle_DatabaseClient_19.3.0_x64_client_install.rsp`.
6. Runs `setup.exe -silent -nowait -noconsole -waitforcompletion -ignorePrereqFailure -responseFile <rsp>`.
   Exit code 6 (installed with prerequisite warnings, e.g. INS-13001 on Windows 11 / Server 2022) counts as success.
7. Checks that `<OracleHome>\bin\oci.dll` exists, copies `SupportFiles\network\admin\*.ora`, sets `TNS_ADMIN` if configured.
8. Copies the Oracle installer logs to `C:\Windows\Logs\Software\OracleInstallerLogs`.

**Uninstall**
1. Closes `sqlplus`, `sqlldr`, `tnsping` and anything running from the Oracle home (60 s countdown).
2. `deinstall.bat -silent -checkonly -o C:\OraClient19c_Deinstall` writes a response file for the home, then
   `deinstall.bat -silent -paramfile <rsp>` removes it (falls back to `deinstall.bat -silent`).
3. Removes leftovers: Oracle home folder, `HKLM\SOFTWARE\ORACLE\KEY_<home>`, the `bin` entry in the machine PATH,
   the Start menu folder, `TNS_ADMIN` (only if this package set it), and empty parent folders up to `ORACLE_BASE`.

**Repair** – uninstall + install (the Oracle client has no in-place repair).

## Exit codes

| Code | Meaning |
|---|---|
| 0 / 3010 / 1641 | Success / success, reboot needed |
| 60001 | Unhandled error, see `C:\Windows\Logs\Software\Oracle_DatabaseClient_19.3.0_x64_PSAppDeployToolkit_*.log` |
| 60008 | PSADT module could not be loaded |
| 69001 | `OracleHome` exists but is not a registered Oracle home |
| 69002 | Oracle installer not found in `Files` |
| 69003 | SHA256 of the zip does not match Oracle's value |
| 69004 | Not a 64-bit Windows |
| 69005 | Setup finished but `oci.dll` is missing |
| 69006 | `WINDOWS.X64_193000_client_home.zip` (image) supplied instead of the client installer |
| other | Exit code of Oracle `setup.exe` / `deinstall.bat` |

## Tests

```powershell
# Unit tests – any OS, PowerShell 5.1 or 7, no PSADT needed
Invoke-Pester -Path .\Tests\OracleClient.Unit.Tests.ps1 -Output Detailed

# Integration tests – Windows, elevated Windows PowerShell 5.1, changes the machine (use a VM / Sandbox)
# Builds the package with the real PSADT 4.1.8 and runs install / reinstall / repair / uninstall and the
# error paths against a fake Oracle setup.exe + deinstall.bat (Tests\Integration).
Invoke-Pester -Path .\Tests\Integration\Package.Integration.Tests.ps1 -Output Detailed
```

The GitHub Actions workflow `.github/workflows/oracle-client-19c-psadt.yml` runs PSScriptAnalyzer, the unit
tests (5.1 and 7) and the integration tests on `windows-latest`.

The Oracle media itself cannot be used in CI (Oracle licence, download needs a login), so the integration tests
use a stand-in installer that checks the command line and response file and lays down what the real installer
does (registry key, `oci.dll` 19.x, `deinstall.bat`, PATH, Start menu). **Do one run with the real Oracle zip on a
test VM before rolling out**, and check `C:\Windows\Logs\Software` afterwards.

## Notes

* Oracle's licence applies to the client media. Do not commit the zip to a repository.
* The 19.3 base release has no patches. For production, consider applying the latest 19c client Release Update
  (via OPatch, from My Oracle Support) or a newer client home.
* The 64-bit client does not install 32-bit OCI/ODBC for 32-bit applications; those need the 32-bit client
  (`NT_193000_client.zip`) in its own Oracle home.
