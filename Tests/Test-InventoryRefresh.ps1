# Exercise production inventory/filter functions with real WPF event dispatch and
# fictional metadata only. No window, authentication, or tenant connection is used.
& {
    Add-Type -AssemblyName PresentationFramework
    foreach ($functionName in @('Update-FilteredCount', 'Get-DeviceFilter', 'Sync-RecoveryKeySearch', 'Refresh-DeviceFilter', 'Set-DeviceInventory','Get-InventorySelectionId')) {
        $functionAst = $mainAst.Find({ param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $true)
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    function Get-SelectedDevice { return $DeviceGrid.SelectedItem }
    function Update-DetailPanel { }
    $DeviceGrid = [System.Windows.Controls.DataGrid]::new()
    $DeviceGrid.CanUserAddRows = $false
    $BitLockerKeySelector = [System.Windows.Controls.ComboBox]::new()
    $SearchBox = [System.Windows.Controls.TextBox]::new()
    $OnlyReadyCheckBox = [System.Windows.Controls.CheckBox]::new()
    $EntraOnlyCheckBox = [System.Windows.Controls.CheckBox]::new()
    $DeviceCountText = [System.Windows.Controls.TextBlock]::new()
    $EntraOnlyFilterCount = [System.Windows.Controls.TextBlock]::new()
    $EntraOnlyFilterContainer = [System.Windows.Controls.Border]::new()
    $EmptyStateTitle = [System.Windows.Controls.TextBlock]::new()
    $EmptyStateDescription = [System.Windows.Controls.TextBlock]::new()
    $EmptyState = [System.Windows.Controls.Border]::new()
    $LoadingOverlay = [System.Windows.Controls.Border]::new()
    $RefreshButtonText = [System.Windows.Controls.TextBlock]::new()
    $script:DeviceView = $null
    $script:ActiveRecoveryTab = 'LAPS'
    $OnlyReadyCheckBox.IsChecked = $true
    $EntraOnlyCheckBox.Add_Checked({ Refresh-DeviceFilter })
    $EntraOnlyCheckBox.Add_Unchecked({ Refresh-DeviceFilter })
    $managed = [pscustomobject]@{
        EntraDeviceId='11111111-1111-4111-8111-111111111111'; SearchText='demo-device-alpha'
        IsEntraOnly=$false; RecoveryAvailable=$true; LapsAvailable=$true; BitLockerAvailable=$true
    }
    $entra = [pscustomobject]@{
        EntraDeviceId='22222222-2222-4222-8222-222222222222'; SearchText='demo-device-bravo'
        IsEntraOnly=$true; RecoveryAvailable=$true; LapsAvailable=$true; BitLockerAvailable=$false
    }
    Set-DeviceInventory @($managed, $entra)
    $EntraOnlyCheckBox.IsChecked = $true
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $DeviceGrid.SelectedItem -eq $entra) -Name 'Entra-only filter starts with the matching synthetic device selected'
    Set-DeviceInventory @($managed)
    Assert-True -Condition ($EntraOnlyCheckBox.IsChecked -eq $false -and $EntraOnlyFilterContainer.Visibility -eq 'Collapsed') -Name 'Refresh with no Entra-only devices clears and hides the unavailable filter'
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $DeviceCountText.Text -like '1 shown*' -and $EmptyState.Visibility -eq 'Collapsed' -and $DeviceGrid.SelectedItem -eq $managed) -Name 'Refresh keeps rows, displayed count, empty overlay, and selection consistent after clearing Entra-only'

    Set-DeviceInventory @($managed, $entra)
    $EntraOnlyCheckBox.IsChecked = $true
    $SearchBox.Text = 'does-not-match'
    Set-DeviceInventory @($managed)
    Assert-True -Condition ($script:DeviceView.Count -eq 0 -and $DeviceCountText.Text -like '0 shown*' -and $EmptyState.Visibility -eq 'Visible' -and $null -eq $DeviceGrid.SelectedItem) -Name 'Clearing Entra-only preserves an independent search and its genuine empty state'

    Set-DeviceInventory -Devices @()
    Assert-True -Condition ($script:DeviceView.IsEmpty -and $script:AllDevices.Count -eq 0 -and $null -eq $DeviceGrid.SelectedItem -and $EmptyState.Visibility -eq 'Visible' -and $EmptyStateTitle.Text -eq 'No Windows computers found' -and $DeviceCountText.Text -like '0 shown*') -Name 'A successful empty inventory replaces old rows with a consistent empty state without throwing'
    $SearchBox.Clear()
    Set-DeviceInventory -Devices @($managed)
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $DeviceGrid.SelectedItem -eq $managed -and $EmptyState.Visibility -eq 'Collapsed') -Name 'A later successful inventory recovers from the empty state'

    $column = [System.Windows.Controls.DataGridTextColumn]::new()
    $column.SortMemberPath = 'SearchText'
    $DeviceGrid.Columns.Add($column)
    Set-DeviceInventory @($managed, $entra)
    $script:DeviceView.SortDescriptions.Add([System.ComponentModel.SortDescription]::new('SearchText','Descending'))
    $column.SortDirection = 'Descending'
    Set-DeviceInventory @($managed, $entra)
    Assert-True -Condition ($script:DeviceView.SortDescriptions.Count -eq 1 -and $script:DeviceView.GetItemAt(0) -eq $entra -and $column.SortDirection -eq 'Descending') -Name 'Refresh preserves the chosen sort order and its column arrow'
    Set-DeviceInventory @()
    Set-DeviceInventory @($managed, $entra)
    Assert-True -Condition ($script:DeviceView.GetItemAt(0) -eq $entra -and $script:DeviceView.SortDescriptions.Count -eq 1) -Name 'Sorting survives an empty inventory followed by a successful refresh'
    $script:DeviceView.SortDescriptions.Clear()

    Set-DeviceInventory @($managed,$entra)
    $DeviceGrid.SelectedItem=$managed
    $keysFixture=@([pscustomobject]@{Id='aaaaaaaa-1111-4111-8111-111111111111'},[pscustomobject]@{Id='bbbbbbbb-2222-4222-8222-222222222222'})
    $BitLockerKeySelector.ItemsSource=$keysFixture
    $BitLockerKeySelector.SelectedIndex=1
    $selectionHandler=[System.Windows.Controls.SelectionChangedEventHandler]{
        $BitLockerKeySelector.ItemsSource=@($keysFixture | ForEach-Object { [pscustomobject]@{Id=$_.Id} })
        $BitLockerKeySelector.SelectedIndex=0
    }
    $DeviceGrid.Add_SelectionChanged($selectionHandler)
    Set-DeviceInventory @($managed,$entra)
    Assert-True -Condition ($BitLockerKeySelector.SelectedItem.Id -eq $keysFixture[1].Id) -Name 'Refresh preserves the selected recovery-key record when it remains available for the same device'
    $DeviceGrid.Remove_SelectionChanged($selectionHandler)
    $BitLockerKeySelector.ItemsSource=$null

    $pendingA=[pscustomobject]@{EntraDeviceId='00000000-0000-0000-0000-000000000000';IntuneDeviceId='aaaaaaaa-1111-4111-8111-111111111111';SearchText='demo-device-pending-a';IsEntraOnly=$false;RecoveryAvailable=$false;LapsAvailable=$false;BitLockerAvailable=$false}
    $pendingB=[pscustomobject]@{EntraDeviceId='00000000-0000-0000-0000-000000000000';IntuneDeviceId='bbbbbbbb-2222-4222-8222-222222222222';SearchText='demo-device-pending-b';IsEntraOnly=$false;RecoveryAvailable=$false;LapsAvailable=$false;BitLockerAvailable=$false}
    $OnlyReadyCheckBox.IsChecked=$false
    Set-DeviceInventory @($pendingA,$pendingB)
    $DeviceGrid.SelectedItem=$pendingB
    $selectedDuringRefresh = [Collections.Generic.List[object]]::new()
    $observeSelection = [Windows.Controls.SelectionChangedEventHandler]{
        param($sender, $e)
        foreach ($row in $e.AddedItems) { $selectedDuringRefresh.Add($row) }
    }
    $DeviceGrid.Add_SelectionChanged($observeSelection)
    Set-DeviceInventory @($pendingA,$pendingB)
    $DeviceGrid.Remove_SelectionChanged($observeSelection)
    Assert-True -Condition ($DeviceGrid.SelectedItem -eq $pendingB) -Name 'Selection uses the Intune ID when multiple devices have no valid Entra ID'
    Assert-True -Condition (-not $selectedDuringRefresh.Contains($pendingA)) -Name 'Restoring a selection never briefly selects a different computer'
    Assert-True -Condition ($null -eq $script:DeviceView.Filter) -Name 'An unfiltered inventory skips the per-row search predicate'
    $OnlyReadyCheckBox.IsChecked=$true

    # Measure representative inventory work without a machine-dependent time assertion.
    $SearchBox.Clear()
    $inventoryFixture = @(for ($index=0; $index -lt 5000; $index++) {
        [pscustomobject]@{ EntraDeviceId=('00000000-0000-4000-8000-{0:d12}' -f $index); SearchText=('demo-device-{0:d5}' -f $index); IsEntraOnly=($index % 10 -eq 0); RecoveryAvailable=$true; LapsAvailable=$true; BitLockerAvailable=$true }
    })
    $loadWatch = [Diagnostics.Stopwatch]::StartNew()
    Set-DeviceInventory $inventoryFixture
    $loadWatch.Stop()
    $searchWatch = [Diagnostics.Stopwatch]::StartNew()
    $SearchBox.Text = '  DEMO-DEVICE-04999  '
    Refresh-DeviceFilter
    $searchWatch.Stop()
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $DeviceGrid.SelectedItem.SearchText -eq 'demo-device-04999') -Name '5,000-row search normalizes text and selects the correct match'
    Assert-True -Condition ($script:InventoryCounts.Laps -eq 5000 -and $script:InventoryCounts.EntraOnly -eq 500) -Name '5,000-row inventory totals remain correct'
    $previous = $DeviceGrid.SelectedItem.EntraDeviceId
    Set-DeviceInventory $inventoryFixture
    Assert-True -Condition ($DeviceGrid.SelectedItem.EntraDeviceId -eq $previous) -Name 'Inventory refresh preserves a still-visible selected device'
    Write-Host ('PERF  5,000 rows: load {0}ms; search {1}ms' -f $loadWatch.ElapsedMilliseconds,$searchWatch.ElapsedMilliseconds)
}

