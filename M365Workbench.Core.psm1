Set-StrictMode -Version Latest

function Get-PropertyValue {
    param(
        [AllowNull()]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if ($null -eq $InputObject) {
        return $null
    }

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}

function ConvertTo-LapsDateTimeOffset {
    param(
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value -or ($Value -is [string] -and [string]::IsNullOrWhiteSpace($Value))) {
        return $null
    }

    try {
        return [DateTimeOffset]$Value
    }
    catch {
        return $null
    }
}

function Get-WorkbenchTimeoutSeconds {
    param(
        [Parameter(Mandatory)][hashtable]$Settings,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][int]$Default
    )
    if (-not $Settings.ContainsKey($Name)) { return $Default }
    $seconds = 0
    if (-not [int]::TryParse([string]$Settings[$Name], [ref]$seconds) -or $seconds -lt 0) {
        throw "$Name must be a nonnegative whole number of seconds."
    }
    return $seconds
}

# The isolated Microsoft verifier imports the shared module for identity
# checks only. Load the metadata helpers on demand outside the main window.
function Initialize-InventoryTypes {
    if (-not ('M365Workbench.InventoryValue' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'Inventory.cs')
    }
}

function Read-GraphCollectionPage {
    param([AllowNull()][object]$Response, [Parameter(Mandatory)][string]$CollectionPath)
    Initialize-InventoryTypes
    return [M365Workbench.InventoryPage]::new($Response, $CollectionPath)
}

function Get-DeviceAdminPortalUri {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Intune', 'Entra')]
        [string]$Portal,

        [AllowNull()]
        [object]$Device
    )

    if ($null -eq $Device) {
        return $null
    }

    $propertyName = if ($Portal -eq 'Intune') { 'IntuneDeviceId' } else { 'EntraObjectId' }
    $rawId = [string](Get-PropertyValue -InputObject $Device -Name $propertyName)
    $parsedId = [Guid]::Empty
    if (-not [Guid]::TryParse($rawId, [ref]$parsedId) -or $parsedId -eq [Guid]::Empty) {
        return $null
    }

    $canonicalId = $parsedId.ToString('D')
    $url = if ($Portal -eq 'Intune') {
        "https://intune.microsoft.com/#view/Microsoft_Intune_Devices/DeviceSettingsMenuBlade/~/overview/mdmDeviceId/$canonicalId"
    }
    else {
        "https://entra.microsoft.com/#view/Microsoft_AAD_Devices/DeviceDetailsMenuBlade/~/Properties/objectId/$canonicalId"
    }

    return [Uri]::new($url, [UriKind]::Absolute)
}

function Get-DeviceCompliancePresentation {
    param([AllowNull()][object]$Value)

    Initialize-InventoryTypes
    $text = [M365Workbench.InventoryValue]::ComplianceLabel([string]$Value)
    switch ($text) {
        'Compliant' { $foreground = '#15803D'; $background = '#ECFDF3' }
        { $_ -in @('Not compliant','Error') } { $foreground = '#B42318'; $background = '#FEF3F2' }
        { $_ -in @('Conflict','Grace period') } { $foreground = '#B45309'; $background = '#FFFBEB' }
        default { $foreground = '#475569'; $background = '#F1F5F9' }
    }
    [pscustomobject]@{ Text = $text; Foreground = $foreground; Background = $background }
}

function Format-DeviceDetails {
    param([AllowNull()][object]$Device)

    if ($null -eq $Device) { return $null }
    # An explicit allowlist keeps recovery material out even if the row grows.
    $fields = [ordered]@{
        'Device' = [string](Get-PropertyValue $Device 'DeviceName')
        'Primary user' = [string](Get-PropertyValue $Device 'PrimaryUser')
        'UPN' = [string](Get-PropertyValue $Device 'UserPrincipalName')
        'Serial' = [string](Get-PropertyValue $Device 'SerialNumber')
        'OS' = (([string](Get-PropertyValue $Device 'OperatingSystem') + ' ' + [string](Get-PropertyValue $Device 'OSVersion')).Trim())
    }
    $lines = foreach ($field in $fields.GetEnumerator()) {
        # Keep untrusted metadata on one line; remove invisible formatting controls.
        $value = [regex]::Replace([string]$field.Value, '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', ' ').Trim()
        if ([string]::IsNullOrWhiteSpace($value) -or $value -eq [string][char]0x2014) { $value = 'Unavailable' }
        '{0}: {1}' -f $field.Key, $value
    }
    return $lines -join [Environment]::NewLine
}

