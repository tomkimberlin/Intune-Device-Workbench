# Runs inside Test-IntuneDeviceWorkbench.ps1. All Graph data and secrets below are synthetic.
foreach ($outcome in @('Canceled', 'TimedOut', 'Error', 'RetriesExhausted')) {
    $decision = Get-SecretVerificationDecision -Mode Preferred -VerifiedUntil $verificationNow.AddMinutes(1) -LocalResult $outcome -Now $verificationNow
    Assert-True -Condition ($decision -ne 'Grant') -Name "Explicit $outcome cannot be overridden by an existing verification grant"
}
Assert-True -Condition (-not (Test-BitLockerRecoveryKey ('١٢٣٤٥٦-' * 7 + '١٢٣٤٥٦'))) -Name 'Recovery-key validation rejects non-ASCII digits'
Assert-True -Condition (-not (Test-BitLockerRecoveryKey (('123456-' * 7 + '123456') + "`n"))) -Name 'Recovery-key validation rejects a trailing newline'

$lapsOperation = Join-Path $productionOperations 'Credential.ps1'
$keyOperation = Join-Path $productionOperations 'BitLockerKey.ps1'
$inventoryOperation = Join-Path $productionOperations 'Inventory.ps1'
$deviceIdFixture = '11111111-1111-4111-8111-111111111111'
$keyIdFixture = '22222222-2222-4222-8222-222222222222'
$differentIdFixture = '33333333-3333-4333-8333-333333333333'

function New-LapsResponseFixture {
    param([string]$Id = $deviceIdFixture, [string]$Payload = $encodedPassword)
    [pscustomobject]@{
        id = $Id; deviceName = 'DEMO-DEVICE-ALPHA'
        credentials = @(
            [pscustomobject]@{ accountName='DemoAdmin'; accountSid='S-1-5-21-111-222-333-500'; backupDateTime='2026-09-01T12:00:00Z'; passwordBase64=$Payload }
            [pscustomobject]@{ accountName='OlderDemoAdmin'; accountSid='S-1-5-21-111-222-333-501'; backupDateTime='2026-08-01T12:00:00Z'; passwordBase64=$encodedPassword }
        )
    }
}
function New-KeyResponseFixture {
    param([string]$Id = $keyIdFixture, [string]$DeviceId = $deviceIdFixture, [string]$Key = ('123456-' * 7 + '123456'))
    [pscustomobject]@{ id=$Id; deviceId=$DeviceId; key=$Key; createdDateTime='2026-09-01T12:00:00Z'; volumeType='operatingSystemVolume' }
}

$graphFixture = @{ RequestCount=0; Response=$null; Pagination=$null }