# Keep grid keyboard navigation, the detail pane and debounced search in sync.
# Only bind synthetic rows and never show the WPF window.
& {
    $window=[Windows.Markup.XamlReader]::Parse($windowMarkup)
    $DemoMode=$true
    $script:DeviceView=$null
    $script:CurrentOperation=$script:PendingSecretRequest=$script:LocalVerificationTask=$null
    $script:CurrentCredential=$script:CurrentBitLockerKey=$script:ClipboardDeviceId=$script:ClipboardKind=$null
    $script:MicrosoftVerificationCancelEvent=$script:LocalVerificationCancellation=$null
    $script:RevealedSecretKind=$null
    $script:RecoveryRequestCanceled=$false
    $script:ActiveRecoveryTab='LAPS'
    $script:IsSignedIn=$true
    $script:Actions=[Collections.Generic.List[string]]::new()
    function Get-SensitiveClockNow { [DateTimeOffset]::UnixEpoch }
    function Invoke-CredentialAction { param($Action) $script:Actions.Add($DeviceGrid.SelectedItem.DeviceName) }
    function Invoke-BitLockerAction { param($Action) $script:Actions.Add($DeviceGrid.SelectedItem.DeviceName) }
    function Set-AppStatus { param($Message,[switch]$Busy) }
    $searchDebounceTimer=[Windows.Threading.DispatcherTimer]::new()
    $searchDebounceTimer.Interval=[TimeSpan]::FromMinutes(1)
    $names=$mainAst.Find({param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$controlNames'},$true)
    . ([scriptblock]::Create($names.Extent.Text))
    foreach ($name in $controlNames) { Set-Variable -Name $name -Value $window.FindName($name) }
    foreach ($name in @(
        'Get-DemoInventory','Open-SelectedDevicePortal','Cancel-PendingRecoveryAction','Set-InventoryLoadingState','Set-AuthenticationDisplay',
        'Update-DetailPanel','Update-FilteredCount','Get-DeviceFilter','Sync-RecoveryKeySearch','Refresh-DeviceFilter','Get-InventorySelectionId',
        'Set-DeviceInventory','Get-SelectedDevice','Clear-SecretDisplay','Update-ClipboardStatusForSelection',
        'Set-PasswordStatus','Set-BitLockerStatus','Set-RecoveryTab','Update-BitLockerSelection',
        'Update-OperationControls','Set-SecretActionBusy','Set-RecoveryActionFocus','Request-SecretAction'
    )) {
        . ([scriptblock]::Create($mainAst.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true).Extent.Text))
    }
    foreach ($name in @('$DeviceGrid','$BitLockerKeySelector','$SearchBox')) {
        $eventName=if($name -eq '$SearchBox'){'Add_TextChanged'}else{'Add_SelectionChanged'}
        . ([scriptblock]::Create($mainAst.Find({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq $name -and $n.Member.Value -eq $eventName},$true).Extent.Text))
    }
    $keys=$mainAst.Find({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq '$window' -and $n.Member.Value -eq 'Add_PreviewKeyDown'},$true).Arguments[0].ScriptBlock.GetScriptBlock()
    $applySearch=$mainAst.Find({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq '$searchDebounceTimer' -and $n.Member.Value -eq 'Add_Tick'},$true).Arguments[0].ScriptBlock.GetScriptBlock()
    function Update-SelectionLayout {
        for($i=0;$i -lt 3;$i++) {
            $window.Content.Measure([Windows.Size]::new(1084,641))
            $window.Content.Arrange([Windows.Rect]::new(0,0,1084,641))
            $window.Content.UpdateLayout()
            $null=$window.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle)
        }
    }
    try {
        Set-DeviceInventory (Get-DemoInventory)
        Update-SelectionLayout
        $script:PortalAttempts=0
        function Start-Process { $script:PortalAttempts++ }
        function Show-Toast { param($Message,$Kind) }
        Open-SelectedDevicePortal -Portal Intune
        Open-SelectedDevicePortal -Portal Entra
        Assert-True -Condition ($script:PortalAttempts -eq 0 -and -not $OpenIntuneButton.IsEnabled -and
            -not $OpenEntraButton.IsEnabled) -Name 'Demo mode disables portal links and refuses direct browser launch requests'
        $DetailPanel.MaxHeight=260
        Update-SelectionLayout
        $DetailPanel.ScrollToEnd()
        Update-SelectionLayout
        $scrolled=$DetailPanel.VerticalOffset
        $DeviceGrid.CurrentCell=[Windows.Controls.DataGridCellInfo]::new($DeviceGrid.Items[1], $DeviceGrid.Columns[1])
        $DeviceGrid.SelectedIndex=1
        Update-SelectionLayout
        Assert-True -Condition ($scrolled -gt 0 -and $DetailPanel.VerticalOffset -eq 0 -and $DetailDeviceName.Text -eq 'DEMO-DEVICE-BRAVO') -Name 'Changing devices returns a scrolled detail pane to the new device identity'

        # Dispatch a shortcut before the timer can apply the new query. A copy
        # action is a recording stub, never a real clipboard or recovery request.
        $shortcut=[pscustomobject]@{Key=[Windows.Input.Key]::C; KeyboardDevice=[pscustomobject]@{Modifiers=([Windows.Input.ModifierKeys]::Control -bor [Windows.Input.ModifierKeys]::Shift)}; Handled=$false}
        $script:PendingSecretRequest=[pscustomobject]@{Kind='LAPS'}
        $SearchBox.Text='DEMO-DEVICE-ALPHA'
        & $keys $window $shortcut
        Assert-True -Condition ($script:RecoveryRequestCanceled -and $shortcut.Handled -and $script:Actions.Count -eq 0 -and -not $CopyDeviceDetailsButton.IsEnabled -and -not $OpenIntuneButton.IsEnabled) -Name 'Typing cancels pending recovery and blocks stale keyboard, ticket and portal actions during search debounce'
        & {
            $SearchBox=[pscustomobject]@{IsKeyboardFocusWithin=$true}
            $DeviceGrid=[pscustomobject]@{TookFocus=$false}
            $DeviceGrid | Add-Member -MemberType ScriptMethod -Name Focus -Value { $this.TookFocus=$true }
            Set-RecoveryActionFocus -Kind LAPS -Action Copy
            Assert-True -Condition (-not $DeviceGrid.TookFocus) -Name 'A canceled recovery completion does not take keyboard focus away from the search in progress'
        }
        $script:PendingSecretRequest=$null
        & $applySearch
        & $keys $window $shortcut
        Assert-True -Condition ($script:Actions.Count -eq 1 -and $script:Actions[0] -eq 'DEMO-DEVICE-ALPHA' -and $CopyDeviceDetailsButton.IsEnabled) -Name 'Copy targets the new selection only after the filtered rows and details agree'

        $BitLockerKeySelector.SelectedIndex=1
        $keyId=$BitLockerKeySelector.SelectedItem.Id
        $SearchBox.Clear()
        & $applySearch
        Assert-True -Condition ($DeviceGrid.SelectedItem -eq $DeviceGrid.CurrentItem -and $DeviceGrid.CurrentCell.Item -eq $DeviceGrid.SelectedItem -and $DetailDeviceName.Text -eq 'DEMO-DEVICE-ALPHA') -Name 'Clearing search keeps the grid keyboard cursor on the selected result instead of the previous device'
        Set-DeviceInventory (Get-DemoInventory)
        Assert-True -Condition ($DeviceGrid.SelectedItem -eq $DeviceGrid.CurrentCell.Item -and $DeviceGrid.CurrentColumn -eq $DeviceGrid.Columns[1] -and $BitLockerKeySelector.SelectedItem.Id -eq $keyId) -Name 'A new inventory snapshot restores the selected row, keyboard column and recovery-key selection together'

        # The two demo key IDs share the first eight characters. A search for
        # the older record must not leave the newest key armed on the same row.
        $BitLockerKeySelector.SelectedIndex=0
        $SearchBox.Text=$keyId.ToUpperInvariant()
        & $applySearch
        Assert-True -Condition ($script:ActiveRecoveryTab -eq 'BitLocker' -and $BitLockerKeySelector.SelectedItem.Id -eq $keyId -and
            $BitLockerKeyIdText.Text -eq "ID $keyId" -and $CopyRecoveryKeyButton.IsEnabled) -Name 'Full key ID search selects the exact record and disambiguates duplicate prefixes'
        $BitLockerKeySelector.SelectedIndex=0
        $manualId=$BitLockerKeySelector.SelectedItem.Id
        Set-RecoveryTab -Tab LAPS
        Set-DeviceInventory (Get-DemoInventory)
        Assert-True -Condition ($script:ActiveRecoveryTab -eq 'LAPS' -and $BitLockerKeySelector.SelectedItem.Id -eq $manualId) -Name 'Refresh does not reapply an old exact search over a later key and tab choice'
        $BitLockerKeySelector.SelectedIndex=0
        Set-RecoveryTab -Tab LAPS
        $OnlyReadyCheckBox.IsChecked=$true
        Refresh-DeviceFilter
        Assert-True -Condition ($script:ActiveRecoveryTab -eq 'LAPS' -and $BitLockerKeySelector.SelectedItem.Id -eq $manualId) -Name 'Toggling a filter does not override a newer choice on the same device'
        $SearchBox.Text=$keyId.Substring(0,8)
        & $applySearch
        & $keys $window $shortcut
        Assert-True -Condition ($script:Actions.Count -eq 1 -and $null -eq $BitLockerKeySelector.SelectedItem -and
            -not $CopyRecoveryKeyButton.IsEnabled -and -not $RevealRecoveryKeyButton.IsEnabled -and $BitLockerKeySelector.IsEnabled) -Name 'A shared key prefix requires an explicit picker choice before recovery'
        $BitLockerKeySelector.SelectedIndex=1
        Assert-True -Condition ($CopyRecoveryKeyButton.IsEnabled -and $BitLockerKeyIdText.Text -eq "ID $keyId") -Name 'Explicit picker selection resolves a shared prefix'
        Set-DeviceInventory (Get-DemoInventory)
        Assert-True -Condition ($null -ne $BitLockerKeySelector.SelectedItem -and $BitLockerKeySelector.SelectedItem.Id -eq $keyId -and
            $CopyRecoveryKeyButton.IsEnabled) -Name 'Refreshing a shared-prefix search keeps the explicit key choice when the key still exists'
        $SearchBox.Clear()
        & $applySearch

        # Model an open picker without creating a popup on the desktop.
        & {
            $BitLockerKeySelector=[pscustomobject]@{IsDropDownOpen=$true}
            $script:ActiveRecoveryTab='BitLocker'
            & $keys $window $shortcut
            Assert-True -Condition ($script:Actions.Count -eq 1) -Name 'The copy shortcut waits for confirmation of a key selection in an open picker'
            $script:RevealedSecretKind='BitLocker'
            $script:CurrentBitLockerKey=[pscustomobject]@{RecoveryKey='synthetic'}
            $script:RecoveryRequestCanceled=$false
            $script:PendingSecretRequest=[pscustomobject]@{Kind='BitLocker'}
            $escape=[pscustomobject]@{Key=[Windows.Input.Key]::Escape; KeyboardDevice=[pscustomobject]@{Modifiers=[Windows.Input.ModifierKeys]::None}; Handled=$false}
            & $keys $window $escape
            Assert-True -Condition (-not $escape.Handled -and $null -eq $script:CurrentBitLockerKey -and $script:RecoveryRequestCanceled) -Name 'Escape hides and cancels immediately while still allowing native key picker dismissal'
            $script:PendingSecretRequest=$null
        }

        $script:RevealedSecretKind='BitLocker'
        $script:CurrentBitLockerKey=[pscustomobject]@{RecoveryKey='synthetic'}
        $BitLockerKeyText.Text='synthetic'
        $script:SecretVerificationGeneration=1
        $script:SecretVerifiedUntil=[DateTimeOffset]::MinValue
        $secretVerificationMode='Preferred'
        $script:HiddenBeforePrompt=$false
        function Start-LocalSecretVerification { $script:HiddenBeforePrompt=$null -eq $script:CurrentBitLockerKey -and $BitLockerKeyText.Text -ne 'synthetic' }
        Request-SecretAction -Kind BitLocker -Action Copy
        Assert-True -Condition $script:HiddenBeforePrompt -Name 'An expired grant hides visible recovery data before requesting fresh verification'
        $script:PendingSecretRequest=$null

        $script:RevealedSecretKind='BitLocker'
        $script:CurrentBitLockerKey=[pscustomobject]@{RecoveryKey='synthetic'}
        $BitLockerKeyText.Text='synthetic'
        Set-InventoryLoadingState
        Assert-True -Condition ($null -eq $script:CurrentBitLockerKey -and $BitLockerKeyText.Text -ne 'synthetic' -and -not $RevealRecoveryKeyButton.IsEnabled) -Name 'Refresh hides recovery data before disabling the Hide action'
        $script:RevealedSecretKind='LAPS'
        $script:CurrentCredential=[pscustomobject]@{Password='synthetic'}
        $PasswordText.Text='synthetic'
        Set-AuthenticationDisplay -SignedIn $false -Text 'Connecting...'
        Assert-True -Condition ($null -eq $script:CurrentCredential -and $PasswordText.Text -ne 'synthetic') -Name 'Reconnecting removes any visible password behind the sign-in overlay'

        $SearchBox.Text='no match'
        & $applySearch
        Assert-True -Condition ($null -eq $DeviceGrid.SelectedItem -and $null -eq $DeviceGrid.CurrentItem -and $BitLockerKeySelector.Items.Count -eq 0 -and $BitLockerKeyIdText.Text -eq '' -and
            -not $CopyRecoveryKeyButton.IsEnabled -and -not $CopyPasswordButton.IsEnabled -and -not $CopyDeviceDetailsButton.IsEnabled -and $NoSelectionPanel.Visibility -eq 'Visible') -Name 'An empty search disables stale actions and removes key records from the previous selection'

        $SearchBox.Clear()
        & $applySearch
        $standaloneKey=[pscustomobject]@{id='aaaaaaaa-1111-4111-8111-111111111111';deviceId='33333333-3333-4333-8333-333333333333'}
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($standaloneKey))
        Assert-True -Condition ($UnmanagedHeading.Text -eq 'Recovery only' -and $UnmanagedDescription.Text -eq 'No matching Intune or Entra device record' -and
            $DetailDeviceName.Text.Contains($standaloneKey.deviceId) -and $EntraOnlyFilterContainer.Visibility -eq 'Collapsed' -and
            $BitLockerKeySelector.SelectedItem.Id -eq $standaloneKey.id) -Name 'A key-only snapshot shows its device ID without implying a directory or managed record'
    }
    finally {
        $searchDebounceTimer.Stop()
        $window.Close()
    }
}