function Test-BitLockerRecoveryKey {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) {
        return $false
    }

    return [regex]::IsMatch([string]$Value, '\A[0-9]{6}(?:-[0-9]{6}){7}\z', [Text.RegularExpressions.RegexOptions]::CultureInvariant)
}

function Merge-IntuneLapsDeviceData {
    [CmdletBinding(DefaultParameterSetName='Records')]
    param(
        [Parameter(ParameterSetName='Records')]
        [AllowNull()]
        [object[]]$ManagedDevices,

        [AllowNull()]
        [object[]]$LapsMetadata,

        [AllowNull()]
        [object[]]$BitLockerMetadata,

        [AllowNull()]
        [object[]]$EntraDevices,

        [AllowNull()]
        [System.Collections.IDictionary]$PrimaryUsersByManagedDeviceId,

        [Parameter(Mandatory, ParameterSetName='Indexed')]
        [System.Collections.IDictionary]$CurrentManagedDevices
    )

    Initialize-InventoryTypes
    if ($PSCmdlet.ParameterSetName -eq 'Records') {
        $CurrentManagedDevices = Get-CurrentManagedDeviceMap -ManagedDevices $ManagedDevices
    }
    [M365Workbench.InventoryIndex]::Join(
        $CurrentManagedDevices, $LapsMetadata, $EntraDevices, $BitLockerMetadata, $PrimaryUsersByManagedDeviceId
    )
}

function Get-CurrentManagedDeviceMap {
    param([AllowNull()][object[]]$ManagedDevices)
    Initialize-InventoryTypes
    return [M365Workbench.InventoryIndex]::CurrentManaged($ManagedDevices)
}

function Get-IntunePrimaryUserMap {
    [CmdletBinding()]
    param([AllowNull()][object[]]$ManagedDevices)

    Initialize-InventoryTypes
    $lookup = [M365Workbench.PrimaryUserLookup]::new($ManagedDevices)
    while ($lookup.HasNext) {
        # POST is only the Graph batch envelope. Every enclosed request is a read.
        $body = $lookup.NextBody()
        $batch = Invoke-MgGraphRequest -Method POST -Uri 'https://graph.microsoft.com/v1.0/$batch' -Body $body -ContentType 'application/json' -OutputType PSObject -ErrorAction Stop
        $failurePriority = -1
        $failureStatus = $null
        foreach ($status in $lookup.Accept($batch)) {
            # Results may be out of order. Do not let an earlier missing user,
            # throttle or malformed body hide loss of sign-in or connectivity.
            $priority = switch (Get-GraphFailureCategory -StatusCode $status) {
                'Authentication' { 4 }
                'Connectivity' { 3 }
                'Timeout' { 2 }
                'Service' { 1 }
                default { 0 }
            }
            if ($priority -gt $failurePriority) {
                $failurePriority = $priority
                $failureStatus = $status
            }
        }
        if ($null -ne $failureStatus) {
            $failure = [InvalidOperationException]::new('Intune primary-user lookup failed. Retry the inventory refresh.')
            $failure | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue $failureStatus
            $failure | Add-Member -NotePropertyName ErrorCode -NotePropertyValue 'PrimaryUserLookupFailed'
            throw $failure
        }
        if ($lookup.RetryAfterSeconds -gt 0) {
            # The worker's BeginStop interrupts Start-Sleep on cancellation.
            Start-Sleep -Seconds $lookup.RetryAfterSeconds
        }
    }
    return $lookup.Results()
}

function Select-CurrentLapsCredential {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object[]]$Credentials
    )

    $selected = $null
    $newestDate = [DateTimeOffset]::MinValue
    foreach ($credential in $Credentials) {
        if ([string]::IsNullOrWhiteSpace([string](Get-PropertyValue $credential 'passwordBase64'))) { continue }

        $date = ConvertTo-LapsDateTimeOffset -Value (Get-PropertyValue $credential 'backupDateTime')
        if ($null -eq $selected -or $date -gt $newestDate) {
            $selected = $credential
            $newestDate = $date ?? [DateTimeOffset]::MinValue
        }
    }
    return $selected
}