# Invoke the production operation bodies with a scoped Graph replacement, never a token.
& {
    function Invoke-MgGraphRequest {
        param($Method, $Uri, $OutputType, $ErrorAction)
        $graphFixture.RequestCount++
        return $graphFixture.Response
    }
    $graphFixture.RequestCount = 0
    $graphFixture.Response = New-LapsResponseFixture
    $result = @(& $lapsOperation $deviceIdFixture $modulePath)
    Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'CredentialResult' -and $result[0].Password -eq $plainPassword) -Name 'Actual LAPS operation decodes only the selected device response'
    Assert-True -Condition (@($graphFixture.Response.credentials | Where-Object passwordBase64).Count -eq 0) -Name 'LAPS success releases encoded values from every returned credential'
    $record = New-LapsResponseFixture
    $record.credentials = @($record.credentials[0])
    $record.credentials[0].PSObject.Properties.Remove('backupDateTime')
    $graphFixture.Response = [pscustomobject]@{value=@($record)}
    $result = @(& $lapsOperation $deviceIdFixture $modulePath)
    Assert-True -Condition ($result[0].Kind -eq 'CredentialResult' -and $result[0].Password -eq $plainPassword -and
        $null -eq $record.credentials[0].passwordBase64) -Name 'One wrapped response can omit an optional backup time and still releases encoded data'
    $records = @((New-LapsResponseFixture), (New-LapsResponseFixture -Id $differentIdFixture))
    $graphFixture.Response = [pscustomobject]@{value=$records}
    $result = @(& $lapsOperation $deviceIdFixture $modulePath)
    Assert-True -Condition ($result[0].ErrorCode -eq 'LapsDeviceMismatch' -and
        @($records.credentials | Where-Object passwordBase64).Count -eq 0) -Name 'Ambiguous LAPS responses are discarded and every returned record is scrubbed'
    foreach ($badId in @($differentIdFixture, '', 'not-a-guid')) {
        $graphFixture.Response = New-LapsResponseFixture -Id $badId
        $result = @(& $lapsOperation $deviceIdFixture $modulePath)
        Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'Error') -Name 'Actual LAPS operation rejects mismatched or invalid response identity'
        Assert-True -Condition (@($graphFixture.Response.credentials | Where-Object passwordBase64).Count -eq 0) -Name 'Rejected LAPS identity releases all encoded credential fields'
    }
    foreach ($field in @('id','passwordBase64','accountName','credentials')) {
        $record = New-LapsResponseFixture
        if ($field -eq 'id') { $record.id = @($record.id) }
        elseif ($field -eq 'credentials') { $record.credentials = $record.credentials[0] }
        else { $record.credentials[0].$field = @($record.credentials[0].$field) }
        $graphFixture.Response = $record
        $result = @(& $lapsOperation $deviceIdFixture $modulePath)
        Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'Error' -and
            @($record.credentials | Where-Object passwordBase64).Count -eq 0) -Name "Malformed LAPS $field shape is rejected and cleared without implicit string conversion"
    }
    $graphFixture.Response = New-LapsResponseFixture -Payload '!!!'
    $result = @(& $lapsOperation $deviceIdFixture $modulePath)
    Assert-True -Condition ($result[0].Kind -eq 'Error' -and @($graphFixture.Response.credentials | Where-Object passwordBase64).Count -eq 0) -Name 'Malformed LAPS payload fails closed and releases all encoded fields'
    $before = $graphFixture.RequestCount
    $result = @(& $lapsOperation 'not-a-guid' $modulePath)
    Assert-True -Condition ($result[0].Kind -eq 'Error' -and $graphFixture.RequestCount -eq $before) -Name 'Invalid LAPS request makes no Graph call'

    $graphFixture.Response = New-KeyResponseFixture -DeviceId ('{' + $deviceIdFixture + '}')
    $graphFixture.Response.PSObject.Properties.Remove('createdDateTime')
    $result = @(& $keyOperation $deviceIdFixture $keyIdFixture $modulePath)
    Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'BitLockerKeyResult') -Name 'Actual BitLocker operation accepts a matching device and key ID'
    Assert-True -Condition ($null -eq $graphFixture.Response.key) -Name 'BitLocker success releases the response secret field'
    foreach ($field in @('id','deviceId','key')) {
        $record = New-KeyResponseFixture
        $record.$field = @($record.$field)
        $graphFixture.Response = $record
        $result = @(& $keyOperation $deviceIdFixture $keyIdFixture $modulePath)
        Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'Error' -and $null -eq $record.key) -Name "Malformed BitLocker $field shape is rejected and cleared without implicit string conversion"
    }
    $records = @((New-KeyResponseFixture), (New-KeyResponseFixture -DeviceId $differentIdFixture))
    $graphFixture.Response = $records
    $result = @(& $keyOperation $deviceIdFixture $keyIdFixture $modulePath)
    Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'Error' -and
        @($records | Where-Object key).Count -eq 0) -Name 'Ambiguous BitLocker responses release every returned key'
    foreach ($badResponse in @(
        (New-KeyResponseFixture -Id $differentIdFixture)
        (New-KeyResponseFixture -DeviceId $differentIdFixture)
        (New-KeyResponseFixture -Id '')
        (New-KeyResponseFixture -Key 'malformed')
    )) {
        $graphFixture.Response = $badResponse
        $result = @(& $keyOperation $deviceIdFixture $keyIdFixture $modulePath)
        Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'Error' -and $null -eq $badResponse.key) -Name 'Actual BitLocker operation rejects bad identity/payload and releases the response secret'
    }
    $before = $graphFixture.RequestCount
    $result = @(& $keyOperation $deviceIdFixture 'not-a-guid' $modulePath)
    Assert-True -Condition ($result[0].Kind -eq 'Error' -and $graphFixture.RequestCount -eq $before) -Name 'Invalid recovery-key request makes no Graph call'
}

