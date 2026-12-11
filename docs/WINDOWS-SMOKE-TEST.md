# Windows smoke test

Use a new checkout of the reviewed commit from https://github.com/tomkimberlin/Intune-Device-Workbench. Keep any existing checkout and ignored settings file in place. Use synthetic demo data throughout this checklist.

```powershell
pwsh.exe -NoLogo -NoProfile -File .\Tests\Test-IntuneDeviceWorkbench.ps1
pwsh.exe -NoLogo -NoProfile -STA -File .\IntuneDeviceWorkbench.ps1 -DemoMode
```

## Selected device identity and recovery status

At 125% Windows display scaling, narrow the demo window to its minimum width.
Repeat with `-DemoMode -TextScalePercent 150` and `-DemoMode -TextScalePercent 200`.
Scroll across the grid to check the recovery counts and dates.
Compare the selected detail with the inventory row, switch recovery tabs, and
confirm the copy and reveal controls remain reachable, including by scrolling.
The detail name should wrap instead of requiring a hover. LAPS backup metadata
and BitLocker key counts appear on their tabs; neither implies that a secret
was read. Run the offline layout suite above for the shared-prefix name fixtures.

At minimum width and height, reveal the fictional demo password and then a
demo BitLocker key. Check the value and countdown at the top while scrolling
the details. Try **Hide now**, **Esc** and automatic expiry separately. In
each case the value should disappear and the normal heading should return.

## Search and keyboard checks

- In demo mode, select **DEMO-DEVICE-BRAVO**, press **Ctrl+F** and search for **ALPHA**. The details should be disabled while filtering. Once the old selection disappears, confirm that no row is selected and no recovery action is enabled. Press **Enter** to select the sole result. Check the name and full Entra device ID in the details. Clear the search and check that keyboard navigation continues from **DEMO-DEVICE-ALPHA**.
- Search for `A1111111`. The two demo key IDs share that prefix. Confirm that copy and reveal are disabled until you choose a record. Check that searching for `a1111111-1111-4111-8111-111111111111` selects that exact key. Both admin portal buttons should stay disabled throughout demo mode.
- Search for an absent device. Confirm that no previous username, key choices or enabled recovery actions remain. Clear the search and confirm the details start at the top when you change computers.
- Open the BitLocker key picker, use the arrow keys, and press **Esc**. Confirm the list closes. Check Tab and Shift+Tab navigation, the visible focus indicator and both recovery tabs at the smallest supported window size.
- Check the sign-in layout with a synthetic preview. Use `-DemoMode -RenderPreviewPath "$env:TEMP\workbench-auth.png" -RenderPreviewState MicrosoftVerification` with the application script. A preview shows the controls without connecting or copying a code.

## Native clipboard regression test

The offline suite never changes your clipboard. For a synthetic test session, this separate opt-in test overwrites it and runs the production demo copy, timer, close and simulated session callbacks against the real Windows clipboard:

```powershell
pwsh.exe -NoLogo -NoProfile -STA -File .\Tests\Test-NativeClipboard.ps1 -AllowClipboardOverwrite
```

It waits through the default 45-second deadline, verifies history/cloud exclusion formats, preserves another process's newer text, and holds the native clipboard lock in another process to test cleanup retries. It uses no tenant settings, authentication or real recovery data. It does not perform a real Windows lock/disconnect or establish whether Windows Clipboard History honors the exclusion formats. Temporary helper files are removed on exit.

## Interactive checks

- Confirm the new window/header name. LAPS and its large Copy password action should remain the main workflow. Check the minimum/default window sizes and normal/enlarged Windows display scaling; long names must not overlap the readable compliance badge. Use Tab, Shift+Tab and a screen reader if available.
- With a screen reader, check that status changes and notifications read the actual message (for example, a copy failure or canceled verification), rather than a generic label. Repeating an unchanged status should not produce repeated announcements. This remains an interactive check; the offline suite verifies WPF accessibility names and the status-update functions.
- Select several fictional devices. Check that the badge matches the existing compliance detail, including the noncompliant example. Unknown or missing data must stay unknown. Last Intune sync remains visible and is reported inventory data, not proof the device is online.
- Copy details and paste into an unsaved ticket or text window. Expect only device name, actual primary user/UPN, serial and OS. Check the unassigned example and switch selection before copying again. No LAPS password, BitLocker key or device code belongs in these details.
- Copy a synthetic demo password/key, then copy details. Paste only into the unsaved local test window to verify replacement. The old secret countdown must clear, and details expire after the configured interval (45 seconds by default). Test details followed by another synthetic recovery copy as well.
- Copy details, then replace the clipboard with harmless text from another app. Waiting for the old deadline, closing or locking the app must not erase the newer text. With details still owned by the app, normal closing should clean them up. Check Windows clipboard history excludes the app's copied values; third-party clipboard managers remain outside that protection.
- Repeat selection changes and copying in demo mode. The offline suite exercises blocked copying during refresh/recovery, contention and late-result cases using synthetic responses and native-call shims; demo mode alone cannot reproduce every asynchronous verification path.
- In an existing checkout updated in place, confirm the old launcher/settings paths remain usable. Rerun `Install-DesktopShortcut.ps1` only if you want a shortcut with the new name. It creates/updates that named shortcut without deleting an old one. The Windows app identity intentionally stays stable.

## Limits and optional authentication check

Windows CI runs the offline suite, real off-screen WPF layout/rendering and launcher checks, plus the separate synthetic native clipboard test on its disposable Windows runner. Clipboard races are also tested with native-call shims, and recovery operations use synthetic Graph responses. These tests do not establish Windows Hello/PIN/biometrics, real session transitions, interactive display scaling or live tenant behavior on your laptop.

Windows Hello and Microsoft device-code fallback need Tom's interactive participation and separate explicit approval for any live privileged recovery read. Do not automate a real recovery test, change consent/roles/scopes, perform tenant writes, or collect production secrets/screenshots/logs. Do not assume a device-code sign-in proves MFA; Conditional Access controls that requirement.

Record only the reviewed commit, Windows/PowerShell versions, synthetic test steps and pass/fail observations. Close the unsaved text window and discard its contents afterward. Keep this early-release status and remaining native validation limits visible before a public launch.
