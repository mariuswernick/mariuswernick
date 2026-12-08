# Files – put the Oracle installer here

Download **Oracle Database 19c Client (19.3) for Microsoft Windows x64** from
https://www.oracle.com/database/technologies/oracle19c-windows-downloads.html (needs a free Oracle account).

Use the **client installer**, not the image ("client home"):

| File | Size | SHA256 |
|---|---|---|
| `WINDOWS.X64_193000_client.zip` | 1,043,502,535 bytes | `3fa278fe33e0cd3bbed6c84f34b5698962c1feeb74cced1c9713435ebdb2a24f` |

Supported layouts (pick one):

```
Files\WINDOWS.X64_193000_client.zip     <- checked against the SHA256 above, extracted at install time
Files\client\setup.exe                  <- zip extracted into Files (faster install, more files)
```

`Build-Package.ps1 -OracleMediaPath <zip>` copies it here for you (`-ExtractMedia` to extract).
This README is removed from the built package.