& {
    function Invoke-MgGraphRequest {
        param($Method, $Uri, $OutputType, $ErrorAction)
        $graphFixture.RequestCount++
        $next = if ($graphFixture.Pagination -eq 'Cycle') { $Uri } else { $graphFixture.Pagination }
        return [pscustomobject]@{ value=@(); '@odata.nextLink'=$next }
    }
    foreach ($nextLink in @('https://example.com/v1.0/devices', 'http://graph.microsoft.com/v1.0/devices', 'https://graph.microsoft.com:444/v1.0/devices', '/v1.0/devices', 'Cycle')) {
        $graphFixture.Pagination = $nextLink
        $graphFixture.RequestCount = 0
        $result = @(& $inventoryOperation $modulePath)
        Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'Error' -and $graphFixture.RequestCount -eq 1) -Name "Inventory rejects unsafe pagination before following it: $nextLink"
    }
    $graphFixture.Pagination = $null
    $graphFixture.RequestCount = 0
    $result = @(& $inventoryOperation $modulePath)
    Assert-True -Condition ($result.Count -eq 1 -and $result[0].Kind -eq 'InventoryResult' -and $graphFixture.RequestCount -eq 4) -Name 'Empty inventory terminates all four metadata collections normally'
}

$previewGuard = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Extent.Text.Contains("throw 'Preview rendering requires") }, $true)
& {
    $DemoMode = $false
    $RenderPreviewPath = 'unused.png'
    $blocked = $false
    try { & ([scriptblock]::Create($previewGuard.Extent.Text)) } catch { $blocked = $true }
    Assert-True -Condition ($blocked -and $previewGuard.Extent.StartLineNumber -lt 40) -Name 'Live preview is rejected before tenant configuration or authentication is loaded'
}
$ownerRejected = $false
try { [M365Workbench.Security.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]::Zero) } catch { $ownerRejected = $true }
Assert-True -Condition $ownerRejected -Name 'Clipboard rejects missing owner before touching Windows clipboard contents'