function ConvertFrom-LapsPasswordBase64 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$PasswordBase64
    )

    $bytes = $null
    $decoded = $null
    try {
        try { $bytes = [Convert]::FromBase64String($PasswordBase64) }
        catch [FormatException] { throw 'The LAPS password payload could not be decoded safely.' }

        if ($bytes.Length -eq 0) {
            throw 'The LAPS password payload is empty.'
        }

        $utf8 = [Text.UTF8Encoding]::new($false, $true)
        $utf16Le = [Text.UnicodeEncoding]::new($false, $false, $true)
        $utf16Be = [Text.UnicodeEncoding]::new($true, $false, $true)

        $isSafePasswordText = {
            param([AllowNull()][string]$Value)

            return -not [string]::IsNullOrEmpty($Value) -and -not [regex]::IsMatch($Value, '\p{Cc}')
        }

        try {
            if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
                $decoded = $utf8.GetString($bytes, 3, $bytes.Length - 3).TrimEnd([char]0)
            }
            elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
                $decoded = $utf16Le.GetString($bytes, 2, $bytes.Length - 2).TrimEnd([char]0)
            }
            elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
                $decoded = $utf16Be.GetString($bytes, 2, $bytes.Length - 2).TrimEnd([char]0)
            }
            else {
                # Current Graph responses can contain UTF-8, while older examples and
                # tenants use UTF-16LE. Prefer valid, control-free UTF-8; UTF-16LE
                # ASCII data naturally contains NUL controls and therefore falls
                # through to the legacy decoder without guessing from byte length.
                try {
                    $decoded = $utf8.GetString($bytes).TrimEnd([char]0)
                }
                catch {
                    $decoded = $null
                }

                if (-not (& $isSafePasswordText $decoded) -and ($bytes.Length % 2) -eq 0) {
                    try {
                        $decoded = $utf16Le.GetString($bytes).TrimEnd([char]0)
                    }
                    catch {
                        $decoded = $null
                    }
                }
            }
        }
        catch {
            $decoded = $null
        }

        if (-not (& $isSafePasswordText $decoded)) {
            throw 'The LAPS password payload could not be decoded safely.'
        }

        return $decoded
    }
    finally {
        $decoded = $null
        if ($null -ne $bytes) {
            [Array]::Clear($bytes, 0, $bytes.Length)
        }
    }
}

function Test-LapsGraphContext {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object]$Context,

        [Parameter(Mandatory)]
        [string]$ExpectedAccount,

        [Parameter(Mandatory)]
        [Guid]$ExpectedTenantId,

        [Parameter(Mandatory)]
        [string[]]$RequiredScopes
    )

    if ($null -eq $Context) {
        return [pscustomobject]@{ IsValid = $false; Reason = 'NoContext'; MissingScopes = @($RequiredScopes) }
    }

    if (-not [string]::Equals([string](Get-PropertyValue -InputObject $Context -Name 'AuthType'), 'Delegated', [StringComparison]::OrdinalIgnoreCase)) {
        return [pscustomobject]@{ IsValid = $false; Reason = 'NotDelegated'; MissingScopes = @($RequiredScopes) }
    }

    $account = [string](Get-PropertyValue -InputObject $Context -Name 'Account')
    if (-not [string]::Equals($account, $ExpectedAccount, [StringComparison]::OrdinalIgnoreCase)) {
        return [pscustomobject]@{ IsValid = $false; Reason = 'WrongAccount'; MissingScopes = @() }
    }

    $contextTenantId = [Guid]::Empty
    if (-not [Guid]::TryParse([string](Get-PropertyValue -InputObject $Context -Name 'TenantId'), [ref]$contextTenantId) -or $contextTenantId -ne $ExpectedTenantId) {
        return [pscustomobject]@{ IsValid = $false; Reason = 'WrongTenant'; MissingScopes = @() }
    }

    $granted = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($scope in @((Get-PropertyValue -InputObject $Context -Name 'Scopes'))) {
        if (-not [string]::IsNullOrWhiteSpace([string]$scope)) {
            $null = $granted.Add([string]$scope)
        }
    }

    $missing = @($RequiredScopes | Where-Object { -not $granted.Contains($_) })
    return [pscustomobject]@{
        IsValid      = $missing.Count -eq 0
        Reason       = if ($missing.Count -eq 0) { 'Valid' } else { 'MissingScopes' }
        MissingScopes = $missing
    }
}

