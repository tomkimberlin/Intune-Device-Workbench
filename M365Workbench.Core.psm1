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

function ConvertTo-DeviceId {
    param([AllowNull()][object]$Value)

    if ($Value -isnot [string] -and $Value -isnot [guid]) { return }
    $id = [guid]::Empty
    if ([guid]::TryParse([string]$Value, [ref]$id) -and $id -ne [guid]::Empty) {
        return $id.ToString('D')
    }
}

function Read-GraphCollectionPage {
    param([AllowNull()][object]$Response, [Parameter(Mandatory)][string]$CollectionPath)

    if ($null -eq $Response -or $null -eq $Response.PSObject.Properties['value'] -or
        $Response.value -isnot [array]) {
        throw 'Microsoft Graph returned a malformed collection.'
    }
    foreach ($record in $Response.value) {
        $id = [guid]::Empty
        if ($record -isnot [pscustomobject] -or $null -eq $record.PSObject.Properties['id'] -or
            ($record.id -isnot [string] -and $record.id -isnot [guid]) -or
            -not [guid]::TryParse([string]$record.id, [ref]$id) -or $id -eq [guid]::Empty) {
            throw 'Microsoft Graph returned a malformed collection record.'
        }
    }

    $link = $Response.PSObject.Properties['@odata.nextLink']
    $next = $null
    if ($null -ne $link -and $null -ne $link.Value) {
        $next = $link.Value
        $uri = $null
        if ($next -isnot [string] -or -not [uri]::TryCreate($next, [UriKind]::Absolute, [ref]$uri) -or
            $uri.Scheme -ne 'https' -or $uri.Host -ne 'graph.microsoft.com' -or -not $uri.IsDefaultPort -or
            $uri.UserInfo -or $uri.Fragment -or
            -not [string]::Equals($uri.AbsolutePath, $CollectionPath, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Microsoft Graph returned an invalid collection page link.'
        }
    }
    # Keep the opaque continuation string exactly as Graph supplied it.
    return [pscustomobject]@{ Items = $Response.value; NextLink = $next }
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

function ConvertTo-DisplayDate {
    param(
        [AllowNull()]
        [Nullable[DateTimeOffset]]$Value,

        [string]$EmptyText = [string][char]0x2014
    )

    if ($null -eq $Value) {
        return $EmptyText
    }

    return $Value.ToLocalTime().ToString('MMM d, yyyy h:mm tt')
}

function Get-DeviceCompliancePresentation {
    param([AllowNull()][object]$Value)

    $text = 'Unknown'
    $foreground = '#475569'
    $background = '#F1F5F9'
    switch (([string]$Value).Trim().ToLowerInvariant()) {
        'compliant' { $text = 'Compliant'; $foreground = '#15803D'; $background = '#ECFDF3' }
        'noncompliant' { $text = 'Not compliant'; $foreground = '#B42318'; $background = '#FEF3F2' }
        'conflict' { $text = 'Conflict'; $foreground = '#B45309'; $background = '#FFFBEB' }
        'error' { $text = 'Error'; $foreground = '#B42318'; $background = '#FEF3F2' }
        'ingraceperiod' { $text = 'Grace period'; $foreground = '#B45309'; $background = '#FFFBEB' }
    }
    [pscustomobject]@{ Text = $text; Foreground = $foreground; Background = $background }
}

function ConvertTo-FriendlyComplianceState {
    param([AllowNull()][object]$Value)
    return (Get-DeviceCompliancePresentation -Value $Value).Text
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

function ConvertTo-BitLockerVolumeDisplay {
    param(
        [AllowNull()]
        [object]$Value
    )

    switch (([string]$Value).ToLowerInvariant()) {
        '1' { return 'Operating system volume' }
        'operatingsystemvolume' { return 'Operating system volume' }
        '2' { return 'Fixed data volume' }
        'fixeddatavolume' { return 'Fixed data volume' }
        '3' { return 'Removable data volume' }
        'removabledatavolume' { return 'Removable data volume' }
        default { return 'Unknown volume' }
    }
}

function ConvertTo-TrustTypeDisplay {
    param(
        [AllowNull()]
        [object]$Value
    )

    switch (([string]$Value).ToLowerInvariant()) {
        'azuread' { return 'Microsoft Entra joined' }
        'serverad' { return 'Hybrid Microsoft Entra joined' }
        'workplace' { return 'Microsoft Entra registered' }
        default { return [string][char]0x2014 }
    }
}

function ConvertTo-OwnerTypeDisplay {
    param(
        [AllowNull()]
        [object]$Value
    )

    switch (([string]$Value).ToLowerInvariant()) {
        'company' { return 'Corporate' }
        'personal' { return 'Personal' }
        default { return [string][char]0x2014 }
    }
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

function New-LapsDeviceRow {
    param(
        [AllowNull()]
        [string]$EntraDeviceId,

        [AllowNull()]
        [object]$ManagedDevice,

        [AllowNull()]
        [object]$LapsMetadata,

        [AllowNull()]
        [object[]]$BitLockerMetadata,

        [AllowNull()]
        [object]$EntraDevice,

        [AllowNull()]
        [System.Collections.IDictionary]$PrimaryUsersByManagedDeviceId
    )

    # Cache the optional property bags once per row. The null-conditional
    # lookups preserve missing fields without a pipeline call per property.
    $managed = ($ManagedDevice ?? [pscustomobject]@{}).PSObject.Properties
    $entra = ($EntraDevice ?? [pscustomobject]@{}).PSObject.Properties
    $laps = ($LapsMetadata ?? [pscustomobject]@{}).PSObject.Properties
    $isIntuneManaged = $null -ne $ManagedDevice
    $isEntraOnly = -not $isIntuneManaged -and $null -ne $EntraDevice
    $isRecoveryMetadataOnly = -not $isIntuneManaged -and $null -eq $EntraDevice
    $deviceName = [string]$managed['deviceName']?.Value
    if ([string]::IsNullOrWhiteSpace($deviceName)) {
        $deviceName = [string]$laps['deviceName']?.Value
    }
    if ([string]::IsNullOrWhiteSpace($deviceName)) {
        $deviceName = [string]$entra['displayName']?.Value
    }
    if ([string]::IsNullOrWhiteSpace($deviceName)) {
        $deviceName = if ($EntraDeviceId) { "Device ID $EntraDeviceId" } else { 'Unnamed device' }
    }

    # Device-level user fields describe enrollment, not current primary-user
    # assignment. Only a successful /managedDevices/{id}/users read is authority.
    $managedId = [string]$managed['id']?.Value
    $entraObjectId = [string]$entra['id']?.Value
    $primaryUser = if ($isEntraOnly) { 'Unassigned' } else { 'Unavailable' }
    $userPrincipalName = ''
    if ($null -ne $PrimaryUsersByManagedDeviceId -and $PrimaryUsersByManagedDeviceId.Contains($managedId) -and
        $null -ne $PrimaryUsersByManagedDeviceId[$managedId]) {
        $names = [System.Collections.Generic.List[string]]::new()
        $upns = [System.Collections.Generic.List[string]]::new()
        foreach ($user in $PrimaryUsersByManagedDeviceId[$managedId]) {
            $name = [string]$user.PSObject.Properties['displayName']?.Value
            $upn = [string]$user.PSObject.Properties['userPrincipalName']?.Value
            if (-not [string]::IsNullOrWhiteSpace($upn)) { $upns.Add($upn) }
            if ([string]::IsNullOrWhiteSpace($name)) { $name = $upn }
            if ([string]::IsNullOrWhiteSpace($name)) { $name = 'Assigned user (details unavailable)' }
            $names.Add($name)
        }
        $primaryUser = if ($names.Count -eq 0) { 'Unassigned' } else { $names -join '; ' }
        $userPrincipalName = $upns -join '; '
    }

    $lastSync = ConvertTo-LapsDateTimeOffset -Value $managed['lastSyncDateTime']?.Value
    $lastBackup = ConvertTo-LapsDateTimeOffset -Value $laps['lastBackupDateTime']?.Value
    $refreshDate = ConvertTo-LapsDateTimeOffset -Value $laps['refreshDateTime']?.Value
    $lapsAvailable = $null -ne $LapsMetadata -and [bool]$entraDeviceId
    $model = [string]$managed['model']?.Value
    if ([string]::IsNullOrWhiteSpace($model)) {
        $model = [string]$entra['model']?.Value
    }
    $serialNumber = [string]$managed['serialNumber']?.Value
    $osVersion = [string]$managed['osVersion']?.Value
    if ([string]::IsNullOrWhiteSpace($osVersion)) {
        $osVersion = [string]$entra['operatingSystemVersion']?.Value
    }
    $manufacturer = [string]$managed['manufacturer']?.Value
    if ([string]::IsNullOrWhiteSpace($manufacturer)) {
        $manufacturer = [string]$entra['manufacturer']?.Value
    }
    $complianceState = [string]$managed['complianceState']?.Value

    $bitLockerKeys = [System.Collections.Generic.List[object]]::new()
    foreach ($metadata in @($BitLockerMetadata)) {
        if ($null -eq $metadata) {
            continue
        }

        $keyId = ConvertTo-DeviceId $metadata.PSObject.Properties['id']?.Value
        $keyDeviceId = ConvertTo-DeviceId $metadata.PSObject.Properties['deviceId']?.Value
        if (-not $keyId -or -not $keyDeviceId -or $keyDeviceId -ne $entraDeviceId) {
            continue
        }

        $created = ConvertTo-LapsDateTimeOffset -Value $metadata.PSObject.Properties['createdDateTime']?.Value
        $volumeType = $metadata.PSObject.Properties['volumeType']?.Value
        $volumeDisplay = ConvertTo-BitLockerVolumeDisplay -Value $volumeType
        $createdDisplay = ConvertTo-DisplayDate -Value $created
        $bitLockerKeys.Add([pscustomobject]@{
            Id              = $keyId
            DeviceId        = $keyDeviceId
            CreatedDateTime = $created
            CreatedDisplay  = $createdDisplay
            VolumeType      = [string]$volumeType
            VolumeDisplay   = $volumeDisplay
            SelectorDisplay = "$volumeDisplay  •  $createdDisplay  •  ID $keyId"
        })
    }
    if ($bitLockerKeys.Count -gt 1) {
        $orderedBitLockerKeys = @($bitLockerKeys | Sort-Object -Property @{
            Expression = { $_.CreatedDateTime ?? [DateTimeOffset]::MinValue }
            Descending = $true
        }, Id)
    }
    else {
        $orderedBitLockerKeys = $bitLockerKeys.ToArray()
    }
    $bitLockerAvailable = $orderedBitLockerKeys.Count -gt 0
    $newestBitLockerDate = if ($bitLockerAvailable) { $orderedBitLockerKeys[0].CreatedDateTime } else { $null }

    $operatingSystem = [string]$managed['operatingSystem']?.Value
    if ([string]::IsNullOrWhiteSpace($operatingSystem)) {
        $operatingSystem = [string]$entra['operatingSystem']?.Value
    }
    if ([string]::IsNullOrWhiteSpace($operatingSystem) -and $null -ne $LapsMetadata) {
        $operatingSystem = 'Windows'
    }

    $entraLastSignIn = ConvertTo-LapsDateTimeOffset -Value $entra['approximateLastSignInDateTime']?.Value
    $enrolledDate = ConvertTo-LapsDateTimeOffset -Value $managed['enrolledDateTime']?.Value
    $isEncryptedValue = $managed['isEncrypted']?.Value
    # In PowerShell even the string 'false' is truthy. Only report actual booleans.
    if ($isEncryptedValue -isnot [bool]) { $isEncryptedValue = $null }
    $isEncryptedDisplay = if ($null -eq $isEncryptedValue) { [string][char]0x2014 } elseif ($isEncryptedValue) { 'Yes' } else { 'No' }
    $managementAgent = [string]$managed['managementAgent']?.Value
    if ([string]::IsNullOrWhiteSpace($managementAgent)) { $managementAgent = [string][char]0x2014 }
    $enrollmentType = [string]$managed['deviceEnrollmentType']?.Value
    if ([string]::IsNullOrWhiteSpace($enrollmentType)) { $enrollmentType = [string][char]0x2014 }

    if ($isIntuneManaged) {
        $source = 'Microsoft Intune'
        $managementStateDisplay = 'Intune managed'
        $managementStateDescription = 'A matching Microsoft Intune managed-device record was found.'
        $lastSyncDisplay = ConvertTo-DisplayDate -Value $lastSync -EmptyText 'Never'
    }
    elseif ($isEntraOnly) {
        $source = 'Microsoft Entra'
        $managementStateDisplay = 'Entra only'
        $managementStateDescription = 'This device exists in Microsoft Entra with no matching Intune managed-device record. It may be intentionally unmanaged, unenrolled, or stale.'
        $lastSyncDisplay = 'Not in Intune'
    }
    else {
        $source = 'Recovery metadata'
        $managementStateDisplay = 'Recovery only'
        $managementStateDescription = 'Recovery metadata was returned without a matching Microsoft Entra or Intune device record.'
        $lastSyncDisplay = 'No Intune record'
    }
    $searchText = @(
        $deviceName
        $primaryUser
        $userPrincipalName
        $serialNumber
        $model
        $manufacturer
        $osVersion
        $entraDeviceId
        $entraObjectId
        $source
        $managementStateDisplay
        $lastSyncDisplay
        foreach ($key in $orderedBitLockerKeys) { $key.Id }
    ) -join ' '

    [pscustomobject]@{
        IntuneDeviceId       = $managedId
        EntraDeviceId        = [string]$entraDeviceId
        EntraObjectId        = $entraObjectId
        DeviceName           = $deviceName
        PrimaryUser          = $primaryUser
        UserPrincipalName    = $userPrincipalName
        SerialNumber         = if ([string]::IsNullOrWhiteSpace($serialNumber)) { [string][char]0x2014 } else { $serialNumber }
        Manufacturer         = $manufacturer
        Model                = if ([string]::IsNullOrWhiteSpace($model)) { [string][char]0x2014 } else { $model }
        OperatingSystem      = $operatingSystem
        OSVersion            = $osVersion
        LastSyncDateTime     = $lastSync
        LastSyncDisplay      = $lastSyncDisplay
        ComplianceState      = $complianceState
        ComplianceDisplay    = ConvertTo-FriendlyComplianceState -Value $complianceState
        LapsAvailable        = [bool]$lapsAvailable
        LapsStatus           = if ($lapsAvailable) { 'Ready' } else { 'Not backed up' }
        LastBackupDateTime   = $lastBackup
        LastBackupDisplay    = ConvertTo-DisplayDate -Value $lastBackup
        RefreshDateTime      = $refreshDate
        RefreshDateDisplay   = ConvertTo-DisplayDate -Value $refreshDate
        BitLockerKeys        = $orderedBitLockerKeys
        BitLockerAvailable   = [bool]$bitLockerAvailable
        BitLockerKeyCount    = $orderedBitLockerKeys.Count
        BitLockerStatus      = if ($orderedBitLockerKeys.Count -eq 1) { '1 key' } elseif ($orderedBitLockerKeys.Count -gt 1) { "$($orderedBitLockerKeys.Count) keys" } else { 'No key' }
        BitLockerNewestDateTime = $newestBitLockerDate
        BitLockerNewestDisplay  = ConvertTo-DisplayDate -Value $newestBitLockerDate
        RecoveryAvailable    = [bool]($lapsAvailable -or $bitLockerAvailable)
        TrustType            = [string]$entra['trustType']?.Value
        TrustTypeDisplay     = ConvertTo-TrustTypeDisplay -Value $entra['trustType']?.Value
        EntraAccountEnabled  = $entra['accountEnabled']?.Value
        EntraLastSignInDateTime = $entraLastSignIn
        EntraLastSignInDisplay  = ConvertTo-DisplayDate -Value $entraLastSignIn
        DeviceOwnerType      = [string]$managed['managedDeviceOwnerType']?.Value
        DeviceOwnerDisplay   = ConvertTo-OwnerTypeDisplay -Value $managed['managedDeviceOwnerType']?.Value
        DeviceEnrollmentType = $enrollmentType
        ManagementAgent     = $managementAgent
        IsEncrypted         = $isEncryptedValue
        IsEncryptedDisplay  = $isEncryptedDisplay
        EnrolledDateTime    = $enrolledDate
        EnrolledDateDisplay = ConvertTo-DisplayDate -Value $enrolledDate
        InventorySource      = $source
        IsIntuneManaged      = $isIntuneManaged
        IsEntraOnly          = $isEntraOnly
        IsRecoveryMetadataOnly = $isRecoveryMetadataOnly
        ManagementStateDisplay = $managementStateDisplay
        ManagementStateDescription = $managementStateDescription
        IsStale              = $isIntuneManaged -and $null -ne $lastSync -and $lastSync -lt [DateTimeOffset]::Now.AddDays(-30)
        SearchText           = $searchText.ToLowerInvariant()
    }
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

    $lapsById = @{}
    foreach ($metadata in @($LapsMetadata)) {
        if ($null -eq $metadata) {
            continue
        }

        $id = ConvertTo-DeviceId $metadata.PSObject.Properties['id']?.Value
        if ($id) {
            $lapsById[$id] = $metadata
        }
    }

    $entraByDeviceId = @{}
    $deviceIdByObjectId = @{}
    foreach ($device in @($EntraDevices)) {
        if ($null -eq $device) {
            continue
        }

        $deviceId = ConvertTo-DeviceId $device.PSObject.Properties['deviceId']?.Value
        if (-not $deviceId) { continue }
        # A directory link is unambiguous only when the object and device
        # identifiers agree in both directions across all returned pages.
        $objectId = ConvertTo-DeviceId $device.PSObject.Properties['id']?.Value
        if ($objectId) {
            if ($deviceIdByObjectId.ContainsKey($objectId) -and $deviceIdByObjectId[$objectId] -ne $deviceId) {
                throw 'An Entra object has conflicting device associations.'
            }
            $deviceIdByObjectId[$objectId] = $deviceId
        }
        if ($entraByDeviceId.ContainsKey($deviceId)) {
            $previousObjectId = ConvertTo-DeviceId $entraByDeviceId[$deviceId].PSObject.Properties['id']?.Value
            if ($previousObjectId -and -not $objectId) { continue }
            if ($previousObjectId -and $previousObjectId -ne $objectId) {
                throw 'An Entra device has conflicting directory objects.'
            }
        }
        $entraByDeviceId[$deviceId] = $device
    }

    $bitLockerByDeviceId = @{}
    $keyOwners = @{}
    foreach ($metadata in @($BitLockerMetadata)) {
        if ($null -eq $metadata) {
            continue
        }

        # Ignore orphan records. Overlapping pages may repeat an ID, but two
        # different valid owners of the same key make the snapshot ambiguous.
        $deviceId = ConvertTo-DeviceId $metadata.PSObject.Properties['deviceId']?.Value
        $keyId = ConvertTo-DeviceId $metadata.PSObject.Properties['id']?.Value
        if (-not $deviceId -or -not $keyId) { continue }
        if ($keyOwners.ContainsKey($keyId)) {
            if ($keyOwners[$keyId] -ne $deviceId) { throw 'BitLocker metadata has conflicting device associations.' }
            continue
        }
        $keyOwners[$keyId] = $deviceId
        if (-not $bitLockerByDeviceId.ContainsKey($deviceId)) {
            $bitLockerByDeviceId[$deviceId] = [System.Collections.Generic.List[object]]::new()
        }
        $bitLockerByDeviceId[$deviceId].Add($metadata)
    }

    if ($PSCmdlet.ParameterSetName -eq 'Records') {
        $CurrentManagedDevices = Get-CurrentManagedDeviceMap -ManagedDevices $ManagedDevices
    }

    $rows = [System.Collections.Generic.List[object]]::new()
    $usedDeviceIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    foreach ($device in $CurrentManagedDevices.Values) {
        $entraId = ConvertTo-DeviceId $device.PSObject.Properties['azureADDeviceId']?.Value
        $metadata = $null
        $bitLocker = @()
        $entraDevice = $null
        if ($entraId) {
            $metadata = $lapsById[$entraId]
            $bitLocker = $bitLockerByDeviceId[$entraId]
            $entraDevice = $entraByDeviceId[$entraId]
            $null = $usedDeviceIds.Add($entraId)
        }

        $rows.Add((New-LapsDeviceRow -EntraDeviceId $entraId -ManagedDevice $device -LapsMetadata $metadata -BitLockerMetadata $bitLocker -EntraDevice $entraDevice -PrimaryUsersByManagedDeviceId $PrimaryUsersByManagedDeviceId))
    }

    # Include Windows devices present only in Entra, plus recovery records whose
    # corresponding directory object is not returned by the device inventory call.
    $remainingIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($id in $entraByDeviceId.Keys) {
        $entraOs = [string](Get-PropertyValue -InputObject $entraByDeviceId[$id] -Name 'operatingSystem')
        if ([string]::Equals($entraOs, 'Windows', [StringComparison]::OrdinalIgnoreCase) -or $lapsById.ContainsKey($id) -or $bitLockerByDeviceId.ContainsKey($id)) {
            $null = $remainingIds.Add($id)
        }
    }
    foreach ($id in $lapsById.Keys) { $null = $remainingIds.Add($id) }
    foreach ($id in $bitLockerByDeviceId.Keys) { $null = $remainingIds.Add($id) }

    foreach ($id in $remainingIds) {
        if (-not $usedDeviceIds.Contains($id)) {
            $rows.Add((New-LapsDeviceRow `
                -EntraDeviceId $id -ManagedDevice $null `
                -LapsMetadata $lapsById[$id] `
                -BitLockerMetadata @($bitLockerByDeviceId[$id]) `
                -EntraDevice $entraByDeviceId[$id]))
        }
    }

    return @($rows | Sort-Object DeviceName, UserPrincipalName)
}

function Get-CurrentManagedDeviceMap {
    param([AllowNull()][object[]]$ManagedDevices)

    $current = @{}
    $entraByManagedId = @{}
    foreach ($device in $ManagedDevices) {
        if ((Get-PropertyValue $device 'operatingSystem') -ne 'Windows') { continue }
        $entraId = ConvertTo-DeviceId $device.PSObject.Properties['azureADDeviceId']?.Value
        $managedId = ConvertTo-DeviceId $device.PSObject.Properties['id']?.Value
        # Re-enrollment may create multiple Intune IDs for a single computer.
        # The reverse would give different computers the same user and portal link.
        if ($managedId -and $entraId) {
            if ($entraByManagedId.ContainsKey($managedId) -and $entraByManagedId[$managedId] -ne $entraId) {
                throw 'An Intune managed-device ID has conflicting Entra device associations.'
            }
            $entraByManagedId[$managedId] = $entraId
            # A page boundary can straddle registration. Prefer the linked
            # record over a pending copy of that same enrollment in either order.
            $current.Remove("intune:$managedId")
        }
        elseif ($managedId -and $entraByManagedId.ContainsKey($managedId)) { continue }
        $key = if ($entraId) { "entra:$entraId" } else { 'intune:' + ($managedId ?? $device.id) }
        if ($current.ContainsKey($key)) {
            # Prefer the latest sync, then the latest enrollment. A stable ID
            # tie-break prevents page order from changing which user is shown.
            $previous = $current[$key]
            $comparison = 0
            foreach ($field in @('lastSyncDateTime','enrolledDateTime')) {
                $candidateDate = (ConvertTo-LapsDateTimeOffset (Get-PropertyValue $device $field)) ?? [DateTimeOffset]::MinValue
                $previousDate = (ConvertTo-LapsDateTimeOffset (Get-PropertyValue $previous $field)) ?? [DateTimeOffset]::MinValue
                $comparison = [DateTimeOffset]::Compare($candidateDate, $previousDate)
                if ($comparison -ne 0) { break }
            }
            if ($comparison -lt 0 -or ($comparison -eq 0 -and
                [string]::Compare([string]$device.id, [string]$previous.id, [StringComparison]::OrdinalIgnoreCase) -ge 0)) { continue }
        }
        $current[$key] = $device
    }
    return $current
}

function Get-IntunePrimaryUserMap {
    [CmdletBinding()]
    param([AllowNull()][object[]]$ManagedDevices)

    $usersById = @{}
    $pending = [System.Collections.Generic.Queue[object]]::new()
    $visited = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($device in @($ManagedDevices)) {
        if ((Get-PropertyValue $device 'operatingSystem') -ne 'Windows') { continue }
        $id = [string](Get-PropertyValue $device 'id')
        $canonicalId = ConvertTo-DeviceId $id
        if (-not $canonicalId) { throw 'Intune returned an invalid managed-device ID.' }
        if ($usersById.ContainsKey($id)) { continue }
        $usersById[$id] = [System.Collections.Specialized.OrderedDictionary]::new()
        $path = '/deviceManagement/managedDevices/' + $canonicalId + '/users'
        $url = $path + '?$select=id,displayName,userPrincipalName'
        $null = $visited.Add($url)
        $pending.Enqueue([pscustomobject]@{ DeviceId=$id; Path=$path; Url=$url; Page=1 })
    }

    while ($pending.Count -gt 0) {
        $requests = [System.Collections.Generic.List[object]]::new()
        $byRequestId = @{}
        while ($pending.Count -gt 0 -and $requests.Count -lt 20) {
            $item = $pending.Dequeue()
            $requestId = [string]($requests.Count + 1)
            $byRequestId[$requestId] = $item
            $requests.Add(@{ id=$requestId; method='GET'; url=$item.Url })
        }
        # POST is only the Graph batch envelope. Every enclosed request is a read.
        $body = @{ requests=@($requests.ToArray()) } | ConvertTo-Json -Depth 6 -Compress
        $batch = Invoke-MgGraphRequest -Method POST -Uri 'https://graph.microsoft.com/v1.0/$batch' -Body $body -ContentType 'application/json' -OutputType PSObject -ErrorAction Stop
        # Preserve the JSON shapes. Pipeline output would silently unwrap a
        # one-item array and coerce malformed IDs, statuses or bodies.
        if ($null -eq $batch -or $null -eq $batch.PSObject.Properties['responses'] -or $batch.responses -isnot [array]) {
            throw 'Invalid Intune primary-user batch response.'
        }
        $responses = $batch.responses
        $invalidBatch = $responses.Count -ne $requests.Count
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $failurePriority = -1
        $failureStatus = $null
        foreach ($response in $responses) {
            if ($null -eq $response -or $null -eq $response.PSObject.Properties['id'] -or
                $response.id -isnot [string] -or -not $byRequestId.ContainsKey($response.id) -or
                $null -eq $response.PSObject.Properties['status'] -or
                ($response.status -isnot [int] -and $response.status -isnot [long]) -or
                $response.status -lt 100 -or $response.status -gt 599) {
                $invalidBatch = $true
                continue
            }
            if (-not $seen.Add($response.id)) { $invalidBatch = $true }
            if ($response.status -eq 200) { continue }

            # Results may be out of order. Do not let an earlier missing user,
            # throttle or malformed body hide loss of sign-in or connectivity.
            $priority = switch (Get-GraphFailureCategory -StatusCode $response.status) {
                'Authentication' { 4 }
                'Connectivity' { 3 }
                'Timeout' { 2 }
                'Service' { 1 }
                default { 0 }
            }
            if ($priority -gt $failurePriority) {
                $failurePriority = $priority
                $failureStatus = $response.status
            }
        }
        if ($null -ne $failureStatus) {
            $failure = [InvalidOperationException]::new('Intune primary-user lookup failed. Retry the inventory refresh.')
            $failure | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue $failureStatus
            $failure | Add-Member -NotePropertyName ErrorCode -NotePropertyValue 'PrimaryUserLookupFailed'
            throw $failure
        }
        if ($invalidBatch) { throw 'Incomplete or invalid Intune primary-user batch response.' }

        foreach ($response in $responses) {
            $item = $byRequestId[$response.id]
            $page = Read-GraphCollectionPage -Response $response.body -CollectionPath ('/v1.0' + $item.Path)
            $assignments = $usersById[$item.DeviceId]
            foreach ($user in $page.Items) {
                foreach ($field in @('displayName','userPrincipalName')) {
                    $property = $user.PSObject.Properties[$field]
                    if ($null -ne $property -and $null -ne $property.Value -and $property.Value -isnot [string]) {
                        throw 'Invalid Intune primary-user details.'
                    }
                }
                # Overlapping pages must not duplicate the same assignment.
                $userId = [guid]$user.id
                if (-not $assignments.Contains($userId)) { $assignments.Add($userId, $user) }
            }
            if ($page.NextLink) {
                $nextUrl = $item.Path
                $queryStart = $page.NextLink.IndexOf('?')
                if ($queryStart -ge 0) { $nextUrl += $page.NextLink.Substring($queryStart) }
                if ($item.Page -ge 100 -or -not $visited.Add($nextUrl)) { throw 'Intune primary-user pagination did not complete safely.' }
                $item.Url = $nextUrl
                $item.Page++
                $pending.Enqueue($item)
            }
        }
    }
    $result = @{}
    foreach ($id in $usersById.Keys) { $result[$id] = @($usersById[$id].Values) }
    return $result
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