# Compile the real clipboard algorithm against deterministic native-call shims.
# This tests races/OS contention without reading or overwriting the user's clipboard.
$nativeShims = @{
    OpenClipboard = 'private static bool OpenClipboard(IntPtr hWndNewOwner) { OpenAttempts++; if (Busy) return false; OpenWindow = hWndNewOwner; if (ReplaceOnOpen) { ReplaceClipboard(); ReplaceOnOpen = false; } return true; }'
    CloseClipboard = 'private static bool CloseClipboard() { if (SynthesizeOnClose) Sequence += 3; if (ReplaceOnClose) { ReplaceClipboard(); ReplaceOnClose = false; } return true; }'
    EmptyClipboard = 'private static bool EmptyClipboard() { if (FailEmpty) return false; DropMarker(); Owner = OpenWindow; Sequence++; EmptyCount++; return true; }'
    SetClipboardData = @'
        private static IntPtr SetClipboardData(uint uFormat, IntPtr hMem) {
            Formats.Add(uFormat);
            if (uFormat == FailFormat) return IntPtr.Zero;
            if (uFormat == CfUnicodeText) LastText = Marshal.PtrToStringUni(hMem);
            Sequence++;
            if (uFormat == 100u) MarkerHandle = hMem;
            else { Allocations.Remove(hMem); Marshal.FreeHGlobal(hMem); }
            return new IntPtr(1);
        }
'@
    RegisterClipboardFormat = 'private static uint RegisterClipboardFormat(string lpszFormat) { return lpszFormat == ExcludeFormatName ? 100u : lpszFormat == HistoryFormatName ? 101u : 102u; }'
    GetClipboardSequenceNumber = 'private static uint GetClipboardSequenceNumber() { return Sequence; }'
    GetClipboardOwner = 'private static IntPtr GetClipboardOwner() { return Owner; }'
    GetClipboardData = 'private static IntPtr GetClipboardData(uint format) { return format == 100u && !FailRead ? MarkerHandle : IntPtr.Zero; }'
    IsClipboardFormatAvailable = 'private static bool IsClipboardFormatAvailable(uint format) { return format == 100u && MarkerHandle != IntPtr.Zero; }'
    IsWindow = 'private static bool IsWindow(IntPtr hWnd) { return hWnd != IntPtr.Zero; }'
    GlobalAlloc = 'private static IntPtr GlobalAlloc(uint uFlags, UIntPtr dwBytes) { IntPtr handle = Marshal.AllocHGlobal((int)dwBytes.ToUInt64()); Allocations[handle] = dwBytes.ToUInt64(); return handle; }'
    GlobalLock = 'private static IntPtr GlobalLock(IntPtr hMem) { return hMem; }'
    GlobalSize = 'private static UIntPtr GlobalSize(IntPtr hMem) { return new UIntPtr(Allocations[hMem]); }'
    GlobalUnlock = 'private static bool GlobalUnlock(IntPtr hMem) { return true; }'
    GlobalFree = @'
        private static IntPtr GlobalFree(IntPtr hMem) {
            LastReleaseCleared = true;
            for (int i = 0; i < (int)Allocations[hMem]; i++) {
                if (Marshal.ReadByte(hMem, i) != 0) LastReleaseCleared = false;
            }
            Allocations.Remove(hMem);
            Marshal.FreeHGlobal(hMem);
            return IntPtr.Zero;
        }
'@
}
$clipboardAlgorithm = [IO.File]::ReadAllText($clipboardPath).Replace('namespace M365Workbench.Security', 'namespace M365Workbench.TestDoubles')
$clipboardAlgorithm = [regex]::Replace($clipboardAlgorithm, '(?s)\[DllImport\([^\]]*\)\]\s*private static extern [^;]+;', {
    param($match)
    foreach ($method in $nativeShims.Keys) {
        if ($match.Value -match ('\b' + $method + '\(')) { return $nativeShims[$method] }
    }
    throw 'Unmapped native call in clipboard test adapter.'
})
$clipboardAlgorithm = $clipboardAlgorithm.Replace('private const uint CfUnicodeText', @'
public static string LastText;
        public static bool Busy;
        public static bool FailEmpty;
        public static bool FailRead;
        public static uint FailFormat;
        public static bool LastReleaseCleared;
        public static int OutstandingAllocations { get { return Allocations.Count; } }
        public static int OpenAttempts;
        public static bool ReplaceOnClose;
        public static bool ReplaceOnOpen;
        public static bool SynthesizeOnClose;
        public static uint Sequence = 1;
        public static int EmptyCount;
        public static IntPtr Owner;
        private static IntPtr OpenWindow;
        private static IntPtr MarkerHandle;
        private static System.Collections.Generic.Dictionary<IntPtr, ulong> Allocations = new System.Collections.Generic.Dictionary<IntPtr, ulong>();
        public static System.Collections.Generic.List<uint> Formats = new System.Collections.Generic.List<uint>();
        private static void DropMarker() {
            if (MarkerHandle != IntPtr.Zero) { Allocations.Remove(MarkerHandle); Marshal.FreeHGlobal(MarkerHandle); MarkerHandle = IntPtr.Zero; }
        }
        public static void ReplaceClipboard(bool sameOwner = false, bool preserveMarker = false) {
            if (!preserveMarker) DropMarker();
            if (!sameOwner) Owner = new IntPtr(2);
            Sequence++;
        }
        public static void CorruptMarker() { Marshal.WriteByte(MarkerHandle, (byte)(Marshal.ReadByte(MarkerHandle) ^ 1)); Sequence++; }
        private const uint CfUnicodeText
'@).Replace('Thread.Sleep(20 + (attempt * 15));', '{}')
Add-Type -TypeDefinition $clipboardAlgorithm
[M365Workbench.TestDoubles.SecureClipboard]::ReplaceOnClose = $true
[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
$emptyCount = [M365Workbench.TestDoubles.SecureClipboard]::EmptyCount
Assert-True -Condition (-not [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged() -and [M365Workbench.TestDoubles.SecureClipboard]::EmptyCount -eq $emptyCount) -Name 'Clipboard algorithm never claims/deletes a replacement arriving immediately after CloseClipboard'
Assert-Equal -Actual ([M365Workbench.TestDoubles.SecureClipboard]::Formats -join ',') -Expected '100,101,102,13' -Name 'History/cloud exclusions are attached before plaintext clipboard data'
[M365Workbench.TestDoubles.SecureClipboard]::SynthesizeOnClose = $true
[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
Assert-True -Condition ([M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged()) -Name 'Windows synthesizing formats at CloseClipboard does not prevent owned-item cleanup'
[M365Workbench.TestDoubles.SecureClipboard]::SynthesizeOnClose = $false
[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::ReplaceOnOpen = $true
$emptyCount = [M365Workbench.TestDoubles.SecureClipboard]::EmptyCount
Assert-True -Condition (-not [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged() -and [M365Workbench.TestDoubles.SecureClipboard]::EmptyCount -eq $emptyCount) -Name 'Ownership is checked again under the native clipboard lock after an intervening replacement'
[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::ReplaceClipboard($true)
Assert-True -Condition (-not [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged()) -Name 'A replacement using the same owner window without the per-copy marker is preserved'
[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::CorruptMarker()
Assert-True -Condition (-not [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged()) -Name 'A mismatching per-copy marker cannot authorize clipboard deletion'
[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::ReplaceClipboard($false, $true)
Assert-True -Condition (-not [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged()) -Name 'Another owner restoring the same marker cannot be mistaken for the original clipboard write'
[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::Busy = $true
$busyRejected = $false
try { $null = [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged() } catch { $busyRejected = $true }
[M365Workbench.TestDoubles.SecureClipboard]::Busy = $false
Assert-True -Condition ($busyRejected -and [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged()) -Name 'Clipboard contention preserves ownership so a later retry can clear the secret'

[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::Busy = $true
$attemptsBefore=[M365Workbench.TestDoubles.SecureClipboard]::OpenAttempts
$busyRejected=$false
try { $null=[M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged($false) } catch { $busyRejected=$true }
Assert-True -Condition ($busyRejected -and [M365Workbench.TestDoubles.SecureClipboard]::OpenAttempts -eq $attemptsBefore + 1) -Name 'Timer-driven clipboard cleanup makes one attempt without a blocking retry loop'
[M365Workbench.TestDoubles.SecureClipboard]::Busy = $false
Assert-True -Condition ([M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged($false)) -Name 'Nonblocking clipboard cleanup retains ownership until its successful retry'

[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('previous synthetic item',[IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::FailEmpty = $true
$writeFailed = $false
try { [M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('new synthetic item',[IntPtr]1) } catch { $writeFailed = $true }
finally { [M365Workbench.TestDoubles.SecureClipboard]::FailEmpty = $false }
Assert-True -Condition ($writeFailed -and [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged($false)) -Name 'A failed initial empty keeps ownership of the previous protected item'

[M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic item',[IntPtr]1)
[M365Workbench.TestDoubles.SecureClipboard]::FailRead = $true
$readFailed = $false
try { $null = [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged($false) } catch { $readFailed = $true }
finally { [M365Workbench.TestDoubles.SecureClipboard]::FailRead = $false }
Assert-True -Condition ($readFailed -and [M365Workbench.TestDoubles.SecureClipboard]::ClearIfUnchanged($false)) -Name 'A temporary marker read failure leaves the item eligible for cleanup'

& {
    $clipboard = [M365Workbench.TestDoubles.SecureClipboard]
    $expectedFormats = @()
    foreach ($format in @(100, 101, 102, 13)) {
        $expectedFormats += $format
        $clipboard::Formats.Clear()
        $clipboard::FailFormat = $format
        $clipboard::LastReleaseCleared = $false
        $writeFailed = $false
        try { $clipboard::SetSensitiveText('Synthetic clipboard item', [IntPtr]1) }
        catch [ComponentModel.Win32Exception] { $writeFailed = $true }
        finally { $clipboard::FailFormat = 0 }
        Assert-True -Condition ($writeFailed -and ($clipboard::Formats -join ',') -eq ($expectedFormats -join ',') -and
            $clipboard::LastReleaseCleared -and $clipboard::OutstandingAllocations -eq 0 -and
            -not $clipboard::ClearIfUnchanged($false)) -Name "Rejected clipboard format $format stops the write, scrubs the untransferred buffer and removes the partial item"
    }
}

# Drive the session hook and queued verification prompts without a real session
# transition, browser launch, or clipboard. All controls remain unattached.
& {
    foreach ($name in @('Clear-SecretVerificationState','Clear-AuthenticationClipboard','Stop-SecretVerification',
                        'Process-OperationOutput','Set-DeviceCode','Set-ProtectedClipboardText')) {
        $fn = $mainAst.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
        . ([scriptblock]::Create($fn.Extent.Text.Replace('[M365Workbench.Security.SecureClipboard]', '[M365Workbench.TestDoubles.SecureClipboard]')))
    }
    $hookAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$sessionMessageHook' }, $true)
    $hookBody = $hookAst.Right.Expression.Child.ScriptBlock.Extent.Text
    $hook = [scriptblock]::Create($hookBody.Substring(1, $hookBody.Length - 2).Replace('[M365Workbench.Security.SecureClipboard]', '[M365Workbench.TestDoubles.SecureClipboard]'))
    $closeNode = $mainAst.Find({ param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -eq '$window' -and $n.Member.Value -eq 'Add_Closing' }, $true)
    $closeBody = $closeNode.Arguments[0].ScriptBlock.Extent.Text
    $closing = [scriptblock]::Create($closeBody.Substring(1, $closeBody.Length - 2).Replace('[M365Workbench.Security.SecureClipboard]', '[M365Workbench.TestDoubles.SecureClipboard]'))
    function Clear-SecretDisplay { $script:DisplayHidden = $true }
    function Show-Toast { param($Message, $Kind) }
    function Get-SensitiveClockNow { $verificationNow }
    function Set-LiveStatusText { param($Control, $Message) $Control.Text = $Message }
    function Open-DeviceSignInPage { $script:PageRequests++ }
    function Complete-GraphOperation { param($Operation) $script:CompletedFixture = $Operation }
    $windowHandle = [IntPtr]1
    $settings = @{ ExpectedAccount='admin@contoso.com'; ClipboardClearSeconds=45 }
    $DeviceCodeText = [Windows.Controls.TextBlock]::new()
    $AuthOverlayStatus = [Windows.Controls.TextBlock]::new()
    $CopyCodeButton = [Windows.Controls.Button]::new()
    $OpenSignInButton = [Windows.Controls.Button]::new()
    $CancelVerificationButton = [Windows.Controls.Button]::new()
    $script:CurrentOperation = $script:PendingSecretRequest = $script:LocalVerificationCancellation = $null
    $script:MicrosoftVerificationCancelEvent = $script:AuthenticationVerificationGeneration = $null
    $script:SecretVerificationGeneration = 0
    $handled = $false
    foreach ($eventCode in @(2, 4, 6, 7, 8, 1)) { $null = & $hook ([IntPtr]::Zero) 0x02B1 ([IntPtr]$eventCode) ([IntPtr]::Zero) ([ref]$handled) }
    Assert-Equal -Actual $script:SecretVerificationGeneration -Expected 4 -Name 'Lock, logoff, and both disconnects revoke; connect/unlock never grant access'

    $clipboard = [M365Workbench.TestDoubles.SecureClipboard]
    foreach ($scenario in @('Cancel','SessionLock','BusyClose','AlreadyComplete')) {
        $script:DisplayHidden = $false
        $script:PageRequests = 0
        $script:CompletedFixture = $null
        $script:RecoveryRequestCanceled = $false
        $CancelVerificationButton.IsEnabled = $true
        $script:PendingSecretRequest = [pscustomobject]@{ Kind='LAPS'; VerificationGeneration=$script:SecretVerificationGeneration }
        $script:CurrentOperation = [pscustomobject]@{
            Name='MicrosoftVerification'; Output=@('Demo enter the code A1B2C3D4E to authenticate'); OutputIndex=0
            AsyncResult=[pscustomobject]@{ IsCompleted=($scenario -eq 'AlreadyComplete') }; StopAsyncResult=$null; CancellationRequested=$false
        }
        $attempts = $clipboard::OpenAttempts
        Process-OperationOutput
        if ($scenario -eq 'AlreadyComplete') {
            Assert-True -Condition ($script:CompletedFixture -eq $script:CurrentOperation -and $script:PageRequests -eq 0 -and
                $DeviceCodeText.Text -eq '' -and $clipboard::OpenAttempts -eq $attempts) -Name 'An already completed verification consumes the result without showing, copying or opening its late prompt'
            continue
        }
        Assert-True -Condition ($script:PageRequests -eq 1 -and $CopyCodeButton.IsEnabled -and
            $DeviceCodeText.Text -eq 'A1B2C3D4E' -and $clipboard::LastText -eq $DeviceCodeText.Text) -Name "A current verification prompt displays and copies its code before $scenario"
        $script:CurrentOperation.Output += 'Demo enter the code Z9Y8X7W6V to authenticate'
        $attempts = $clipboard::OpenAttempts
        if ($scenario -eq 'Cancel') { Stop-SecretVerification }
        else {
            $clipboard::Busy = $true
            try {
                if ($scenario -eq 'BusyClose') {
                    $closingArgs = [ComponentModel.CancelEventArgs]::new()
                    & $closing $null $closingArgs
                    Assert-True -Condition ($closingArgs.Cancel -and $script:DisplayHidden -and
                        $script:PendingSecretRequest.VerificationGeneration -ne $script:SecretVerificationGeneration) -Name 'A deferred close still hides displayed recovery data and invalidates pending work'
                }
                else { $null = & $hook ([IntPtr]::Zero) 0x02B1 ([IntPtr]7) ([IntPtr]::Zero) ([ref]$handled) }
            }
            finally { $clipboard::Busy = $false }
        }
        Process-OperationOutput
        Assert-True -Condition ($script:CurrentOperation.OutputIndex -eq 2 -and $script:PageRequests -eq 1 -and
            $null -eq $script:LastDeviceCode -and $DeviceCodeText.Text -eq '' -and -not $CopyCodeButton.IsEnabled -and
            -not $OpenSignInButton.IsEnabled -and $clipboard::OpenAttempts -eq $attempts + 1) -Name "$scenario hides the current code and discards a queued prompt without reopening sign-in or copying again"
        if ($scenario -in @('SessionLock','BusyClose')) {
            Assert-True -Condition ($script:ClipboardClearAt -eq $verificationNow -and $clipboard::ClearIfUnchanged($false)) -Name "$scenario defers busy code cleanup for an immediate nonblocking retry"
        }
        else {
            Assert-True -Condition ($null -eq $script:ClipboardKind -and -not $clipboard::ClearIfUnchanged($false)) -Name 'Cancel clears the owned verification code before worker completion'
        }
    }
    $script:CurrentOperation = $script:PendingSecretRequest = $script:CompletedFixture = $null
}

& {
    function Process-OperationOutput { }
    function Get-SelectedDevice { return $null }
    $script:TickStatus = 'Loading inventory'
    $script:TickToast = ''
    function Set-AppStatus { param($Message) $script:TickStatus = $Message }
    function Show-Toast { param($Message,$Kind) $script:TickToast = $Message }
    function Get-SensitiveClockNow { return $script:TickTimeFixture }
    function Clear-SecretDisplay {
        param([switch]$PreservePasswordStatus, [switch]$PreserveBitLockerStatus)
        $script:DisplayClearedFixture++
        $script:CredentialExpiresAt = [DateTimeOffset]::MinValue
        $script:BitLockerExpiresAt = [DateTimeOffset]::MinValue
    }
    $tickAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $node.Expression.Extent.Text -eq '$pollTimer' -and $node.Member.Extent.Text -eq 'Add_Tick' }, $true)
    $tickBody = $tickAst.Arguments[0].ScriptBlock.Extent.Text
    $tick = [scriptblock]::Create($tickBody.Substring(1, $tickBody.Length - 2).Replace('[M365Workbench.Security.SecureClipboard]', '[M365Workbench.TestDoubles.SecureClipboard]'))
    $script:RevealedSecretKind = $null
    $script:TickTimeFixture = $verificationNow
    $script:LocalVerificationTask = $null
    $script:ToastExpiresAt = [DateTimeOffset]::MinValue
    $script:ClipboardClearAt = $verificationNow.AddSeconds(-1)
    $script:ClipboardDeviceId = $deviceIdFixture
    $script:ClipboardKind = 'LAPS'
    $script:ClipboardRecoveryKeyId = $null
    $script:CredentialExpiresAt = $verificationNow.AddSeconds(-1)
    $script:BitLockerExpiresAt = [DateTimeOffset]::MinValue
    $script:DisplayClearedFixture = 0
    $PasswordText = [pscustomobject]@{ Text='••••••••••••••••' }
    $BitLockerKeyText = [pscustomobject]@{ Text='••••••-••••••' }
    [M365Workbench.TestDoubles.SecureClipboard]::SetSensitiveText('synthetic', [IntPtr]1)
    [M365Workbench.TestDoubles.SecureClipboard]::Busy = $true
    & $tick
    Assert-True -Condition ($script:ClipboardDeviceId -eq $deviceIdFixture -and $script:ClipboardClearAt -gt $script:TickTimeFixture) -Name 'Actual UI timer retains clipboard metadata and schedules retry when cleanup is busy'
    Assert-True -Condition ($script:TickStatus -eq 'Loading inventory' -and $script:TickToast -like '*cleanup was delayed*') -Name 'Cleanup contention reports a transient warning without replacing the active operation status'
    Assert-Equal -Actual $script:DisplayClearedFixture -Expected 1 -Name 'Busy clipboard cleanup does not prevent expired secrets from being hidden'
    [M365Workbench.TestDoubles.SecureClipboard]::Busy = $false
    $script:TickTimeFixture = $verificationNow.AddSeconds(2)
    & $tick
    Assert-True -Condition ($script:ClipboardClearAt -eq [DateTimeOffset]::MinValue -and $null -eq $script:ClipboardDeviceId) -Name 'Actual UI timer completes pending cleanup on its next successful attempt'
}