function Get-DeviceCodeFromMessage {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object]$Message
    )

    if ($Message -is [Management.Automation.InformationRecord]) {
        $Message = $Message.MessageData
        if ($Message -is [Management.Automation.HostInformationMessage]) { $Message = $Message.Message }
    }
    if ($Message -isnot [string]) {
        return $null
    }

    $match = [regex]::Match($Message, '(?i)enter\s+the\s+code\s+([A-Z0-9]{8,12})\s+to\s+authenticate')
    if (-not $match.Success) {
        return $null
    }

    return [pscustomobject]@{
        UserCode        = $match.Groups[1].Value.ToUpperInvariant()
        VerificationUrl = 'https://login.microsoft.com/device'
    }
}

function Get-SecretVerificationDecision {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Preferred', 'Required', 'Disabled')]
        [string]$Mode,

        [AllowNull()]
        [ValidateSet('Verified', 'DeviceNotPresent', 'NotConfiguredForUser', 'DisabledByPolicy', 'DeviceBusy', 'RetriesExhausted', 'Canceled', 'TimedOut', 'NotSupported', 'Unavailable', 'Error')]
        [string]$LocalResult,

        [DateTimeOffset]$VerifiedUntil = [DateTimeOffset]::MinValue,

        [DateTimeOffset]$Now = [DateTimeOffset]::Now
    )

    if ($Mode -eq 'Disabled') {
        return 'Bypass'
    }

    if ([string]::IsNullOrWhiteSpace($LocalResult) -and $VerifiedUntil -gt $Now) {
        return 'Grant'
    }

    if ([string]::IsNullOrWhiteSpace($LocalResult)) {
        return 'Local'
    }

    switch ($LocalResult) {
        'Verified' { return 'Grant' }
        { $_ -in @('DeviceNotPresent', 'NotConfiguredForUser', 'DisabledByPolicy', 'NotSupported', 'Unavailable') } {
            if ($Mode -eq 'Preferred') {
                return 'Microsoft'
            }
            return 'Blocked'
        }
        'DeviceBusy' { return 'Retry' }
        'Canceled' { return 'Canceled' }
        'TimedOut' { return 'TimedOut' }
        default { return 'Denied' }
    }
}

function Get-GraphErrorStatusCode {
    [CmdletBinding()]
    param([AllowNull()][System.Exception]$Exception)

    if ($null -eq $Exception) { return $null }
    # Generated Graph cmdlets and batch failures use ResponseStatusCode.
    # Invoke-MgGraphRequest's HttpResponseException uses Response.StatusCode.
    $response = Get-PropertyValue $Exception 'Response'
    foreach ($value in @(
        (Get-PropertyValue $Exception 'ResponseStatusCode')
        (Get-PropertyValue $response 'StatusCode')
        (Get-PropertyValue $Exception 'StatusCode')
    )) {
        if ($null -eq $value) { continue }
        try {
            $status = [int]$value
            if ($status -ge 100 -and $status -le 599) { return $status }
        }
        catch { }
    }
    return $null
}

