# Run the production recovery controls and timer against a synthetic clock and clipboard.
& {
    foreach ($name in @('New-WorkbenchWindow','Clear-SecretDisplay','Set-PasswordStatus','Set-BitLockerStatus','Update-ClipboardStatusForSelection','Set-ProtectedClipboardText','Complete-CredentialAction','Complete-BitLockerAction','Invoke-CredentialAction')) {
        $functionAst = $mainAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
        . ([scriptblock]::Create($functionAst.Extent.Text.Replace('M365Workbench.Security.SecureClipboard','M365Workbench.TestDoubles.SecureClipboard')))
    }
    $timer = $mainAst.Find({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq '$pollTimer' -and $n.Member.Value -eq 'Add_Tick' }, $true)
    $timerBody = $timer.Arguments[0].ScriptBlock.Extent.Text
    $tick = [scriptblock]::Create($timerBody.Substring(1,$timerBody.Length-2).Replace('M365Workbench.Security.SecureClipboard','M365Workbench.TestDoubles.SecureClipboard'))
    $window = New-WorkbenchWindow -Markup $windowMarkup -TextScalePercent 200
    $strip = $window.FindName('RevealStrip')
    $viewport = $window.FindName('RevealViewport')
    $HideSecretButton = $window.FindName('HideSecretButton')
    $hide = $mainAst.Find({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq '$HideSecretButton' -and $n.Member.Value -eq 'Add_Click' }, $true)
    . ([scriptblock]::Create($hide.Extent.Text))
    function Cancel-PendingRecoveryAction { }
    function Update-RevealLayout {
        # Minimum client area. Flush deferred visibility bindings without showing a window.
        for ($i=0; $i -lt 2; $i++) {
            $window.Content.Measure([Windows.Size]::new(824,441))
            $window.Content.Arrange([Windows.Rect]::new(0,0,824,441))
            $window.Content.UpdateLayout()
            $null=$window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle)
        }
    }
    foreach ($name in @('AccountNameText','PasswordText','BitLockerKeyText','CopyAccountButton','CopyPasswordButtonText','CopyRecoveryKeyButtonText','RevealPasswordButton','RevealRecoveryKeyButton','PasswordStatusDot','BitLockerStatusDot','PasswordCountdownText','BitLockerCountdownText','BitLockerKeySelector')) {
        Set-Variable -Name $name -Value $window.FindName($name)
    }
    $windowHandle = [IntPtr]1
    $settings = @{ RevealSeconds=20; ClipboardClearSeconds=45; ExpectedAccount='admin@contoso.com' }
    $clock = @{ Now=[DateTimeOffset]::UnixEpoch }
    $device = [pscustomobject]@{ DeviceName='DEMO-DEVICE-ALPHA'; EntraDeviceId='11111111-1111-4111-8111-111111111111'; LapsAvailable=$true }
    $keyId = '22222222-2222-4222-8222-222222222222'
    $BitLockerKeySelector.ItemsSource = @([pscustomobject]@{ Id=$keyId })
    $BitLockerKeySelector.SelectedIndex = 0
    function Get-SensitiveClockNow { $clock.Now }
    function Get-SelectedDevice { $device }
    function Process-OperationOutput { }
    function Restore-SecretActionControls { }
    function Set-AppStatus { param($Message) }
    function Set-RecoveryActionFocus { param($Kind,$Action) }
    function Show-Toast { param($Message,$Kind) }
    function Request-SecretAction { throw 'Hiding a revealed value must not start another verification' }
    $script:CurrentCredential = $script:CurrentBitLockerKey = $script:LocalVerificationTask = $null
    $script:ToastExpiresAt = [DateTimeOffset]::MinValue
    try {
        foreach ($kind in @('LAPS','BitLocker')) {
            Clear-SecretDisplay
            $script:ClipboardKind = $null
            $clock.Now = [DateTimeOffset]::UnixEpoch
            if ($kind -eq 'LAPS') {
                $payload = [pscustomobject]@{ DeviceId=$device.EntraDeviceId; AccountName='DemoAdmin'; Password='SYNTHETIC-TEST' }
                $complete = 'Complete-CredentialAction'
                $countdown = $PasswordCountdownText
            } else {
                $payload = [pscustomobject]@{ DeviceId=$device.EntraDeviceId; RecoveryKeyId=$keyId; RecoveryKey=('111111-' * 7 + '111111') }
                $complete = 'Complete-BitLockerAction'
                $countdown = $BitLockerCountdownText
            }
            $cached = $payload.PSObject.Copy()
            & $complete Copy $cached
            $clock.Now = $clock.Now.AddSeconds(19)
            & $complete Copy $cached
            $clock.Now = $clock.Now.AddSeconds(1)
            & $tick
            Assert-True -Condition ($null -eq $script:CurrentCredential -and $null -eq $script:CurrentBitLockerKey -and
                $script:ClipboardClearAt -eq $clock.Now.AddSeconds(44)) -Name "Repeated $kind copies renew the clipboard timer without extending the hidden cache"
            & $complete Copy $payload
            $clock.Now = $clock.Now.AddSeconds(19)
            # Change the simulated monitor scale while the header is hidden.
            # A collapsed ScrollViewer can otherwise measure zero on its next use.
            Update-RevealLayout
            $scale = if ($kind -eq 'LAPS') { 1.25 } else { 1.5 }
            $root = $window.Content
            while ($null -ne ($parent = [Windows.Media.VisualTreeHelper]::GetParent($root))) { $root = $parent }
            [Windows.Media.VisualTreeHelper]::SetRootDpi($root,[Windows.DpiScale]::new($scale,$scale))
            $root.InvalidateMeasure()
            Update-RevealLayout
            & $complete Reveal $payload
            Update-RevealLayout
            $value = if ($kind -eq 'LAPS') { $PasswordText } else { $BitLockerKeyText }
            $top = $value.TranslatePoint([Windows.Point]::new(0,0),$viewport).Y
            $point = $HideSecretButton.TranslatePoint([Windows.Point]::new(0,0),$strip)
            Assert-True -Condition ($strip.Visibility -eq 'Visible' -and $value.Visibility -eq 'Visible' -and
                $value.ActualHeight -gt 0 -and $value.ActualWidth -gt 0 -and $viewport.ScrollableHeight -eq 0 -and
                [Math]::Abs([Windows.Media.VisualTreeHelper]::GetDpi($value).DpiScaleX-$scale) -lt 0.001 -and
                $top -ge -0.5 -and $top+$value.ActualHeight -le $viewport.ViewportHeight+0.5 -and
                $HideSecretButton.IsEnabled -and $HideSecretButton.ActualWidth -gt 40 -and $HideSecretButton.ActualHeight -gt 0 -and
                $point.Y -ge 0 -and $point.X -ge 0 -and $point.Y+$HideSecretButton.ActualHeight -le $strip.ActualHeight -and
                $point.X+$HideSecretButton.ActualWidth -le $strip.ActualWidth) -Name "The full synthetic $kind value and Hide fit together at minimum size, 200% text and DPI scale $scale (viewport $($viewport.ViewportHeight))"
            $clock.Now = $clock.Now.AddSeconds(19)
            & $complete Copy $payload
            & $tick
            Assert-True -Condition ($script:RevealedSecretKind -eq $kind -and $countdown.Text -like 'Hides automatically in 1 second*') -Name "Copying a visible $kind value preserves the original reveal deadline and countdown"
            $clock.Now = $clock.Now.AddSeconds(1)
            & $tick
            Update-RevealLayout
            Assert-True -Condition ($strip.Visibility -ne 'Visible' -and $value.Visibility -eq 'Collapsed' -and $value.Text -like '•*' -and $null -eq $script:RevealedSecretKind -and $null -eq $script:CurrentCredential -and $null -eq $script:CurrentBitLockerKey -and $countdown.Text -like '*clipboard clears in 44 seconds') -Name "After $kind hides, the clipboard countdown continues independently"

            # The old countdown is valid only until the original item is removed.
            $clipboard = [M365Workbench.TestDoubles.SecureClipboard]
            $deadline = $script:ClipboardClearAt
            $clipboard::FailEmpty = $true
            $failed = $false
            try { Set-ProtectedClipboardText -Text 'Synthetic replacement' -Kind DeviceDetails }
            catch [ComponentModel.Win32Exception] { $failed = $true }
            finally { $clipboard::FailEmpty = $false }
            Assert-True -Condition ($failed -and $clipboard::HasPendingCleanup -and $script:ClipboardKind -eq $kind -and
                $script:ClipboardClearAt -eq $deadline -and $countdown.Text -like '*clipboard clears in 44 seconds') -Name "Failed initial empty keeps the previous $kind deadline and countdown"

            $clipboard::FailFormat = 13
            $failed = $false
            try { Set-ProtectedClipboardText -Text 'Synthetic replacement' -Kind DeviceDetails }
            catch [ComponentModel.Win32Exception] { $failed = $true }
            finally { $clipboard::FailFormat = 0 }
            Assert-True -Condition ($failed -and -not $clipboard::HasPendingCleanup -and $null -eq $script:ClipboardKind -and
                $null -eq $script:ClipboardDeviceId -and $null -eq $script:ClipboardRecoveryKeyId -and
                $script:ClipboardClearAt -eq [DateTimeOffset]::MinValue -and $countdown.Text -like '*remains hidden until requested') -Name "Failed transfer after empty removes the stale $kind countdown and cleanup metadata"
        }
        foreach ($attempt in 1,2) {
            $long = [pscustomobject]@{ DeviceId=$device.EntraDeviceId; AccountName='DemoAdmin'; Password=('MW' * 150) }
            Complete-CredentialAction Reveal $long
            Update-RevealLayout
            $top = $PasswordText.TranslatePoint([Windows.Point]::new(0,0),$viewport).Y
            $viewport.ScrollToBottom()
            Update-RevealLayout
            $end = $PasswordText.TranslatePoint([Windows.Point]::new(0,$PasswordText.ActualHeight),$viewport).Y
            $reachedEnd = $viewport.VerticalOffset -gt 0 -and $end -le $viewport.ViewportHeight+0.5
            $HideSecretButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Update-RevealLayout
            Assert-True -Condition ([Math]::Abs($top) -lt 0.5 -and $reachedEnd -and $null -eq $long.Password -and
                $PasswordText.Visibility -eq 'Collapsed' -and $PasswordText.Text -like '•*' -and $strip.Visibility -ne 'Visible') -Name "Long password reveal $attempt scrolls from start to end and Hide clears the display and source"
        }
        $maskShaped = [pscustomobject]@{ DeviceId=$device.EntraDeviceId; AccountName='DemoAdmin'; Password='••••••••••••••••' }
        Complete-CredentialAction Reveal $maskShaped
        Invoke-CredentialAction Reveal
        Assert-True -Condition ($null -eq $script:RevealedSecretKind -and $null -eq $maskShaped.Password) -Name 'Hide now also clears a password whose text happens to equal the mask'
    }
    finally {
        $null = [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged()
        $window.Close()
    }
}
