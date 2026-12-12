# Exercise production inventory/filter functions with real WPF event dispatch and
# fictional metadata only. No window, authentication, or tenant connection is used.
& {
    Add-Type -AssemblyName PresentationFramework
    foreach ($functionName in @('Update-FilteredCount', 'Get-DeviceFilter', 'Sync-RecoveryKeySearch', 'Refresh-DeviceFilter', 'Set-DeviceInventory')) {
        $functionAst = $mainAst.Find({ param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $true)
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    function Get-SelectedDevice { return $DeviceGrid.SelectedItem }
    function Update-DetailPanel { }
    $DeviceGrid = [System.Windows.Controls.DataGrid]::new()
    $DeviceGrid.CanUserAddRows = $false
    $DeviceGrid.IsSynchronizedWithCurrentItem = $false
    $BitLockerKeySelector = [System.Windows.Controls.ComboBox]::new()
    $SearchBox = [System.Windows.Controls.TextBox]::new()
    $searchDebounceTimer = [Windows.Threading.DispatcherTimer]::new()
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
    $alpha='11111111-1111-4111-8111-111111111111'
    $bravo='22222222-2222-4222-8222-222222222222'
    $fixture=@{
        ManagedDevices=@([pscustomobject]@{id='33333333-3333-4333-8333-333333333333';azureADDeviceId=$alpha;deviceName='DEMO-DEVICE-ALPHA';operatingSystem='Windows'})
        EntraDevices=@([pscustomobject]@{deviceId=$bravo;displayName='DEMO-DEVICE-BRAVO';operatingSystem='Windows'})
        LapsMetadata=@([pscustomobject]@{id=$alpha},[pscustomobject]@{id=$bravo})
        BitLockerMetadata=@([pscustomobject]@{id='44444444-4444-4444-8444-444444444444';deviceId=$alpha})
    }
    $managed,$entra=Merge-IntuneLapsDeviceData @fixture
    Set-DeviceInventory @($managed, $entra)
    $EntraOnlyCheckBox.IsChecked = $true
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $script:DeviceView.GetItemAt(0) -eq $entra -and $null -eq $DeviceGrid.SelectedItem) -Name 'The Entra-only filter shows the matching device without selecting it'
    $DeviceGrid.SelectedItem=$entra
    Set-DeviceInventory @($managed)
    Assert-True -Condition ($EntraOnlyCheckBox.IsChecked -eq $false -and $EntraOnlyFilterContainer.Visibility -eq 'Collapsed') -Name 'Refresh with no Entra-only devices clears and hides the unavailable filter'
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $DeviceCountText.Text -like '1 shown*' -and $EmptyState.Visibility -eq 'Collapsed' -and $null -eq $DeviceGrid.SelectedItem) -Name 'Clearing a vanished Entra-only filter never transfers the device selection'

    Set-DeviceInventory @($managed, $entra)
    $EntraOnlyCheckBox.IsChecked = $true
    $SearchBox.Text = 'does-not-match'
    Set-DeviceInventory @($managed)
    Assert-True -Condition ($script:DeviceView.Count -eq 0 -and $DeviceCountText.Text -like '0 shown*' -and $EmptyState.Visibility -eq 'Visible' -and $null -eq $DeviceGrid.SelectedItem) -Name 'Clearing Entra-only preserves an independent search and its genuine empty state'

    Set-DeviceInventory -Devices @()
    Assert-True -Condition ($script:DeviceView.IsEmpty -and $script:AllDevices.Count -eq 0 -and $null -eq $DeviceGrid.SelectedItem -and $EmptyState.Visibility -eq 'Visible' -and $EmptyStateTitle.Text -eq 'No Windows computers found' -and $DeviceCountText.Text -like '0 shown*') -Name 'A successful empty inventory replaces old rows with a consistent empty state without throwing'
    $SearchBox.Clear()
    Set-DeviceInventory -Devices @($managed)
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $null -eq $DeviceGrid.SelectedItem -and $EmptyState.Visibility -eq 'Collapsed') -Name 'A later successful inventory recovers from the empty state'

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

    $pendingA,$pendingB=Merge-IntuneLapsDeviceData -ManagedDevices @(
        [pscustomobject]@{azureADDeviceId=[guid]::Empty;id='aaaaaaaa-1111-4111-8111-111111111111';deviceName='DEMO-DEVICE-PENDING-A';operatingSystem='Windows'}
        [pscustomobject]@{azureADDeviceId=[guid]::Empty;id='bbbbbbbb-2222-4222-8222-222222222222';deviceName='DEMO-DEVICE-PENDING-B';operatingSystem='Windows'}
    )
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
    $linked=[pscustomobject]@{id=$pendingB.IntuneDeviceId;azureADDeviceId=$alpha;deviceName=$pendingB.DeviceName;operatingSystem='Windows'}
    Set-DeviceInventory @(Merge-IntuneLapsDeviceData -ManagedDevices @($linked) -LapsMetadata @([pscustomobject]@{id=$alpha}))
    Assert-True -Condition ($pendingB.IdentityDisplay.Contains($pendingB.IntuneDeviceId) -and $null -eq $DeviceGrid.SelectedItem -and
        $DeviceGrid.Items[0].LapsAvailable) -Name 'An Intune row that gains a recovery-capable Entra ID requires a fresh choice'
    Assert-True -Condition ($null -eq $script:DeviceView.Filter) -Name 'An unfiltered inventory skips the per-row search predicate'
    $OnlyReadyCheckBox.IsChecked=$true

    # Measure representative inventory work without a machine-dependent time assertion.
    $SearchBox.Clear()
    $largeManaged=[Collections.Generic.List[object]]::new()
    $largeDirectory=[Collections.Generic.List[object]]::new()
    $largeBackups=[Collections.Generic.List[object]]::new()
    $largeKeys=[Collections.Generic.List[object]]::new()
    for ($index=0; $index -lt 5000; $index++) {
        $id='00000000-0000-4000-8000-{0:d12}' -f $index
        $name='DEMO-DEVICE-{0:d5}' -f $index
        if ($index % 10 -eq 0) {
            $largeDirectory.Add([pscustomobject]@{deviceId=$id;displayName=$name;operatingSystem='Windows'})
        } else {
            $largeManaged.Add([pscustomobject]@{id=('11111111-1111-4111-8111-{0:d12}' -f $index);azureADDeviceId=$id;deviceName=$name;operatingSystem='Windows'})
        }
        $largeBackups.Add([pscustomobject]@{id=$id})
        $largeKeys.Add([pscustomobject]@{id=('22222222-2222-4222-8222-{0:d12}' -f $index);deviceId=$id})
    }
    $largeInputs=@{
        ManagedDevices=$largeManaged.ToArray();EntraDevices=$largeDirectory.ToArray()
        LapsMetadata=$largeBackups.ToArray();BitLockerMetadata=$largeKeys.ToArray()
    }
    $inventoryFixture=@(Merge-IntuneLapsDeviceData @largeInputs)
    $loadWatch = [Diagnostics.Stopwatch]::StartNew()
    Set-DeviceInventory $inventoryFixture
    $loadWatch.Stop()
    $searchWatch = [Diagnostics.Stopwatch]::StartNew()
    $SearchBox.Text = '  DEMO-DEVICE-04999  '
    Refresh-DeviceFilter
    $searchWatch.Stop()
    Assert-True -Condition ($script:DeviceView.Count -eq 1 -and $DeviceGrid.Items[0].DeviceName -eq 'DEMO-DEVICE-04999' -and $null -eq $DeviceGrid.SelectedItem) -Name '5,000-row search normalizes text and leaves the correct match ready for selection'
    $DeviceGrid.SelectedIndex=0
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
        'Initialize-GraphWorker','Start-GraphOperation','Complete-GraphOperation','Get-OperationResultObject','Process-OperationOutput','Reset-InventoryControls','Stop-InventoryLoad',
        'Get-DemoInventory','Open-SelectedDevicePortal','Cancel-PendingRecoveryAction','Set-InventoryLoadingState','Set-AuthenticationDisplay',
        'Update-DetailPanel','Update-FilteredCount','Get-DeviceFilter','Sync-RecoveryKeySearch','Refresh-DeviceFilter','Complete-DeviceSearch',
        'Set-DeviceInventory','Get-SelectedDevice','Clear-SecretDisplay','Update-ClipboardStatusForSelection',
        'Set-PasswordStatus','Set-BitLockerStatus','Set-RecoveryTab','Update-BitLockerSelection',
        'Update-OperationControls','Restore-SecretActionControls','Set-SecretActionBusy','Set-RecoveryActionFocus','Request-SecretAction'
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
        Assert-True -Condition ($null -eq $DeviceGrid.SelectedItem -and $null -eq $DeviceGrid.CurrentItem -and
            -not $CopyPasswordButton.IsEnabled -and -not $CopyRecoveryKeyButton.IsEnabled) -Name 'Loading inventory does not preselect a recovery target'
        $DeviceGrid.SelectedIndex=0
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
        Assert-True -Condition ($null -eq $DeviceGrid.SelectedItem -and $script:Actions.Count -eq 0) -Name 'A search that hides the selection cannot retarget the copy shortcut'
        $confirmSearch=$mainAst.Find({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq '$SearchBox' -and $n.Member.Value -eq 'Add_PreviewKeyDown'},$true).Arguments[0].ScriptBlock.GetScriptBlock()
        $enter=[pscustomobject]@{Key=[Windows.Input.Key]::Enter; IsRepeat=$false; KeyboardDevice=[pscustomobject]@{Modifiers=[Windows.Input.ModifierKeys]::None}; Handled=$false}
        & $confirmSearch $SearchBox $enter
        & $keys $window $shortcut
        Assert-True -Condition ($script:Actions.Count -eq 1 -and $script:Actions[0] -eq 'DEMO-DEVICE-ALPHA' -and $CopyDeviceDetailsButton.IsEnabled) -Name 'Copy targets the new selection only after the filtered rows and details agree'

        $BitLockerKeySelector.SelectedIndex=1
        $keyId=$BitLockerKeySelector.SelectedItem.Id
        $choice=$BitLockerKeySelector.ItemTemplate.LoadContent()
        $choice.DataContext=$BitLockerKeySelector.SelectedItem
        $choice.Measure([Windows.Size]::new(300,[double]::PositiveInfinity))
        $choice.Arrange([Windows.Rect]::new(0,0,300,$choice.DesiredSize.Height))
        $choice.UpdateLayout()
        $null=$choice.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle)
        Assert-True -Condition ($choice.Children[0].Text -eq $BitLockerKeySelector.SelectedItem.VolumeDisplay -and
            $choice.Children[1].Text -eq "Backed up $($BitLockerKeySelector.SelectedItem.CreatedDisplay)" -and
            [Windows.Controls.Grid]::GetRow($choice.Children[1]) -gt [Windows.Controls.Grid]::GetRow($choice.Children[0])) -Name 'Recovery-key choices bind volume and backup date to two lines of the read-only record'
        $SearchBox.Clear()
        & $applySearch
        Assert-True -Condition ($DeviceGrid.SelectedItem -eq $DeviceGrid.CurrentItem -and $DeviceGrid.CurrentCell.Item -eq $DeviceGrid.SelectedItem -and $DetailDeviceName.Text -eq 'DEMO-DEVICE-ALPHA') -Name 'Clearing search keeps the grid keyboard cursor on the selected result instead of the previous device'
        Set-DeviceInventory (Get-DemoInventory)
        Assert-True -Condition ($DeviceGrid.SelectedItem -eq $DeviceGrid.CurrentCell.Item -and $DeviceGrid.CurrentColumn -eq $DeviceGrid.Columns[1] -and $BitLockerKeySelector.SelectedItem.Id -eq $keyId) -Name 'A new inventory snapshot restores the selected row, keyboard column and recovery-key selection together'

        # The two demo key IDs share the first eight characters. A search for
        # the older record must not leave the newest key armed on the same row.
        $BitLockerKeySelector.SelectedIndex=0
        Set-RecoveryTab -Tab LAPS
        $lapsPeer=[Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($LapsTabButton)
        $keyPeer=[Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($BitLockerTabButton)
        $lapsActive=$lapsPeer.GetItemStatus() -eq 'Selected' -and $keyPeer.GetItemStatus() -eq ''
        $DetailPanel.ScrollToEnd()
        Update-SelectionLayout
        $SearchBox.Text=$keyId.ToUpperInvariant()
        & $applySearch
        Assert-True -Condition ($script:ActiveRecoveryTab -eq 'BitLocker' -and $BitLockerKeySelector.SelectedItem.Id -eq $keyId -and
            $BitLockerKeyIdText.Text -eq "ID $keyId" -and $CopyRecoveryKeyButton.IsEnabled) -Name 'Full key ID search selects the exact record and disambiguates duplicate prefixes'
        Update-SelectionLayout
        $idTop=$BitLockerKeyIdText.TranslatePoint([Windows.Point]::new(0,0),$DetailPanel).Y
        Assert-True -Condition ($idTop -ge 0 -and $idTop+$BitLockerKeyIdText.ActualHeight -le $DetailPanel.ActualHeight) -Name 'A same-device search scrolls the matching identifier into view'
        Assert-True -Condition ($lapsActive -and $keyPeer.GetItemStatus() -eq 'Selected' -and $lapsPeer.GetItemStatus() -eq '') -Name 'Automation reports the active recovery method as a search changes the copy shortcut target'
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
        $AccountNameText.Text='DemoLocalAdmin'
        Clear-SecretDisplay
        Restore-SecretActionControls
        Assert-True -Condition ($CopyAccountButton.IsEnabled -and $AccountNameText.Text -eq 'DemoLocalAdmin') -Name 'Hiding the password keeps the username available in the same session'
        & {
            function Clear-SecretVerificationState { }
            function Clear-AuthenticationClipboard { param([switch]$NonBlocking) }
            $hook=$mainAst.Find({param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$sessionMessageHook'},$true)
            . ([scriptblock]::Create($hook.Extent.Text))
            $handled=$false
            $null=$sessionMessageHook.Invoke([IntPtr]::Zero,0x02B1,[IntPtr]7,[IntPtr]::Zero,[ref]$handled)
            Restore-SecretActionControls
            Assert-True -Condition (-not $CopyAccountButton.IsEnabled -and $AccountNameText.Text -eq 'Account name not loaded') -Name 'A simulated lock forgets a retrieved username even after its password was hidden'
        }
        $AccountNameText.Text='DemoLocalAdmin'
        $script:RevealedSecretKind='LAPS'
        $script:CurrentCredential=[pscustomobject]@{Password='synthetic'}
        $PasswordText.Text='synthetic'
        Set-AuthenticationDisplay -SignedIn $false -Text 'Connecting...'
        Assert-True -Condition ($null -eq $script:CurrentCredential -and $PasswordText.Text -ne 'synthetic') -Name 'Reconnecting removes any visible password behind the sign-in overlay'

        Restore-SecretActionControls
        Assert-True -Condition (-not $CopyAccountButton.IsEnabled -and $AccountNameText.Text -eq 'Account name not loaded') -Name 'Reconnect cannot revive a username from the old connection'
        $SearchBox.Text='no match'
        & $applySearch
        Assert-True -Condition ($null -eq $DeviceGrid.SelectedItem -and $null -eq $DeviceGrid.CurrentItem -and $BitLockerKeySelector.Items.Count -eq 0 -and $BitLockerKeyIdText.Text -eq '' -and
            -not $CopyRecoveryKeyButton.IsEnabled -and -not $CopyPasswordButton.IsEnabled -and -not $CopyDeviceDetailsButton.IsEnabled -and $NoSelectionPanel.Visibility -eq 'Visible') -Name 'An empty search disables stale actions and removes key records from the previous selection'

        $SearchBox.Clear()
        & $applySearch
        $standaloneKey=[pscustomobject]@{id='aaaaaaaa-1111-4111-8111-111111111111';deviceId='33333333-3333-4333-8333-333333333333'}
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($standaloneKey))
        $DeviceGrid.SelectedIndex=0
        Assert-True -Condition ($UnmanagedHeading.Text -eq 'Recovery only' -and $UnmanagedDescription.Text -eq 'No matching Intune or Entra device record' -and
            $DetailDeviceName.Text.Contains($standaloneKey.deviceId) -and $EntraOnlyFilterContainer.Visibility -eq 'Collapsed' -and
            $BitLockerKeySelector.SelectedItem.Id -eq $standaloneKey.id) -Name 'A key-only snapshot shows its device ID without implying a directory or managed record'
        Set-AuthenticationDisplay -SignedIn $true -Text 'Demo'
        # The first device contains the query only at the end of a key ID.
        # Only the second device has a key that actually starts with it.
        $suffix=[pscustomobject]@{id='aaaaaaaa-1111-4111-8111-1111a2222222';deviceId='11111111-1111-4111-8111-111111111111'}
        $unique=[pscustomobject]@{id='a2222222-2222-4222-8222-222222222222';deviceId='22222222-2222-4222-8222-222222222222'}
        $additional=[pscustomobject]@{id='a2222222-2222-4222-8222-222222222223';deviceId=$unique.deviceId}
        $SearchBox.Clear()
        & $applySearch
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($suffix,$unique))
        $DeviceGrid.SelectedIndex=0
        $SearchBox.Text='A2222222'
        & $confirmSearch $SearchBox $enter
        Assert-True -Condition ($DeviceGrid.Items.Count -eq 1 -and $DeviceGrid.SelectedItem.EntraDeviceId -eq $unique.deviceId -and
            $BitLockerKeySelector.SelectedItem.Id -eq $unique.id) -Name 'An ID suffix on the old device cannot steal an exact key prefix search'
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($unique))
        Restore-SecretActionControls
        Assert-True -Condition ($BitLockerKeySelector.SelectedItem.Id -eq $unique.id -and
            $CopyRecoveryKeyButton.IsEnabled -and $RevealRecoveryKeyButton.IsEnabled) -Name 'One key matching the prefix is initially selected'
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($unique,$additional))
        Restore-SecretActionControls
        $priorActions=$script:Actions.Count
        & $keys $window $shortcut
        Assert-True -Condition ($null -eq $BitLockerKeySelector.SelectedItem -and $BitLockerKeySelector.IsEnabled -and
            -not $CopyRecoveryKeyButton.IsEnabled -and -not $RevealRecoveryKeyButton.IsEnabled -and
            $script:Actions.Count -eq $priorActions) -Name 'Refresh changing a unique prefix to an ambiguous one requires confirmation again'
        $BitLockerKeySelector.SelectedIndex=0
        $replacement = if ($BitLockerKeySelector.SelectedItem.Id -eq $unique.id) { $additional } else { $unique }
        foreach ($iteration in 1..2) {
            Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($replacement))
            Restore-SecretActionControls
            & $keys $window $shortcut
            Assert-True -Condition ($null -eq $BitLockerKeySelector.SelectedItem -and $BitLockerKeySelector.IsEnabled -and
                -not $CopyRecoveryKeyButton.IsEnabled -and -not $RevealRecoveryKeyButton.IsEnabled -and
                $script:Actions.Count -eq $priorActions) -Name 'A replacement key with the same short ID needs an explicit choice across refreshes'
        }
        $priorActions=$script:Actions.Count
        $BitLockerKeySelector.SelectedIndex=0
        & $keys $window $shortcut
        Assert-True -Condition ($CopyRecoveryKeyButton.IsEnabled -and $RevealRecoveryKeyButton.IsEnabled -and
            $script:Actions.Count -eq $priorActions+1) -Name 'Selecting the replacement explicitly restores the keyboard action'

        # A queued search must resolve against the records it was typed for.
        $priorActions=$script:Actions.Count
        $SearchBox.Clear()
        & $applySearch
        $SearchBox.Text=$replacement.id.Substring(0,8)
        $rotated=if ($replacement.id -eq $unique.id) { $additional } else { $unique }
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($rotated))
        Restore-SecretActionControls
        if ($searchDebounceTimer.IsEnabled) { & $applySearch }
        & $keys $window $shortcut
        Assert-True -Condition ($script:Actions.Count -eq $priorActions -and $DetailPanel.IsEnabled -and
            $BitLockerKeySelector.IsEnabled -and $null -eq $BitLockerKeySelector.SelectedItem -and
            -not $RevealRecoveryKeyButton.IsEnabled) -Name 'A refresh during search debounce cannot silently arm a replacement with the same prefix'

        $SearchBox.Clear()
        & $applySearch
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($unique,$additional))
        $BitLockerKeySelector.SelectedIndex=0
        $targetId=$BitLockerKeySelector.Items[1].Id
        $SearchBox.Text=$targetId
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -BitLockerMetadata @($unique,$additional))
        Restore-SecretActionControls
        Assert-True -Condition (-not $searchDebounceTimer.IsEnabled -and $DetailPanel.IsEnabled -and
            $CopyRecoveryKeyButton.IsEnabled -and $BitLockerKeySelector.SelectedItem.Id -eq $targetId) -Name 'Refresh honors an in-progress exact search for another existing record once'

        # Bind the actual worker result to the same grid. Use an isolated
        # runspace with module auto-loading disabled and only synthetic data.
        $SearchBox.Clear()
        & $applySearch
        $OnlyReadyCheckBox.IsChecked=$false
        $enrollment=[pscustomobject]@{id='77777777-7777-4777-8777-777777777777';azureADDeviceId=$unique.deviceId;deviceName='DEMO-DEVICE-BEFORE';operatingSystem='Windows'}
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -ManagedDevices @($enrollment) -BitLockerMetadata @($replacement))
        $operationsPath=$productionOperations
        $waiting=$null
        $script:GraphPowerShell=$script:GraphRunspace=$null
        try {
            Initialize-GraphWorker
            $null=$script:GraphPowerShell.AddScript({
                Import-Module Microsoft.PowerShell.Utility
                $global:PSModuleAutoLoadingPreference='None'
                $global:batchCount=0
                function global:Start-Sleep {
                    param([int]$Seconds)
                    $global:waiting.Set()
                    Microsoft.PowerShell.Utility\Start-Sleep -Seconds $Seconds
                }
                function global:Invoke-MgGraphRequest {
                    param($Method,$Uri,$Body,$ContentType,$OutputType,$ErrorAction)
                    switch -Wildcard ($Uri) {
                        '*/managedDevices?*' {
                            return '{"value":[{"id":"88888888-8888-4888-8888-888888888888","azureADDeviceId":"22222222-2222-4222-8222-222222222222","deviceName":"DEMO-DEVICE-AFTER","operatingSystem":"Windows"}]}' | ConvertFrom-Json
                        }
                        '*/$batch' {
                            $global:batchCount++
                            if ($global:throttle) {
                                return '{"responses":[{"id":"1","status":429,"headers":{"Retry-After":"25"}}]}' | ConvertFrom-Json
                            }
                            return '{"responses":[{"id":"1","status":200,"body":{"value":[{"id":"99999999-9999-4999-8999-999999999999","displayName":"Assigned User"}]}}]}' | ConvertFrom-Json
                        }
                        '*/deviceLocalCredentials?*' {
                            return '{"value":[{"id":"22222222-2222-4222-8222-222222222222"}]}' | ConvertFrom-Json
                        }
                        '*/devices?*' {
                            return '{"value":[{"id":"33333333-3333-4333-8333-333333333333","deviceId":"11111111-1111-4111-8111-111111111111","displayName":"DEMO-DEVICE-A","operatingSystem":"Windows"}]}' | ConvertFrom-Json
                        }
                        default { return [pscustomobject]@{value=@()} }
                    }
                }
            }).Invoke()
            if ($script:GraphPowerShell.HadErrors) { throw 'Failed to initialize the synthetic inventory worker.' }

            # Stop the actual background sleep before a second request. The
            # same worker must remain reusable without publishing partial data.
            $session=$script:GraphRunspace.SessionStateProxy
            $waiting=[Threading.ManualResetEventSlim]::new()
            $session.SetVariable('waiting',$waiting)
            $session.SetVariable('throttle',$true)
            $priorRow=$DeviceGrid.SelectedItem
            Set-InventoryLoadingState
            $null=Start-GraphOperation -Name Inventory -Arguments @($modulePath)
            if (-not $waiting.Wait(10000)) { throw 'Synthetic worker did not enter the retry delay.' }
            Stop-InventoryLoad
            $stopping=$script:CurrentOperation
            if (-not $stopping.AsyncResult.AsyncWaitHandle.WaitOne(5000) -or
                -not $stopping.StopAsyncResult.AsyncWaitHandle.WaitOne(5000)) { throw 'Cancellation did not interrupt the retry delay.' }
            Process-OperationOutput
            $session.SetVariable('throttle',$false)
            Assert-True -Condition ($null -eq $script:CurrentOperation -and $session.GetVariable('batchCount') -eq 1 -and
                $null -ne $priorRow -and [object]::ReferenceEquals($priorRow,$DeviceGrid.SelectedItem) -and
                $RefreshButtonText.Text -eq 'Refresh' -and $CopyDeviceDetailsButton.IsEnabled -and $script:IsSignedIn) -Name 'Cancel interrupts a throttled batch and leaves the previous snapshot and selection intact'

            Set-InventoryLoadingState
            $null=Start-GraphOperation -Name Inventory -Arguments @($modulePath)
            if (-not $script:CurrentOperation.AsyncResult.AsyncWaitHandle.WaitOne(10000)) { throw 'Synthetic inventory worker timed out.' }
            $workerRows=$script:CurrentOperation.Output[0].Devices
            Process-OperationOutput
            Update-SelectionLayout
            Assert-True -Condition ($workerRows -is [M365Workbench.DeviceRow[]] -and
                [object]::ReferenceEquals($workerRows,$DeviceGrid.ItemsSource.SourceCollection)) -Name 'The grid binds the typed worker snapshot without copying the rows'
            Assert-True -Condition ($DeviceGrid.Items.Count -eq 2 -and $DeviceGrid.SelectedIndex -eq 1 -and
                $DeviceGrid.CurrentItem.EntraDeviceId -eq $unique.deviceId -and $DetailDeviceName.Text -eq 'DEMO-DEVICE-AFTER' -and
                $DetailPrimaryUser.Text -eq 'Assigned User' -and $DeviceGrid.CurrentItem.IntuneDeviceId -ne $enrollment.id) -Name 'The real worker and grid keep the same device and update the assignment after re-enrollment'
            $beforeSwitch=$script:Actions.Count
            & $keys $window $shortcut
            Assert-True -Condition ($script:ActiveRecoveryTab -eq 'BitLocker' -and -not $CopyRecoveryKeyButton.IsEnabled -and
                -not $RevealRecoveryKeyButton.IsEnabled -and $BitLockerKeySelector.Items.Count -eq 0 -and
                $BitLockerKeyIdText.Text -eq '' -and $script:Actions.Count -eq $beforeSwitch) -Name 'Losing the last key clears the picker without redirecting the keyboard action to a password'
            Set-RecoveryTab -Tab LAPS
            & $keys $window $shortcut
            Assert-True -Condition ($script:Actions.Count -eq $beforeSwitch+1) -Name 'The operator can explicitly select the available password action'
            $beforeSwitch=$script:Actions.Count
            $returningKey=if ($replacement.id -eq $unique.id) { $additional } else { $unique }
            Set-DeviceInventory @(Merge-IntuneLapsDeviceData -ManagedDevices @($enrollment) -BitLockerMetadata @($returningKey))
            & $keys $window $shortcut
            Assert-True -Condition ($script:ActiveRecoveryTab -eq 'LAPS' -and -not $CopyPasswordButton.IsEnabled -and
                $script:Actions.Count -eq $beforeSwitch) -Name 'Losing the LAPS backup does not redirect the shortcut to a recovery key'
            Set-RecoveryTab -Tab BitLocker
            & $keys $window $shortcut
            Assert-True -Condition ($null -eq $BitLockerKeySelector.SelectedItem -and $BitLockerKeySelector.IsEnabled -and
                -not $CopyRecoveryKeyButton.IsEnabled -and -not $RevealRecoveryKeyButton.IsEnabled -and
                $script:Actions.Count -eq $beforeSwitch) -Name 'A replacement key still requires a choice after an intervening snapshot with no keys'
        }
        finally {
            if ($null -ne $script:GraphPowerShell) { $script:GraphPowerShell.Dispose() }
            if ($null -ne $script:GraphRunspace) { $script:GraphRunspace.Dispose() }
            if ($null -ne $waiting) { $waiting.Dispose() }
            $script:GraphPowerShell=$script:GraphRunspace=$null
        }

        # A recovery-ready filter can remove the current row even though
        # both devices still exist. An identical name is not a stable ID.
        $a=[pscustomobject]@{id='77777777-7777-4777-8777-777777777777';azureADDeviceId=$suffix.deviceId;deviceName='DEMO-DEVICE-TWIN';operatingSystem='Windows'}
        $b=[pscustomobject]@{id='88888888-8888-4888-8888-888888888888';azureADDeviceId='44444444-4444-4444-8444-444444444444';deviceName=$a.deviceName;operatingSystem='Windows'}
        $backup=[pscustomobject]@{id=$b.azureADDeviceId}
        $OnlyReadyCheckBox.IsChecked=$true
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -ManagedDevices @($a,$b) -BitLockerMetadata @($suffix) -LapsMetadata @($backup))
        $SearchBox.Text=$a.deviceName
        & $confirmSearch $SearchBox $enter
        Assert-True -Condition ($DeviceGrid.Items.Count -eq 2 -and $null -eq $DeviceGrid.SelectedItem) -Name 'Enter cannot guess which of two identically named devices to select'
        Update-SelectionLayout
        $gridPeer=[Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($DeviceGrid)
        $peers=@($gridPeer.GetChildren() | Where-Object { $_ -is [Windows.Automation.Peers.DataGridItemAutomationPeer] })
        foreach ($index in 0,1) {
            $twin=$DeviceGrid.Items[$index]
            $cell=$DeviceGrid.Columns[0].GetCellContent($twin)
            $label=[Windows.Media.VisualTreeHelper]::GetChild($cell,0)
            Assert-True -Condition ($peers[$index].GetName() -eq $twin.DeviceName -and
                $peers[$index].GetHelpText().Contains($twin.EntraDeviceId) -and $label.ToolTip.Contains($twin.EntraDeviceId) -and
                $label.ToolTip.Contains($twin.DeviceName)) -Name "Identical device names have distinct IDs in UI Automation and hover text (row $index)"
        }
        $DeviceGrid.SelectedItem=@($DeviceGrid.Items | Where-Object EntraDeviceId -eq $a.azureADDeviceId)[0]
        Update-SelectionLayout
        $identity=$window.FindName('DetailDeviceIdentity')
        Assert-True -Condition ($identity.Text.Contains($a.azureADDeviceId) -and $identity.ActualHeight -gt 0 -and
            $script:ActiveRecoveryTab -eq 'BitLocker') -Name 'The selected device shows its complete canonical Entra ID'
        $seen=[Collections.Generic.List[object]]::new()
        $observe=[Windows.Controls.SelectionChangedEventHandler]{
            param($sender,$e)
            foreach($row in $e.AddedItems){$seen.Add($row)}
        }
        $DeviceGrid.Add_SelectionChanged($observe)
        $before=$script:Actions.Count
        $enter.IsRepeat=$true
        foreach($refresh in 1..2){
            Set-InventoryLoadingState
            Set-DeviceInventory @(Merge-IntuneLapsDeviceData -ManagedDevices @($a,$b) -LapsMetadata @($backup))
            Restore-SecretActionControls
            Update-SelectionLayout
            & $confirmSearch $SearchBox $enter
            & $keys $window $shortcut
        }
        $DeviceGrid.Remove_SelectionChanged($observe)
        Assert-True -Condition ($DeviceGrid.Items.Count -eq 1 -and $seen.Count -eq 0 -and
            $null -eq $DeviceGrid.SelectedItem -and $null -eq $DeviceGrid.CurrentItem -and $NoSelectionPanel.Visibility -eq 'Visible' -and
            -not $CopyDeviceDetailsButton.IsEnabled -and -not $CopyPasswordButton.IsEnabled -and -not $RevealPasswordButton.IsEnabled -and
            $BitLockerKeySelector.Items.Count -eq 0 -and $script:Actions.Count -eq $before) -Name 'Losing a filtered BitLocker device never arms another LAPS device, even with Enter held across two refreshes'
        $OnlyReadyCheckBox.IsChecked=$false
        $SearchBox.Clear()
        & $applySearch
        & $keys $window $shortcut
        Assert-True -Condition ($null -eq $DeviceGrid.SelectedItem -and $script:Actions.Count -eq $before) -Name 'Removing filters does not silently restore a lost target'
        $DeviceGrid.SelectedItem=@($DeviceGrid.Items | Where-Object EntraDeviceId -eq $b.azureADDeviceId)[0]
        Update-SelectionLayout
        & $keys $window $shortcut
        Assert-True -Condition ($identity.Text.Contains($b.azureADDeviceId) -and $script:Actions.Count -eq $before+1) -Name 'Explicitly choosing the other ID updates details and restores its action'
        Set-DeviceInventory @(Merge-IntuneLapsDeviceData -ManagedDevices @($a) -LapsMetadata @([pscustomobject]@{id=$a.azureADDeviceId}))
        Restore-SecretActionControls
        & $keys $window $shortcut
        Assert-True -Condition ($null -eq $DeviceGrid.SelectedItem -and $script:Actions.Count -eq $before+1) -Name 'An unfiltered refresh cannot substitute a new Entra ID with the same name'

        # Invoke the real header through UI Automation. Unshown windows omit
        # the presenter from the root automation tree, so find its live peer.
        function Find-ColumnHeaders($node) {
            if ($node -is [Windows.Controls.Primitives.DataGridColumnHeadersPresenter]) { return $node }
            for ($i=0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($node); $i++) {
                $child=Find-ColumnHeaders ([Windows.Media.VisualTreeHelper]::GetChild($node,$i))
                if ($null -ne $child) { return $child }
            }
        }
        Set-DeviceInventory (Get-DemoInventory)
        Update-SelectionLayout
        $headers=[Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement((Find-ColumnHeaders $DeviceGrid))
        foreach ($direction in @('ascending','descending')) {
            $header=$headers.GetChildren()[0]
            $invoke=$header.GetPattern([Windows.Automation.Peers.PatternInterface]::Invoke)
            ([Windows.Automation.Provider.IInvokeProvider]$invoke).Invoke()
            Update-SelectionLayout
            $status=$header.GetItemStatus()
            Set-DeviceInventory (Get-DemoInventory)
            Update-SelectionLayout
            Assert-True -Condition ($status -eq "Sorted $direction" -and $headers.GetChildren()[0].GetItemStatus() -eq $status -and
                $script:DeviceView.SortDescriptions[0].Direction -eq $direction) -Name "The column header reports the actual $direction sort before and after refresh"
        }
    }
    finally {
        $searchDebounceTimer.Stop()
        $window.Close()
    }
}

