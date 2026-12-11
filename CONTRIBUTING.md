# Contributing

Thanks for helping improve Intune Device Workbench.

## Before opening an issue

- Search existing issues first.
- Use the security process in [SECURITY.md](SECURITY.md) for vulnerabilities.
- Remove all production tenant data from descriptions, logs, and screenshots.
- Reproduce UI problems in `-DemoMode` whenever possible.

## Development setup

The project uses PowerShell 7.4 or later on Windows and WPF. You can run the demo and tests offline without a tenant.

```powershell
pwsh.exe -NoLogo -NoProfile -STA -File .\IntuneDeviceWorkbench.ps1 -DemoMode
pwsh.exe -NoLogo -NoProfile -File .\Tests\Test-IntuneDeviceWorkbench.ps1
```

Use a dedicated checkout and keep development dependencies and generated files separate from other applications. The offline suite needs PowerShell and Windows/WPF; it does not install modules or need a Graph connection. It creates a unique system temporary directory and removes its generated files on exit. CI runs in a disposable Windows runner and retains its synthetic preview artifact for three days.

The demo is a desktop process: close its window to stop it. There is no development server or background service to stop. Cleanup should remove only your disposable checkout and its generated files; preserve any existing ignored settings securely and leave other applications' environments alone.

The current entry points are `IntuneDeviceWorkbench.ps1`, `Launch-IntuneDeviceWorkbench.cmd`, and `Tests/Test-IntuneDeviceWorkbench.ps1`. The older entry points forward to these. Existing settings, internal module/asset filenames, launcher storage and Windows app identity are retained for upgrade compatibility; they are not separate applications.

Use the [Windows smoke-test checklist](docs/WINDOWS-SMOKE-TEST.md) for interactive validation and remaining native limits.

Edit `assets/WorkbenchWindow.xaml` for window layout changes. Workbench and the offline rendering and accessibility tests load this same file.

The scripts in `Operations/` handle Microsoft sign-in, inventory and recovery requests. The window runs them in the background. The offline tests call the same scripts with synthetic responses.

## Checking the optional helper build

The release ships source. Keep the generated DLL out of Git. The Windows suite builds twice in a disposable directory on PowerShell 7.6 with .NET 10, checks identical bytes and verifies all five types in a fresh off-screen demo process. The same test covers changed source, altered and truncated assemblies, missing files and partial hosts. On other supported runtimes the tests check the source fallback.

When changing the helpers, review all five sources and their order. Normalize CRLF to LF, join the texts with a NUL separator and hash their UTF-8 bytes with SHA-256. The source pin lives in `Import-PrebuiltHelpers`. Reproduce the DLL digest with the bundled compiler in clean environments before updating the binary pins in the loader and builder. Do not authorize a digest supplied alongside a downloaded DLL. Run the Windows tests again and check that the verified branch executed.

## Measuring inventory performance

Run the optional benchmark in a fresh PowerShell process. It builds synthetic metadata for 2,000 devices with an assignment, Entra record, LAPS backup and BitLocker record for each one.

```powershell
pwsh.exe -NoProfile -NonInteractive -File .\Tests\Measure-Inventory.ps1 -Size 2000 -Warmups 3 -Trials 12
```

The script measures the local merge and initial sort. It reports median and 90th percentile latency, median managed allocation on the calling thread and a SHA-256 digest of the complete rows. Fixture construction and hashing run outside the timer. The result excludes network calls, WPF rendering and startup.

To compare revisions, use `-ModulePath` to point the same script at a trusted checkout's `M365Workbench.Core.psm1`. Keep the inputs, PowerShell version, locale and time zone the same. Alternate the order of the runs and compare the digests before interpreting timings. Dates in the output depend on the local clock and locale. Avoid fixed timing thresholds in CI.

`Inventory.cs` contains the metadata validation, join, sorting and search logic. The application compiles it alongside the existing native helpers. The core module loads it on demand for callers outside the application. The scripts in `Operations/` continue to control all Graph requests.

## Pull requests

- Keep changes focused and explain the operator workflow they improve.
- Add or update offline tests for behavior changes.
- Use only `contoso` identities, reserved example IDs, and explicit `DEMO-DEVICE-*` fixture names.
- Do not commit local settings, tokens, logs, tenant exports, production screenshots, real device details, or recovery material.
- Do not add Graph write permissions or device actions without documenting permission scope, confirmation behavior, failure handling, and a safe test strategy.
- Run the complete offline suite before submission.

By contributing, you agree that your contribution is licensed under the project's MIT License.
