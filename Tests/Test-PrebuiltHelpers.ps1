# Check the actual entry point in fresh hosts. Never copy local configuration.
& {
    $package = Join-Path $testRoot 'Helper package'
    $files = @('IntuneDeviceWorkbench.ps1','M365Workbench.Core.psm1','Inventory.cs',
        'SecureClipboard.cs','WindowsHelloVerifier.cs','WindowsSessionNotifications.cs',
        'assets/WindowsShellIdentity.cs','assets/Build-Helpers.ps1','assets/M365Workbench.ico','assets/WorkbenchWindow.xaml')
    $builder = Join-Path $package 'assets/Build-Helpers.ps1'
    $dll = Join-Path $package 'artifacts/Workbench.Helpers.dll'
    $probe = Join-Path $package 'Check.ps1'
    $preview = Join-Path $package 'demo.png'
    $hostPath = Join-Path $PSHOME 'pwsh.exe'
    function Test-Startup([string]$Case, [bool]$Expected) {
        & $hostPath -NoLogo -NoProfile -NonInteractive -STA -File $probe $Case ([int]$Expected)
        Assert-True -Condition ($LASTEXITCODE -eq 0) -Name "Off-screen helper startup with $Case"
    }
    try {
        $null = [IO.Directory]::CreateDirectory((Join-Path $package 'assets'))
        $null = [IO.Directory]::CreateDirectory((Join-Path $package 'artifacts'))
        foreach ($file in $files) { [IO.File]::Copy((Join-Path $appRoot $file), (Join-Path $package $file)) }
        [IO.File]::WriteAllText($probe, @'
param([string]$Case, [int]$Expected)
$ErrorActionPreference = 'Stop'
if ($Case -eq 'partial') { Add-Type -Path (Join-Path $PSScriptRoot 'Inventory.cs') }
. (Join-Path $PSScriptRoot 'IntuneDeviceWorkbench.ps1') -DemoMode -NoAutoConnect -RenderPreviewPath (Join-Path $PSScriptRoot 'demo.png')
foreach ($type in @([M365Workbench.InventoryValue], [M365Workbench.WindowsShellIdentity],
    [M365Workbench.Security.SecureClipboard], [M365Workbench.Security.WindowsHelloVerifier],
    [M365Workbench.Security.WindowsSessionNotifications])) {
    if (($type.Assembly.GetName().Name -eq 'M365Workbench.Helpers') -ne [bool]$Expected) { throw "Unexpected helper in $Case" }
}
if ($window.IsVisible -or $pollTimer.IsEnabled -or $null -ne $script:GraphRunspace -or
    $DeviceGrid.Items.Count -ne 5 -or $DeviceGrid.SelectedItem.DeviceName -ne 'DEMO-DEVICE-ALPHA') { throw 'Unexpected demo state' }
'@)
        Test-Startup missing $false
        if ($PSVersionTable.PSVersion.Major -ne 7 -or $PSVersionTable.PSVersion.Minor -ne 6 -or [Environment]::Version.Major -ne 10) {
            [IO.File]::WriteAllText($dll,'unsupported')
            Test-Startup unsupported $false
            return
        }
        $null = & $builder
        $original = [IO.File]::ReadAllBytes($dll)
        $source = Join-Path $package 'Inventory.cs'
        $lf = [IO.File]::ReadAllText($source).Replace("`r`n", "`n")
        [IO.File]::WriteAllText($source, $lf)
        $null = & $builder
        Assert-True -Condition ([Linq.Enumerable]::SequenceEqual[byte]($original, [IO.File]::ReadAllBytes($dll))) -Name 'Two builds with normalized line endings produce identical helper bytes'
        Test-Startup verified $true
        Test-Startup partial $false
        $lock = [IO.File]::Open($dll, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try { Test-Startup busy $false }
        finally { $lock.Dispose() }
        [IO.File]::AppendAllText($source, "// local source edit`n")
        Test-Startup changed-source $false
        [IO.File]::WriteAllText($source, $lf)
        $original[-1] = $original[-1] -bxor 1
        [IO.File]::WriteAllBytes($dll, $original)
        Test-Startup changed-binary $false
        [IO.File]::WriteAllText($dll,'incomplete')
        Test-Startup truncated $false
    }
    finally {
        foreach ($file in $files) { [IO.File]::Delete((Join-Path $package $file)) }
        foreach ($path in $dll,$probe,$preview) { [IO.File]::Delete($path) }
        foreach ($dir in 'artifacts','assets') { [IO.Directory]::Delete((Join-Path $package $dir)) }
        [IO.Directory]::Delete($package)
    }
}