# Two keys can share both a volume and a backup minute. Measure the real
# dropdown item template on its own to avoid opening a native WPF popup.
& {
    . ([scriptblock]::Create($mainAst.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-WorkbenchWindow'},$true).Extent.Text))
    $keys = @(foreach ($i in 1..2) {
        [pscustomobject]@{
            id="aaaaaaaa-1111-4111-8111-11111111111$i"
            deviceId='22222222-2222-4222-8222-222222222222'
            createdDateTime='2026-10-01T10:30:00Z'
            volumeType='operatingSystemVolume'
        }
    })
    $row=Merge-IntuneLapsDeviceData -BitLockerMetadata $keys
    foreach ($scale in 100,200) {
        $window=New-WorkbenchWindow -Markup $windowMarkup -TextScalePercent $scale
        try {
            $picker=$window.FindName('BitLockerKeySelector')
            foreach ($key in $row.BitLockerKeys) {
                $item=[Windows.Controls.ComboBoxItem]::new()
                $item.Style=$picker.ItemContainerStyle
                $item.DataContext=$item.Content=$key
                $item.ContentTemplate=$picker.ItemTemplate
                $item.Measure([Windows.Size]::new(230,[double]::PositiveInfinity))
                $item.Arrange([Windows.Rect]::new(0,0,230,$item.DesiredSize.Height))
                $item.UpdateLayout()
                $null=$item.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle)
                $id=$item.Template.FindName('RecoveryKeyItemId',$item)
                $peer=[Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($item)
                Assert-True -Condition ($null -ne $id -and $id.Text.Contains($key.Id) -and $id.ActualHeight -gt 0 -and
                    $id.ActualWidth -le 230 -and $id.TextWrapping -eq 'Wrap' -and $item.ActualHeight -le $picker.MaxDropDownHeight -and
                    $peer.GetName().Contains($key.Id)) -Name "Same-minute choices show and announce their full IDs at $scale% text"
            }
        }
        finally { $window.Close() }
    }
}
