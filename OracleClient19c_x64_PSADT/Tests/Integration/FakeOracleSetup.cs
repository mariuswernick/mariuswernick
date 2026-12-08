// Stand-in for the Oracle 19c client setup.exe, used only by the integration tests.
// It validates the command line and the response file the package passes, then lays down
// what the real installer leaves behind that the package relies on:
//   <ORACLE_HOME>\bin\oci.dll (file version 19.3), <ORACLE_HOME>\deinstall\deinstall.bat,
//   HKLM\SOFTWARE\ORACLE\KEY_OraClient19Home1, ORACLE_HOME\bin in the machine PATH,
//   a Start menu folder and an installActions log in the Oracle inventory.
// Exit code: 0, or the number in C:\FakeOracleTest\exitcode.txt (6 = success with warnings,
// anything else = failure without installing).
using System;
using System.Collections.Generic;
using System.IO;
using Microsoft.Win32;

public static class FakeOracleSetup
{
    const string HomeName = "OraClient19Home1";
    const string LogDir = @"C:\FakeOracleTest";

    static int Fail(int code, string message)
    {
        File.AppendAllText(Path.Combine(LogDir, "setup-errors.log"), DateTime.Now.ToString("s") + " " + code + " " + message + Environment.NewLine);
        Console.Error.WriteLine(message);
        return code;
    }

    public static int Main(string[] args)
    {
        Directory.CreateDirectory(LogDir);
        File.AppendAllText(Path.Combine(LogDir, "setup-calls.log"), DateTime.Now.ToString("s") + " " + string.Join(" | ", args) + Environment.NewLine);

        var list = new List<string>(args);
        foreach (var required in new[] { "-silent", "-nowait", "-noconsole", "-waitforcompletion", "-responseFile" })
        {
            if (!list.Contains(required)) return Fail(254, "missing argument " + required);
        }
        int index = list.IndexOf("-responseFile");
        if (index + 1 >= list.Count) return Fail(254, "no value for -responseFile");
        string rsp = list[index + 1];
        if (!Path.IsPathRooted(rsp) || !File.Exists(rsp)) return Fail(253, "response file not found or not absolute: " + rsp);

        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var raw in File.ReadAllLines(rsp))
        {
            var line = raw.Trim();
            if (line.Length == 0 || line.StartsWith("#")) continue;
            int eq = line.IndexOf('=');
            if (eq <= 0) return Fail(252, "invalid response file line: " + line);
            string key = line.Substring(0, eq);
            if (values.ContainsKey(key)) return Fail(252, "duplicate key: " + key);
            values[key] = line.Substring(eq + 1);
        }

        string value;
        if (!values.TryGetValue("oracle.install.responseFileVersion", out value) || value != "/oracle/install/rspfmt_clientinstall_response_schema_v19.0.0")
            return Fail(251, "wrong responseFileVersion");
        if (!values.TryGetValue("oracle.install.client.installType", out value) || Array.IndexOf(new[] { "Administrator", "Runtime", "InstantClient", "Custom" }, value) < 0)
            return Fail(251, "wrong installType");
        if (!values.TryGetValue("oracle.install.IsBuiltInAccount", out value) || value != "true")
            return Fail(251, "IsBuiltInAccount must be true");
        string oracleHome, oracleBase;
        if (!values.TryGetValue("ORACLE_HOME", out oracleHome) || oracleHome.Length == 0) return Fail(251, "ORACLE_HOME empty");
        if (!values.TryGetValue("ORACLE_BASE", out oracleBase) || oracleBase.Length == 0) return Fail(251, "ORACLE_BASE empty");
        if (!oracleHome.StartsWith(oracleBase.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase)) return Fail(251, "ORACLE_HOME not below ORACLE_BASE");
        if (Directory.Exists(oracleHome) && Directory.GetFileSystemEntries(oracleHome).Length > 0) return Fail(250, "[INS-32016] ORACLE_HOME is not empty");

        int exitCode = 0;
        string exitFile = Path.Combine(LogDir, "exitcode.txt");
        if (File.Exists(exitFile)) exitCode = int.Parse(File.ReadAllText(exitFile).Trim());
        if (exitCode != 0 && exitCode != 6) return Fail(exitCode, "simulated installer failure");

        string stage = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "stage");
        Directory.CreateDirectory(Path.Combine(oracleHome, "bin"));
        Directory.CreateDirectory(Path.Combine(oracleHome, "network", "admin"));
        Directory.CreateDirectory(Path.Combine(oracleHome, "deinstall"));
        File.Copy(Path.Combine(stage, "oci.dll"), Path.Combine(oracleHome, "bin", "oci.dll"), true);
        File.Copy(Path.Combine(stage, "deinstall.bat"), Path.Combine(oracleHome, "deinstall", "deinstall.bat"), true);
        File.WriteAllText(Path.Combine(oracleHome, "network", "admin", "README.txt"), "Oracle Net configuration");

        using (var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
        using (var key = hklm.CreateSubKey(@"SOFTWARE\ORACLE\KEY_" + HomeName))
        {
            key.SetValue("ORACLE_HOME", oracleHome);
            key.SetValue("ORACLE_HOME_NAME", HomeName);
            key.SetValue("ORACLE_BASE", oracleBase);
        }

        string bin = Path.Combine(oracleHome, "bin");
        string path = Environment.GetEnvironmentVariable("Path", EnvironmentVariableTarget.Machine) ?? "";
        Environment.SetEnvironmentVariable("Path", bin + ";" + path, EnvironmentVariableTarget.Machine);

        string startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms), "Oracle - " + HomeName);
        Directory.CreateDirectory(startMenu);
        File.WriteAllText(Path.Combine(startMenu, "SQL Plus.txt"), "shortcut placeholder");

        string inventoryLogs = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Oracle\Inventory\logs");
        Directory.CreateDirectory(inventoryLogs);
        File.WriteAllText(Path.Combine(inventoryLogs, "installActions" + DateTime.Now.ToString("yyyy-MM-dd_hh-mm-ss") + "PM.log"), "INFO: Fake Oracle installation of " + oracleHome + " finished with " + exitCode);

        return exitCode;
    }
}