function Get-GraphFailureCategory {
    [CmdletBinding()]
    param(
        [AllowNull()][string]$ErrorCode,
        [AllowNull()][string]$Message,
        [AllowNull()][Nullable[int]]$StatusCode
    )

    $combined = "$ErrorCode $Message"
    # OAuth's token endpoint uses HTTP 400 for explicit reauthentication errors.
    # Do not confuse a Graph bad-request response or generic token wording with it.
    if (($StatusCode -eq 400 -or $null -eq $StatusCode) -and ($ErrorCode -eq 'Consent' -or $combined -match '(?i)\bconsent_required\b|\bAADSTS65001\b')) { return 'Consent' }
    if ($StatusCode -eq 400 -and ($ErrorCode -eq 'Authentication' -or $combined -match '(?i)\binvalid_grant\b|\binteraction_required\b|\blogin_required\b|MsalUiRequiredException|AADSTS(50058|50076|50079|50173|70043|700082)\b')) { return 'Authentication' }
    # An actual HTTP response otherwise outranks incidental words in an SDK exception.
    switch ($StatusCode) {
        401 { return 'Authentication' }
        403 { return 'Permission' }
        404 { return 'NotFound' }
        407 { return 'Connectivity' }
        408 { return 'Timeout' }
        429 { return 'Throttled' }
        511 { return 'Connectivity' }
    }
    if ($StatusCode -ge 500 -and $StatusCode -le 599) { return 'Service' }
    if ($StatusCode -ge 100 -and $StatusCode -le 599) { return 'Unknown' }

    if ($ErrorCode -in @('Authentication','Permission','Connectivity','Timeout','Service','NotFound','Throttled','Consent')) { return $ErrorCode }
    if ($ErrorCode -eq 'MissingScopes') { return 'Permission' }
    if ($ErrorCode -in @('WrongAccount','WrongTenant','NotDelegated','NoContext')) { return 'Authentication' }
    # Token acquisition also needs a network. Transport failures are not proof
    # that an administrator's sign-in has expired.
    if ($combined -match '(?i)timed?\s*out|timeout|taskcanceled|operationcanceled') { return 'Timeout' }
    if ($combined -match '(?i)name.?resolution|name.*could not.*resolv|no such host|host.*not.*known|server or proxy.*not.*found|dns|socketexception|network.*unreachable|network.*unavailable|network.*error|connection.*(refused|reset|closed|failed)|unable to connect|could not.*connect|cannot.*connect|proxy.*(tunnel|authentication|connect|not.*found)|error.*sending.*request|ssl|tls|certificate.*(invalid|trust)|temporar.*failure.*resolv') { return 'Connectivity' }
    if ($combined -match '(?i)access.?denied|authorization_requestdenied|insufficient.?privilege') { return 'Permission' }
    if ($combined -match '(?i)invalid[_-]?authentication[_-]?token|expired[_-]?authentication[_-]?token|authenticationexpired|invalidauthenticationtoken|invalid_grant|interaction_required|login_required|MsalUiRequiredException|AADSTS(50058|50076|50079|50173|70043|700082)|token (has )?expired|refresh token.*expired|reauthentication.*required') { return 'Authentication' }
    if ($combined -match '(?i)not.?found|resource.?not.?found') { return 'NotFound' }
    if ($combined -match '(?i)too.?many.?requests|throttl') { return 'Throttled' }
    if ($combined -match '(?i)consent') { return 'Consent' }
    return 'Unknown'
}

function ConvertTo-GraphOperationError {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][Management.Automation.ErrorRecord]$ErrorRecord,
        [string]$Stage
    )

    $statusCode = $null
    $errorCode = [string]$ErrorRecord.FullyQualifiedErrorId
    $messages = [Collections.Generic.List[string]]::new()
    $exception = $ErrorRecord.Exception
    for ($depth = 0; $null -ne $exception -and $depth -lt 10; $depth++) {
        $messages.Add($exception.GetType().Name + ': ' + $exception.Message)
        $exceptionStatus = Get-GraphErrorStatusCode -Exception $exception
        if ($null -ne $exceptionStatus) { $statusCode = $exceptionStatus }
        if ($exception.PSObject.Properties['ErrorCode'] -and -not [string]::IsNullOrWhiteSpace([string]$exception.ErrorCode)) {
            $errorCode = [string]$exception.ErrorCode
        }
        $exception = $exception.InnerException
    }
    # SDK messages and PowerShell error IDs can contain response data. Only a
    # known classification crosses from the worker to the UI.
    $details = $messages -join ' '
    $publicCode = Get-GraphFailureCategory -ErrorCode $errorCode -Message $details -StatusCode $statusCode
    if ($publicCode -eq 'Unknown') {
        if ($details -match 'LAPS credential for a different device') { $publicCode = 'LapsDeviceMismatch' }
        elseif ($details -match 'LAPS password payload|decoded safely') { $publicCode = 'PasswordDecodeFailed' }
        elseif ($details -match '48-digit BitLocker|different BitLocker recovery-key|BitLocker key for a different device') { $publicCode = 'RecoveryKeyValidationFailed' }
    }
    return [pscustomobject]@{ Kind='Error'; ErrorCode=$publicCode; Message=''; StatusCode=$statusCode; Stage=$Stage }
}

