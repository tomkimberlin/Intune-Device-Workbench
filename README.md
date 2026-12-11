# Intune Device Workbench

<img src="assets/M365Workbench.svg" width="72" alt="Intune Device Workbench icon">

[![Tests](https://github.com/tomkimberlin/Intune-Device-Workbench/actions/workflows/tests.yml/badge.svg)](https://github.com/tomkimberlin/Intune-Device-Workbench/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Intune Device Workbench is a LAPS-first Windows desktop utility for Microsoft Entra ID and Microsoft Intune device support. The current release provides a searchable Windows device inventory with on-demand Windows LAPS and BitLocker recovery.

![LAPS-first device workspace with compliance badge and Copy details, populated with fictional demo data](docs/device-recovery.png)

> **Status:** Early release. Device inventory and recovery are functional and covered by offline tests. The app currently performs Microsoft Graph reads only; device actions and other modules remain roadmap items.

## Why I built this

I built Intune Device Workbench because I find Intune slow, and navigating from one device to another in the portal is painful. I wanted a focused Windows desktop workspace for device inventory, Windows LAPS, and BitLocker recovery, with less time spent moving between portal pages during support work.

## What it does

- Searches Windows devices by name, user, UPN, serial number, model, or Entra device ID.
- Combines Intune managed-device data with Entra device, Windows LAPS, and BitLocker metadata.
- Displays actual Intune primary-user assignments; an empty assignment shows Unassigned, never the enrollment user.
- Identifies Entra-only records without assuming they are stale or safe to delete. **Recovery only** means backup metadata was returned without a matching Intune or Entra device in this snapshot. These rows stay out of the Entra-only filter.
- Shows device, management, compliance, encryption, sync, and approximate Entra activity details, with a compact compliance badge beside the selected device name.
- Copies the selected device name, actual primary user/UPN, serial number, and OS for a support ticket, without recovery secrets.
- Starts connected inventory with no selected device. Select a row and check its full Entra device ID in the details, especially when names match. Devices awaiting an Entra link show their Intune ID. Demo mode starts on a fictional example.
- Keeps the sort order on refresh. The same visible Entra device keeps its recovery tab even after re-enrollment. If filtering or refreshing removes your selection, choose a device again. A missing key also requires a new choice, even if refresh finishes while you type its prefix. Canceling keeps the last complete inventory.
- Searches by BitLocker key ID. Enter at least the first eight characters in device search to select a unique match on the selected device. The picker shows each full key ID. If a prefix matches several records, check the full ID and choose the correct one, even if the volume and backup time are identical.
- Opens the selected device directly in the Intune or Entra admin center.
- Retrieves one selected LAPS password or BitLocker recovery key only after an explicit copy or reveal action.
- Verifies the current Windows user before recovery access and uses a fresh Microsoft device-code verification when local verification is unavailable.
- Requests Windows Clipboard History and Cloud Clipboard exclusion for every protected copy, including ticket details, and clears the item after a configurable interval if Workbench still owns it.

All screenshots, tests, and demo records use fictional `contoso` identities and explicit `DEMO-DEVICE-*` identifiers.

## Requirements

- Windows 10 or Windows 11
- PowerShell 7.4 or later
- `Microsoft.Graph.Authentication` 2.38.0 or later
- A Microsoft Entra work or school account in the configured tenant

Both the standard PowerShell installer and Microsoft Store installation are supported. The launcher also checks absolute directories on `PATH`. The window title identifies the current build as `2026.12.11.6`.

## Quick start

Clone the repository and install the Graph authentication module:

```powershell
git clone https://github.com/tomkimberlin/Intune-Device-Workbench.git
Set-Location .\Intune-Device-Workbench
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
```

Create the ignored local settings file:

```powershell
Copy-Item .\M365Workbench.settings.example.psd1 .\M365Workbench.settings.psd1
```

Replace the fictional tenant domain, tenant object ID, and expected administrator UPN in `M365Workbench.settings.psd1`, then launch:

```powershell
.\Launch-IntuneDeviceWorkbench.cmd
```

To install a desktop shortcut with the application icon and no console flash:

```powershell
pwsh.exe -NoLogo -NoProfile -File .\Install-DesktopShortcut.ps1
```

Both `.cmd` launchers take no arguments. Use the PowerShell entry point for options such as `-DemoMode` or `-TextScalePercent`.

The older `M365Workbench.ps1`, `Launch-M365Workbench.cmd`, and `Tests/Test-M365Workbench.ps1` entry points still work with existing settings and shortcuts. Update the checkout in place to keep the same script path. Run `Install-DesktopShortcut.ps1` again to refresh the installed launcher and desktop shortcut.

Each sign-in or reconnect reuses the secure `CurrentUser` cache when possible. If Microsoft requires interaction, Workbench displays a device code and opens the sign-in page in your default browser. The code, ticket details and recovery copies use `ClipboardClearSeconds` (45 seconds by default). The separate `RevealSeconds` setting controls how long a revealed password or key stays visible (20 seconds by default).

Before showing a connected state, Workbench checks the account, tenant, and scopes and reads a device metadata page from Graph. A valid empty page also confirms the connection. If verification fails, the previous inventory stays visible and recovery actions are disabled. After restoring connectivity, select **Refresh** or **Retry connection**.

During inventory refresh, Microsoft Graph can [throttle individual reads in a batch](https://learn.microsoft.com/en-us/graph/throttling). For primary-user lookups, Workbench retries only reads that returned HTTP 429, using the longest reported delay. Without a delay, it waits one second on the first retry and two on the second. The whole refresh allows two retry batches and 30 seconds of total retry waits. You can cancel during a wait. Mixed failures, invalid delays or exhausted retries stop the refresh without publishing partial results.

By default, the first recovery action asks Windows to verify the current user with an available PIN, biometric, or Windows Hello method. That verification is remembered in process memory for ten minutes. If local Windows verification is unavailable, a fresh interactive Microsoft sign-in completed during app startup can satisfy the fallback for the remainder of the same fixed window. Otherwise, the app displays a new Microsoft device code without replacing or clearing the reusable Graph session. Conditional Access determines whether the Microsoft step also requires MFA; the app does not claim that a device-code completion is inherently MFA.

These settings control that behavior:

| Setting | Default | Meaning |
| --- | --- | --- |
| `SecretVerificationMode` | `Preferred` | Use Windows verification first, then Microsoft verification only when Windows reports that local verification is unavailable. |
| `SecretVerificationSeconds` | `600` | Fixed verification window, from 60 to 3600 seconds. It does not slide with continued use. |

`Required` disables the Microsoft fallback and permits recovery only after local Windows verification. `Disabled` is an explicit administrative opt-out. Windows 10 remains supported through feature detection and the Microsoft fallback when the desktop Windows verification interface is unavailable.

### Optional faster startup on PowerShell 7.6

From the checkout you launch, run this once with PowerShell 7.6 on Windows and .NET 10.

```powershell
pwsh.exe -NoLogo -NoProfile -File .\assets\Build-Helpers.ps1
```

This offline step builds the five C# helpers with the compiler included in PowerShell. It writes only the generated `artifacts\Workbench.Helpers.dll` in that checkout. No SDK, download, sign-in or shortcut update is needed. Normal launches never create the file.

Workbench checks the runtime, all five sources and the exact DLL bytes before loading them. A missing, unreadable, stale or different build falls back to compiling from source. Other supported PowerShell versions continue to compile from source. If the builder reports an unrecognized compiler output, keep using the normal launch path.

After updating the checkout, rerun the command if the helpers changed. To return to source compilation, remove just the generated DLL. The optimization keeps no process, sign-in or recovery data alive.

## Display and text size

The default window size is 1280 × 780 in WPF layout units. On smaller displays it adjusts to the available area, down to 840 × 480. Scroll the inventory horizontally for additional columns and the selected device pane vertically for recovery controls and details.

For larger text, set `TextScalePercent = 150` in the local settings file and restart Workbench. The range is 100 through 200, with a default of 100. This setting applies only to Workbench. The command-line option `-TextScalePercent` takes precedence for one launch and also works in demo mode.

## Try it without a tenant

Demo mode is entirely local. It does not load a settings file, authenticate, call Microsoft Graph, or open device portals. Interactive demo copy actions still use your real clipboard.

```powershell
pwsh.exe -NoLogo -NoProfile -STA -File .\IntuneDeviceWorkbench.ps1 -DemoMode
```

To render a synthetic PNG without opening a window, run the following command. Preview mode requires both `-DemoMode` and a nonempty output path. It uses the WPF controls directly and reports failures through the process exit code.

```powershell
pwsh.exe -NoLogo -NoProfile -NonInteractive -STA -File .\IntuneDeviceWorkbench.ps1 -DemoMode -RenderPreviewPath "$env:TEMP\workbench-demo.png" -TextScalePercent 125
```

## Microsoft Graph permissions

The current workspace requests these delegated scopes together:

| Scope | Purpose |
| --- | --- |
| `Device.Read.All` | Entra device information |
| `DeviceManagementManagedDevices.Read.All` | Intune managed-device inventory |
| `DeviceLocalCredential.Read.All` | Windows LAPS metadata and selected password retrieval |
| `BitlockerKey.ReadBasic.All` | BitLocker recovery-key metadata |
| `BitlockerKey.Read.All` | Selected BitLocker recovery-key retrieval |

Administrator consent may be required. The signed-in operator must also have directory roles or custom-role actions that authorize the requested recovery data. Review Microsoft's current documentation before deployment:

- [Get deviceLocalCredentialInfo](https://learn.microsoft.com/graph/api/devicelocalcredentialinfo-get?view=graph-rest-1.0)
- [Use Windows LAPS with Microsoft Entra ID](https://learn.microsoft.com/entra/identity/devices/howto-manage-local-admin-passwords)
- [List Intune managed devices](https://learn.microsoft.com/graph/api/intune-devices-manageddevice-list?view=graph-rest-1.0)
- [List BitLocker recovery keys](https://learn.microsoft.com/graph/api/bitlocker-list-recoverykeys?view=graph-rest-1.0)
- [Get a BitLocker recovery key](https://learn.microsoft.com/graph/api/bitlockerrecoverykey-get?view=graph-rest-1.0)

## Security design

Intune Device Workbench handles privileged recovery material, so its recovery flow is deliberately narrow:

- Authentication is delegated and interactive; the project includes no unattended privileged identity or credential.
- Tenant-specific settings are local and ignored by Git.
- Inventory refreshes request metadata only, never LAPS passwords or BitLocker key values.
- A secret is fetched only for the selected device and only after **Copy** or **Reveal briefly**.
- Both newly fetched and briefly cached recovery values pass through the same user-verification gate.
- Hiding a password leaves the administrator username available for the selected device. Workbench clears it when you change devices, reconnect, lose the verified connection, or lock or disconnect your Windows session.
- Local verification is revoked when its fixed timer expires, when Windows locks or disconnects the session, and when the app closes.
- The Microsoft fallback runs in a separate process-scoped Graph session, validates the configured tenant and account, requires a newly observed device code, and returns no token to the app.
- Secrets are not intentionally written to files, logs, or PowerShell history.
- **Reveal briefly** shows the value, countdown and **Hide now** at the top of the window. You can scroll a long password there. Copying again restarts the clipboard timer and keeps the original deadline for a revealed or cached value. Workbench clears the clipboard only if it still contains the value the app copied.
- Reveal and clipboard deadlines use elapsed time, so changing the Windows clock cannot extend them. Busy clipboard cleanup retries; normal closing waits for pending cleanup rather than silently abandoning it.
- Intune and recovery records are joined by Entra device ID, not mutable device name.
- There is no bulk secret export path.

See [SECURITY.md](SECURITY.md) to report a vulnerability. Never put production tenant data, device names, screenshots, secrets, or logs in a public issue.

## Keyboard shortcuts

- `Ctrl + F` focuses device search. A key ID search on the same device scrolls the matching ID or the key picker into view.
- Press `Enter` in a nonempty search to select the sole matching device. With several matches, choose a row and check its ID.
- Windows UI Automation identifies the active recovery tab and the direction of each sorted column.
- `Ctrl + Shift + C` requests a copy from the active LAPS or BitLocker tab. Wait for search results to settle and close the key picker first. Check the selected device and key before copying.
- Use **Copy details** for a support ticket. The grid disables its built-in row copy so that ticket data follows the same protected clipboard path.
- `F5` refreshes inventory.
- `Esc` immediately hides a revealed secret and dismisses a pending recovery action. Changing the search, device, recovery tab, or key selection also cancels a pending recovery action. The app discards any late result.

## Tests

See the [Windows smoke-test checklist](docs/WINDOWS-SMOKE-TEST.md) for remaining interactive validation. Automated checks do not establish Windows Hello or production-tenant behavior.

The offline suite parses the PowerShell and WPF markup and validates data joining, authentication-context enforcement, secret decoding, portal-link validation, metadata-only inventory, clipboard protection, the no-console launcher, and key UI regressions. It also executes the production recovery operations with synthetic Graph responses and tests clipboard race/cleanup behavior with native-call shims. It does not connect to Microsoft Graph or overwrite your clipboard. Generated test files are placed in a unique system temporary directory and cleaned up on exit.

Graph-response tests use fresh worker runspaces to verify collection validation, pagination, HTTP error status handling, and the UI's expired-sign-in and failed-refresh behavior. See the [November 4 review](docs/QC-2026-11-04.md) for the reproduced failures and validation limits.

For a repeatable synthetic merge benchmark, see [Measuring inventory performance](CONTRIBUTING.md#measuring-inventory-performance).

See the [September 2026 audit notes](docs/AUDIT-2026-09-05.md) for fixed issues, verification coverage, and remaining limits.

The [September 22 quality review](docs/QC-2026-09-22.md) covers recovery-card layout, large-inventory filtering, empty inventories, and expired sign-in handling.

```powershell
pwsh.exe -NoLogo -NoProfile -File .\Tests\Test-IntuneDeviceWorkbench.ps1
```

## Project scope

Intune Device Workbench focuses on Windows device support: quick access to LAPS passwords, BitLocker recovery, and the device context needed for a support ticket. The Intune and Entra links provide access to less frequent portal tasks.

See [ROADMAP.md](ROADMAP.md) for planned work and [CONTRIBUTING.md](CONTRIBUTING.md) before submitting a change.

Intune Device Workbench is licensed under the [MIT License](LICENSE). It is not affiliated with or endorsed by Microsoft.
