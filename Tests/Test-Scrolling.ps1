# Actual production wheel handler and WPF templates, with fictional rows only.
# No visible window, input injection, sleep/resume, or live process modification.
& {
    Add-Type -AssemblyName PresentationFramework
    $scrollWindow=[Windows.Markup.XamlReader]::Parse($windowMarkup)
    $DeviceGrid=$scrollWindow.FindName('DeviceGrid')
    $items=@(1..100 | ForEach-Object {[pscustomobject]@{DeviceName=('DEMO-DEVICE-{0:000}' -f $_);PrimaryUser='Synthetic';Model='Fixture'}})
    $DeviceGrid.ItemsSource=$items
    . ([scriptblock]::Create($mainAst.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Find-DeviceScrollViewer'},$true).Extent.Text))
    $registration=$mainAst.Find({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq '$DeviceGrid' -and $n.Member.Value -eq 'Add_PreviewMouseWheel'},$true)
    . ([scriptblock]::Create($registration.Extent.Text))
    function Flush-ScrollLayout {
        for($i=0;$i -lt 3;$i++) {
            $scrollWindow.Content.Measure([Windows.Size]::new(1264,741))
            $scrollWindow.Content.Arrange([Windows.Rect]::new(0,0,1264,741))
            $scrollWindow.Content.UpdateLayout()
            $null=$scrollWindow.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::ApplicationIdle)
        }
    }
    function Send-ScrollFixtureWheel {
        param([int]$Delta=-120,[switch]$DeferLayout)
        $wheel=[Windows.Input.MouseWheelEventArgs]::new([Windows.Input.Mouse]::PrimaryDevice,0,$Delta)
        $wheel.RoutedEvent=[Windows.Input.Mouse]::PreviewMouseWheelEvent
        $DeviceGrid.RaiseEvent($wheel)
        if (-not $DeferLayout) { Flush-ScrollLayout }
        return $wheel.Handled
    }
    try {
        Flush-ScrollLayout
        $viewer=Find-DeviceScrollViewer $DeviceGrid
        $handled=Send-ScrollFixtureWheel
        Assert-True -Condition ($handled -and $viewer.VerticalOffset -eq 36) -Name 'Initial wheel input moves the actual list by three quarters of a row'
        for($cycle=1;$cycle -le 5;$cycle++) {
            $oldViewer=Find-DeviceScrollViewer $DeviceGrid
            $template=$DeviceGrid.Template
            $DeviceGrid.Template=$null
            Flush-ScrollLayout
            $withoutViewerHandled=Send-ScrollFixtureWheel
            $DeviceGrid.Template=$template
            Flush-ScrollLayout
            $viewer=Find-DeviceScrollViewer $DeviceGrid
            $before=$viewer.VerticalOffset
            $handled=Send-ScrollFixtureWheel
            Assert-True -Condition (-not $withoutViewerHandled -and -not [object]::ReferenceEquals($oldViewer,$viewer) -and $handled -and $viewer.VerticalOffset -gt $before) -Name "Wheel survives visual-template rebuild $cycle and does not swallow input while the viewer is absent"
        }
        $start=$viewer.VerticalOffset
        for($j=0;$j -lt 12;$j++){ $null=Send-ScrollFixtureWheel -Delta -10 -DeferLayout }
        Flush-ScrollLayout
        Assert-Equal -Actual ($viewer.VerticalOffset-$start) -Expected 36 -Name 'A burst of fractional wheel input moves as far as a single detent'
        $null=Send-ScrollFixtureWheel -DeferLayout
        $viewer.ScrollToVerticalOffset(396)
        $scrollWindow.Content.UpdateLayout()
        $null=Send-ScrollFixtureWheel
        Assert-Equal -Actual $viewer.VerticalOffset -Expected 432 -Name 'A completed scrollbar move supersedes the queued wheel destination even before dispatcher idle'
        $viewer.ScrollToVerticalOffset(144)
        Flush-ScrollLayout
        $null=Send-ScrollFixtureWheel -Delta 120
        Assert-Equal -Actual $viewer.VerticalOffset -Expected 108 -Name 'Wheel and scrollbar/direct scrolling continue to share the live viewer'
        $DeviceGrid.ItemsSource=@($items[0]);Flush-ScrollLayout
        Assert-True -Condition (-not (Send-ScrollFixtureWheel)) -Name 'A non-scrollable filtered list leaves wheel input unhandled'
        $DeviceGrid.ItemsSource=$items;Flush-ScrollLayout
        $null=Send-ScrollFixtureWheel
        Assert-True -Condition ((Find-DeviceScrollViewer $DeviceGrid).VerticalOffset -gt 0) -Name 'Wheel resumes after the filter restores overflowing rows'
        Assert-True -Condition (-not (Send-ScrollFixtureWheel -Delta 0)) -Name 'Zero-delta wheel input is not swallowed'
        $viewer=Find-DeviceScrollViewer $DeviceGrid
        $viewer.ScrollToEnd();Flush-ScrollLayout
        $null=Send-ScrollFixtureWheel -DeferLayout
        $null=Send-ScrollFixtureWheel -Delta 120
        Assert-Equal -Actual ($viewer.ScrollableHeight-$viewer.VerticalOffset) -Expected 36 -Name 'Reversing at the lower boundary immediately moves up a full detent'
    }
    finally {$scrollWindow.Close()}
}

# Exercise the production text scaling and actual WPF clipping geometry. Large
# content can extend beyond the viewport, but each action must scroll into it.
& {
    foreach ($name in @('New-WorkbenchWindow','Find-DeviceScrollViewer')) {
        . ([scriptblock]::Create($mainAst.Find({ param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true).Extent.Text))
    }
    function Update-CompactLayout {
        $root.Measure([Windows.Size]::new($width, $height))
        $root.Arrange([Windows.Rect]::new(0, 0, $width, $height))
        $root.UpdateLayout()
        $null = $root.Dispatcher.Invoke([Action]{}, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
    }
    function Get-ClippedContent($element) {
        if ($element -is [Windows.FrameworkElement]) {
            if ($element.Visibility -ne 'Visible') { return }
            $clip = [Windows.Controls.Primitives.LayoutInformation]::GetLayoutClip($element)
            if ($clip -and ($clip.Bounds.Width + 1 -lt $element.ActualWidth -or $clip.Bounds.Height + 1 -lt $element.ActualHeight)) {
                "$($element.GetType().Name) $($element.Name)"
            }
        }
        for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($element); $i++) {
            Get-ClippedContent ([Windows.Media.VisualTreeHelper]::GetChild($element, $i))
        }
    }
    function Test-ActionReachable($panel, $action) {
        $action.BringIntoView()
        Update-CompactLayout
        $top = $action.TranslatePoint([Windows.Point]::new(0,0), $panel).Y
        return $action.ActualHeight -gt 0 -and $top -ge -1 -and $top + $action.ActualHeight -le $panel.ViewportHeight + 1
    }
    foreach ($scale in @(100,125,150,175,200)) {
        $view = New-WorkbenchWindow -Markup $windowMarkup -TextScalePercent $scale
        try {
            $root = $view.Content
            $width = $view.MinWidth - 16
            $height = $view.MinHeight - 39
            $detail = $view.FindName('DetailPanel')
            $grid = $view.FindName('DeviceGrid')
            $date = 'Nov 30, 2026 12:59 PM'
            $grid.ItemsSource = @([pscustomobject]@{
                DeviceName = 'DEMO-DEVICE-ALPHA'; Model = 'Synthetic'; PrimaryUser = 'Unassigned'; UserPrincipalName = ''
                LapsAvailable = $false; LapsStatus = 'Not backed up'; BitLockerAvailable = $true; BitLockerStatus = '12 keys'
                LastBackupDisplay = $date; LastSyncDisplay = $date; IsStale = $true; IsEntraOnly = $false; IsIntuneManaged = $true
            })
            $view.FindName('EntraOnlyFilterContainer').Visibility = 'Visible'
            $view.FindName('EntraOnlyFilterCount').Text = '12345'
            $counts = $view.FindName('DeviceCountText')
            $counts.Text = '5,000 shown  •  500 Entra only  •  5,000 LAPS  •  5,000 BitLocker  •  5,000 total'
            $view.FindName('DetailDeviceName').Text = 'DEMO-DEVICE-ALPHA'
            $view.FindName('NoSelectionPanel').Visibility = 'Collapsed'
            $detail.Visibility = 'Visible'
            $view.FindName('LapsTabButton').Content = 'LAPS · No backup'
            $view.FindName('BitLockerTabButton').Content = 'BitLocker · 12 keys'
            $view.FindName('DetailLastSync').Text = $date
            $view.FindName('DetailBackupDate').Text = $date
            $view.FindName('DetailSource').Text = 'Intune managed'
            $selector = $view.FindName('BitLockerKeySelector')
            $selector.ItemsSource = @([pscustomobject]@{Id='DEMO-DEVICE-KEY'; VolumeDisplay='Operating system volume'; CreatedDisplay=$date})
            $selector.SelectedIndex = 0
            $view.FindName('BitLockerCreatedText').Text = $date
            $view.FindName('BitLockerVolumeText').Text = 'Operating system volume'
            $keyId = $view.FindName('BitLockerKeyIdText')
            $keyId.Text = 'ID 11111111-1111-4111-8111-111111111111'
            Update-CompactLayout
            Update-CompactLayout
            $right = $counts.TranslatePoint([Windows.Point]::new($counts.ActualWidth,0), $root).X
            Assert-True -Condition ($view.FindName('SearchBox').FontSize -eq 14 * $scale / 100 -and $view.FindName('SearchBox').ActualWidth -gt 50 -and
                $right -le $width + 1 -and $grid.ActualHeight -gt $grid.RowHeight) -Name "Search, inventory and counts fit the minimum window at $scale% text"
            $clips = @(Get-ClippedContent ($grid.ItemContainerGenerator.ContainerFromIndex(0)))
            Assert-True -Condition ($clips.Count -eq 0 -and (Find-DeviceScrollViewer $grid).ScrollableWidth -gt 0) -Name "Inventory scrolls horizontally without clipping status badges at $scale% text ($clips)"
            foreach ($tab in @('Laps','BitLocker')) {
                $view.FindName('LapsRecoveryPanel').Visibility = if ($tab -eq 'Laps') { 'Visible' } else { 'Collapsed' }
                $view.FindName('BitLockerRecoveryPanel').Visibility = if ($tab -eq 'BitLocker') { 'Visible' } else { 'Collapsed' }
                Update-CompactLayout
                $clips = @(Get-ClippedContent $detail.Content)
                $copy = $view.FindName($(if ($tab -eq 'Laps') { 'CopyPasswordButton' } else { 'CopyRecoveryKeyButton' }))
                Assert-True -Condition ($clips.Count -eq 0 -and (Test-ActionReachable $detail $copy)) -Name "$tab labels fit and Copy scrolls fully into view at $scale% text ($clips)"
            }
            Assert-True -Condition ($keyId.TextWrapping -eq 'Wrap' -and $keyId.ActualHeight -gt 2 * $keyId.FontSize -and
                (Test-ActionReachable $detail $keyId)) -Name "A full recovery record identifier wraps into view at $scale% text"
            $grid.ItemsSource = @()
            $detail.Visibility = 'Collapsed'
            $empty = $view.FindName('EmptyState')
            $noSelection = $view.FindName('NoSelectionPanel')
            $empty.Visibility = $noSelection.Visibility = 'Visible'
            Update-CompactLayout
            $clips = @(Get-ClippedContent $noSelection; Get-ClippedContent $empty.Content)
            Assert-True -Condition ($clips.Count -eq 0 -and $empty.ScrollableHeight -eq 0 -and $noSelection.ActualHeight -gt 0) -Name "An unmatched search shows both complete empty-state messages at $scale% text ($clips)"
            $view.FindName('AuthOverlay').Visibility = 'Visible'
            $view.FindName('AuthExpectedAccountText').Text = ('testuser' * 6) + '@contoso.com'
            $cancel = $view.FindName('CancelVerificationButton')
            $cancel.Visibility = 'Visible'
            Update-CompactLayout
            $dialog = $view.FindName('AuthScrollViewer')
            $clips = @(Get-ClippedContent $dialog.Content)
            Assert-True -Condition ($clips.Count -eq 0 -and (Test-ActionReachable $dialog $cancel)) -Name "Verification text fits and Cancel is reachable at $scale% text ($clips)"
        }
        finally { $view.Close() }
    }
}