function Get-FriendlyLapsErrorMessage {
    [CmdletBinding()]
    param(
        [AllowNull()][string]$ErrorCode,
        [AllowNull()][string]$Message,
        [AllowNull()][Nullable[int]]$StatusCode,
        [string]$Operation
    )

    if ($ErrorCode -eq 'WorkerStartFailed') {
        return 'The local background worker could not start. Retry the action; if it happens again, close and reopen Workbench.'
    }
    switch ($ErrorCode) {
        'GraphModuleUnavailable' { return 'Workbench could not load Microsoft.Graph.Authentication. Check the installed module version, then select Refresh.' }
        'LapsDeviceMismatch' { return 'Microsoft Graph returned a LAPS credential for a different computer. Refresh the device inventory and retry.' }
        'WrongAccount' { return 'Microsoft sign-in used a different account. Reconnect using the configured administrator account.' }
        'WrongTenant' { return 'Microsoft sign-in used a different tenant. Reconnect to the configured tenant.' }
        'MissingScopes' { return 'Microsoft sign-in is missing required Graph permissions. Check administrator consent, then reconnect.' }
        'NotDelegated' { return 'This workspace requires a delegated administrator sign-in. Reconnect using the configured account.' }
    }
    switch (Get-GraphFailureCategory -ErrorCode $ErrorCode -Message $Message -StatusCode $StatusCode) {
        'Connectivity' { return 'Cannot reach Microsoft services. Check your network or VPN connection, then select Refresh to retry. Your sign-in could not be verified.' }
        'Timeout' { return 'The Microsoft request timed out. Check your network or VPN connection, then select Refresh to retry. Your sign-in could not be verified.' }
        'Authentication' { return 'Microsoft requires you to sign in again. Select Sign in, then retry your action.' }
        'Permission' {
            if ($Operation -in @('Authenticate','Inventory')) { return 'Access was denied. Check the configured Graph inventory permissions and the administrator account access.' }
            return 'Access was denied. Check the configured Graph recovery permissions and use an eligible Entra role such as Cloud Device Administrator or Intune Administrator.'
        }
        'NotFound' {
            if ($Operation -in @('Authenticate','Inventory')) { return 'Microsoft Graph could not find the requested inventory resource. Select Refresh to retry.' }
            return 'No current recovery secret was found for the selected record. Refresh the device inventory and retry.'
        }
        'Throttled' { return 'Microsoft Graph is temporarily throttling requests. Wait a moment and retry.' }
        'Service' { return 'Microsoft Graph is temporarily unavailable. Wait a moment and retry.' }
        'Consent' { return "Administrator consent is required for this tool's Microsoft Graph permissions." }
    }
    $combined = "$ErrorCode $Message"
    if ($combined -match '(?i)password.?payload|decoded.?safely|passworddecodefailed') {
        return 'Microsoft Graph returned a LAPS password payload that this utility could not decode safely. Close and reopen the updated utility, then retry.'
    }
    if ($combined -match '(?i)48-digit BitLocker|recoverykeyvalidationfailed|different device') {
        return 'Microsoft Graph returned an invalid or mismatched BitLocker recovery-key payload. Refresh the device inventory and retry.'
    }
    return 'Microsoft Graph could not complete the request. Retry, then check the tenant connection and permissions if the problem continues.'
}

Export-ModuleMember -Function @(
    'ConvertFrom-LapsPasswordBase64'
    'Format-DeviceDetails'
    'Get-DeviceCompliancePresentation'
    'Get-DeviceAdminPortalUri'
    'Get-DeviceCodeFromMessage'
    'Get-FriendlyLapsErrorMessage'
    'Get-GraphErrorStatusCode'
    'Get-GraphFailureCategory'
    'ConvertTo-GraphOperationError'
    'Read-GraphCollectionPage'
    'Get-CurrentManagedDeviceMap'
    'Get-WorkbenchTimeoutSeconds'
    'Get-IntunePrimaryUserMap'
    'Get-SecretVerificationDecision'
    'Merge-IntuneLapsDeviceData'
    'Select-CurrentLapsCredential'
    'Test-BitLockerRecoveryKey'
    'Test-LapsGraphContext'
)
