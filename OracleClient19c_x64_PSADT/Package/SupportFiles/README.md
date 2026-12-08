# SupportFiles

* `network\admin\*.ora` – copied to `<ORACLE_HOME>\network\admin` (optional).
* `client_install.rsp` – optional. If present, it is used as base response file instead of the media's
  `client\response\client_install.rsp`. `ORACLE_HOME`, `ORACLE_BASE`, `installType` and the built-in account
  are always set from `$oracleConfig` in `Invoke-AppDeployToolkit.ps1`; every other key comes from this file.

This README is removed from the built package.
