# Oracle Net configuration (optional)

Every `*.ora` file in this folder (`tnsnames.ora`, `sqlnet.ora`, `ldap.ora`, ...) is copied to
`<ORACLE_HOME>\network\admin` after the install.

To use a central share instead, set `TnsAdmin` in `$oracleConfig` of `Invoke-AppDeployToolkit.ps1`
(sets the machine-wide `TNS_ADMIN` variable).

This README is removed from the built package.
