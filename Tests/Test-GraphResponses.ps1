# Runs inside Test-IntuneDeviceWorkbench.ps1. Fresh runspaces match the production
# worker's scope (including its default strict mode); every Graph call is a stub.
& {
    function Invoke-GraphResponseFixture {
        param([string]$OperationName, [string]$Scenario, [int]$StatusCode = 0)
        $operation = Join-Path $productionOperations "$OperationName.ps1"
        $worker = [PowerShell]::Create()
        try {
            $null = $worker.AddScript({
                param($OperationPath, $ModulePath, $Scenario, $StatusCode)
                $recordedRequests = [Collections.Generic.List[string]]::new()
                function Invoke-MgGraphRequest {
                    param($Method, $Uri, $OutputType, $ErrorAction, $Body, $ContentType)
                    $recordedRequests.Add([string]$Uri)
                    if ($Scenario -eq 'HttpError') {
                        # Invoke-MgGraphRequest exposes Response.StatusCode, not
                        # the ResponseStatusCode property used by generated cmdlets.
                        $failure = [Net.Http.HttpRequestException]::new('Synthetic HTTP failure')
                        $failure | Add-Member -NotePropertyName Response -NotePropertyValue ([Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]$StatusCode))
                        throw $failure
                    }
                    if ($Scenario -like 'MixedBatch*') {
                        if ($Uri -like '*/managedDevices?*') {
                            return [pscustomobject]@{value=@(
                                [pscustomobject]@{ id='11111111-1111-4111-8111-111111111111'; deviceName='DEMO-DEVICE-ONE'; operatingSystem='Windows' }
                                [pscustomobject]@{ id='22222222-2222-4222-8222-222222222222'; deviceName='DEMO-DEVICE-TWO'; operatingSystem='Windows' }
                            )}
                        }
                        if ($Uri -notlike '*/$batch') { throw 'Unexpected request after a failed batch.' }
                        $statuses = $Scenario.Split('-')
                        $second = [pscustomobject]@{id='1';status=[int]$statuses[2];body=$null}
                        if ($Scenario -like '*-missing') { $second.PSObject.Properties.Remove('id') }
                        if ($Scenario -like '*-unknown') { $second.id='unrecognized' }
                        return [pscustomobject]@{responses=@(
                            [pscustomobject]@{id='2';status=[int]$statuses[1];body=$null}
                            $second
                        )}
                    }
                    if ($Scenario -in @('RepeatedKey','ConflictingKey','MissingKeyDevice','InvalidKeyDevice','ArrayKeyDevice') -and $Uri -like '*/recoveryKeys') {
                        $first = [pscustomobject]@{id='22222222-2222-4222-8222-222222222222'; deviceId='33333333-3333-4333-8333-333333333333'}
                        $second = [pscustomobject]@{id=([guid]$first.id).ToString('B'); deviceId=$first.deviceId}
                        if ($Scenario -like '*KeyDevice') { $second.id = '55555555-5555-4555-8555-555555555555' }
                        switch ($Scenario) {
                            'ConflictingKey' { $second.deviceId = '44444444-4444-4444-8444-444444444444' }
                            'MissingKeyDevice' { $second.PSObject.Properties.Remove('deviceId') }
                            'InvalidKeyDevice' { $second.deviceId = 'unknown' }
                            'ArrayKeyDevice' { $second.deviceId = @($first.deviceId) }
                        }
                        return [pscustomobject]@{value=@($first,$second)}
                    }
                    if ($Scenario -eq 'ConflictingManagedId' -and $Uri -like '*/managedDevices?*') {
                        return [pscustomobject]@{value=@(
                            [pscustomobject]@{id='11111111-1111-4111-8111-111111111111'; azureADDeviceId='33333333-3333-4333-8333-333333333333'; operatingSystem='Windows'}
                            [pscustomobject]@{id='{11111111-1111-4111-8111-111111111111}'; azureADDeviceId='44444444-4444-4444-8444-444444444444'; operatingSystem='Windows'}
                        )}
                    }
                    if ($Scenario -like 'Directory*' -and $Uri -like '*/devices?*') {
                        $first = [pscustomobject]@{id='11111111-1111-4111-8111-111111111111'; deviceId='33333333-3333-4333-8333-333333333333'; operatingSystem='Windows'}
                        $second = [pscustomobject]@{id=([guid]$first.id).ToString('N'); deviceId=([guid]$first.deviceId).ToString('B'); operatingSystem='Windows'}
                        switch ($Scenario) {
                            'DirectoryConflictingObjects' { $second.id = '22222222-2222-4222-8222-222222222222' }
                            'DirectoryConflictingDevices' { $second.deviceId = '44444444-4444-4444-8444-444444444444' }
                        }
                        return [pscustomobject]@{value=@($first,$second)}
                    }
                    if ($Scenario -eq 'Reenrollment') {
                        if ($Uri -like '*/managedDevices?*') {
                            $records = foreach ($index in 1..41) {
                                [pscustomobject]@{
                                    id = '11111111-1111-4111-8111-{0:d12}' -f $index
                                    azureADDeviceId = if ($index % 2) { '{33333333-3333-4333-8333-333333333333}' } else { '33333333333343338333333333333333' }
                                    deviceName = 'DEMO-DEVICE-REENROLLED'
                                    operatingSystem = 'Windows'
                                    lastSyncDateTime = [DateTimeOffset]::UnixEpoch.AddDays($index)
                                }
                            }
                            return [pscustomobject]@{ value=$records }
                        }
                        if ($Uri -like '*/$batch') {
                            $requests = ($Body | ConvertFrom-Json).requests
                            if ($requests.Count -ne 1 -or $requests[0].url -notlike '*/11111111-1111-4111-8111-000000000041/users?*') {
                                throw 'A superseded enrollment was included in the primary-user lookup.'
                            }
                        }
                    }
                    if ($Scenario -in @('ValidInventory','Reenrollment')) {
                        switch -Wildcard ($Uri) {
                            '*/managedDevices?*' { return ('{"value":[{"id":"11111111-1111-4111-8111-111111111111","azureADDeviceId":"33333333-3333-4333-8333-333333333333","deviceName":"DEMO-DEVICE-VALID","operatingSystem":"Windows"}]}' | ConvertFrom-Json) }
                            '*/$batch' { return ('{"responses":[{"id":"1","status":200,"body":{"value":[{"id":"44444444-4444-4444-8444-444444444444","displayName":"Demo User","userPrincipalName":"demo@contoso.com"}]}}]}' | ConvertFrom-Json) }
                            '*/deviceLocalCredentials?*' { return ('{"value":[{"id":"33333333-3333-4333-8333-333333333333","deviceName":"DEMO-DEVICE-VALID"}]}' | ConvertFrom-Json) }
                            '*/recoveryKeys' { return ('{"value":[{"id":"22222222-2222-4222-8222-222222222222","deviceId":"33333333-3333-4333-8333-333333333333"}]}' | ConvertFrom-Json) }
                            '*/devices?*' { return ('{"value":[{"id":"55555555-5555-4555-8555-555555555555","deviceId":"33333333-3333-4333-8333-333333333333","operatingSystem":"Windows"}]}' | ConvertFrom-Json) }
                            default { throw 'Unexpected fixture request' }
                        }
                    }
                    if ($Scenario -eq 'MalformedLastCollection' -and $recordedRequests.Count -eq 4) {
                        return [pscustomobject]@{ unexpected='not a collection' }
                    }
                    if ($recordedRequests.Count -eq 1) {
                        switch ($Scenario) {
                            'MissingValue' { return [pscustomobject]@{ '@odata.context'='synthetic' } }
                            'NullValue' { return [pscustomobject]@{ value=$null } }
                            'StringValue' { return [pscustomobject]@{ value='not a collection' } }
                            'ObjectValue' { return [pscustomobject]@{ value=[pscustomobject]@{ id='synthetic' } } }
                            'NullRecord' { return [pscustomobject]@{ value=@($null) } }
                            'StringRecord' { return [pscustomobject]@{ value=@('not a record') } }
                            'MissingRecordId' { return [pscustomobject]@{ value=@([pscustomobject]@{ deviceName='DEMO-DEVICE-INVALID' }) } }
                            'InvalidRecordId' { return [pscustomobject]@{ value=@([pscustomobject]@{ id='invalid'; deviceName='DEMO-DEVICE-INVALID' }) } }
                            'BlankNextLink' { return [pscustomobject]@{ value=@(); '@odata.nextLink'=' ' } }
                            'ArrayNextLink' { return [pscustomobject]@{ value=@(); '@odata.nextLink'=@('https://graph.microsoft.com/v1.0/deviceManagement/managedDevices?$skiptoken=synthetic') } }
                            'OtherCollection' { return [pscustomobject]@{ value=@(); '@odata.nextLink'='https://graph.microsoft.com/v1.0/devices?$skiptoken=synthetic' } }
                            'RecoveryRecord' { return [pscustomobject]@{ value=@(); '@odata.nextLink'='https://graph.microsoft.com/v1.0/informationProtection/bitlocker/recoveryKeys/22222222-2222-4222-8222-222222222222?$select=key' } }
                            'EmptyPageWithNext' { return [pscustomobject]@{ value=@(); '@odata.nextLink'='https://graph.microsoft.com/v1.0/deviceManagement/managedDevices?$skiptoken=A%2BB%3D%3D' } }
                        }
                    }
                    if ($Scenario -eq 'EmptyPageWithNext' -and $recordedRequests.Count -eq 2) {
                        return [pscustomobject]@{ value=@([pscustomobject]@{
                            id='11111111-1111-4111-8111-111111111111'; deviceName='DEMO-DEVICE-PAGED'; operatingSystem='macOS'
                        }) }
                    }
                    return [pscustomobject]@{ value=@() }
                }
                [object[]]$arguments = switch ([IO.Path]::GetFileNameWithoutExtension($OperationPath)) {
                    'BitLockerKey' { @('11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222', $ModulePath) }
                    'Credential' { @('11111111-1111-4111-8111-111111111111', $ModulePath) }
                    'Inventory' { @($ModulePath) }
                }
                $results = @(& $OperationPath @arguments)
                [pscustomobject]@{ Results=$results; Calls=$recordedRequests.ToArray() }
            }).AddArgument($operation).AddArgument($modulePath).AddArgument($Scenario).AddArgument($StatusCode)
            $output = @($worker.Invoke())
            if ($worker.HadErrors) { throw 'Graph-response fixture failed outside the operation result path.' }
            return $output[0]
        }
        finally { $worker.Dispose() }
    }

    foreach ($scenario in @('MissingValue', 'NullValue', 'StringValue', 'ObjectValue', 'NullRecord', 'StringRecord', 'MissingRecordId', 'InvalidRecordId', 'BlankNextLink', 'ArrayNextLink', 'OtherCollection', 'RecoveryRecord')) {
        $fixture = Invoke-GraphResponseFixture 'Inventory' $scenario
        Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'Error' -and $fixture.Calls.Count -eq 1) -Name "Inventory rejects $scenario without following another request or publishing incomplete data"
    }
    $fixture = Invoke-GraphResponseFixture 'Inventory' 'EmptyPageWithNext'
    Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'InventoryResult' -and $fixture.Calls.Count -eq 5 -and $fixture.Calls[1] -ceq 'https://graph.microsoft.com/v1.0/deviceManagement/managedDevices?$skiptoken=A%2BB%3D%3D') -Name 'An empty inventory page still follows the complete opaque nextLink unchanged'
    $fixture = Invoke-GraphResponseFixture 'Inventory' 'MalformedLastCollection'
    Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'Error' -and $fixture.Results[0].Stage -eq 'Entra device inventory' -and $fixture.Calls.Count -eq 4) -Name 'A malformed final collection cannot publish the earlier inventory collections'
    $fixture = Invoke-GraphResponseFixture 'Inventory' 'ValidInventory'
    $rows = @($fixture.Results[0].Devices)
    Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'InventoryResult' -and $fixture.Calls.Count -eq 5 -and $rows.Count -eq 1 -and $rows[0].PrimaryUser -eq 'Demo User' -and $rows[0].LapsAvailable -and $rows[0].BitLockerKeyCount -eq 1) -Name 'Valid JSON collections still merge one device with its actual primary user and recovery metadata'

    $fixture = Invoke-GraphResponseFixture 'Inventory' 'Reenrollment'
    $result = $fixture.Results[0]
    Assert-True -Condition ($result.Kind -eq 'InventoryResult' -and $result.Devices.Count -eq 1 -and
        $result.Devices[0].EntraDeviceId -eq '33333333-3333-4333-8333-333333333333' -and
        $result.Devices[0].PrimaryUser -eq 'Demo User' -and $result.Devices[0].LapsAvailable -and
        $result.Devices[0].BitLockerKeyCount -eq 1 -and $fixture.Calls.Count -eq 5) -Name '41 enrollments with equivalent GUIDs produce one primary-user lookup and one joined recovery row'

    foreach ($case in @(
        @{ Pair='404-401'; Expected=401 }
        @{ Pair='401-404'; Expected=401 }
        @{ Pair='503-401'; Expected=401 }
        @{ Pair='429-503'; Expected=503 }
        @{ Pair='403-408'; Expected=408 }
        @{ Pair='404-401-missing'; Expected=401 }
        @{ Pair='200-503-unknown'; Expected=503 }
        @{ Pair='200-401'; Expected=401 } # The malformed success body must not hide the sign-in failure.
    )) {
        $fixture = Invoke-GraphResponseFixture 'Inventory' ('MixedBatch-' + $case.Pair)
        $failure = $fixture.Results[0]
        Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Calls.Count -eq 2 -and
            $failure.Kind -eq 'Error' -and $failure.Stage -eq 'Intune primary users' -and
            $failure.StatusCode -eq $case.Expected) -Name "Mixed batch preserves the sign-in or connection failure ($($case.Pair))"
    }
    foreach ($scenario in @('RepeatedKey','MissingKeyDevice','InvalidKeyDevice','ArrayKeyDevice')) {
        $fixture = Invoke-GraphResponseFixture 'Inventory' $scenario
        $result = $fixture.Results[0]
        Assert-True -Condition ($result.Kind -eq 'InventoryResult' -and $result.Devices.Count -eq 1 -and
            $result.Devices[0].BitLockerKeyCount -eq 1 -and
            $result.Devices[0].BitLockerKeys[0].Id -eq '22222222-2222-4222-8222-222222222222') -Name "Repeated or orphan metadata leaves a single usable key ($scenario)"
    }
    $fixture = Invoke-GraphResponseFixture 'Inventory' 'ConflictingKey'
    Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'Error' -and
        $fixture.Results[0].Stage -eq 'inventory matching') -Name 'The same key ID on two different computers cannot publish an ambiguous snapshot'

    $fixture = Invoke-GraphResponseFixture 'Inventory' 'ConflictingManagedId'
    Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'Error' -and
        $fixture.Results[0].Stage -eq 'managed device inventory' -and $fixture.Calls.Count -eq 1) -Name 'An Intune ID linked to two devices stops refresh before any user lookup'
    foreach ($scenario in @('DirectoryConflictingObjects','DirectoryConflictingDevices')) {
        $fixture = Invoke-GraphResponseFixture 'Inventory' $scenario
        Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'Error' -and
            $fixture.Results[0].Stage -eq 'inventory matching') -Name "Conflicting directory links cannot replace the prior snapshot ($scenario)"
    }
    $fixture = Invoke-GraphResponseFixture 'Inventory' 'DirectoryEquivalentIds'
    $result = $fixture.Results[0]
    Assert-True -Condition ($result.Kind -eq 'InventoryResult' -and $result.Devices.Count -eq 1 -and
        $result.Devices[0].IsEntraOnly -and $result.Devices[0].ManagementStateDisplay -eq 'Entra only' -and
        $null -ne (Get-DeviceAdminPortalUri Entra $result.Devices[0])) -Name 'Equivalent directory GUIDs preserve one true Entra-only device and its portal link'

    $sameId = '33333333-3333-4333-8333-333333333333'
    $oldBackup=[pscustomobject]@{id=$sameId;deviceName='DEMO-DEVICE-OLD';lastBackupDateTime='2026-01-01T00:00:00Z'}
    $newBackup=[pscustomobject]@{id=$sameId;deviceName='DEMO-DEVICE-CURRENT';lastBackupDateTime='2026-05-01T00:00:00Z'}
    $undatedKey=[pscustomobject]@{id='66666666-6666-4666-8666-666666666666';deviceId=$sameId}
    $datedKey=[pscustomobject]@{id=$undatedKey.id;deviceId=$sameId;createdDateTime='2026-05-01T00:00:00Z';volumeType=1}
    $otherKey=[pscustomobject]@{id='55555555-5555-4555-8555-555555555555';deviceId=$sameId;createdDateTime='2026-01-01T00:00:00Z'}
    foreach ($reverse in @($false,$true)) {
        $backups=@($newBackup,$oldBackup)
        $overlap=@($undatedKey,$otherKey,$datedKey)
        if ($reverse) { [array]::Reverse($backups); [array]::Reverse($overlap) }
        $merged = Merge-IntuneLapsDeviceData -LapsMetadata $backups -BitLockerMetadata $overlap
        Assert-True -Condition ($merged.DeviceName -eq 'DEMO-DEVICE-CURRENT' -and
            $merged.LastBackupDateTime -eq [DateTimeOffset]$newBackup.lastBackupDateTime) -Name 'Repeated LAPS metadata keeps the most recent backup in either page order'
        Assert-True -Condition ($merged.BitLockerKeyCount -eq 2 -and $merged.BitLockerKeys[0].Id -eq $datedKey.id -and
            $merged.BitLockerKeys[0].VolumeDisplay -eq 'Operating system volume') -Name 'An incomplete overlap cannot replace the dated key or change newest-key ordering'
    }

    $complete = [pscustomobject]@{id=$sameId;deviceId=$sameId;displayName='DEMO-DEVICE-CURRENT';operatingSystem='Windows'}
    $sparse = [pscustomobject]@{id=$sameId;deviceId=$sameId}
    foreach ($overlap in @(@($complete,$sparse),@($sparse,$complete))) {
        $rows = @(Merge-IntuneLapsDeviceData -EntraDevices $overlap)
        Assert-True -Condition ($rows.Count -eq 1 -and $rows[0].DeviceName -eq $complete.displayName -and
            $rows[0].IsEntraOnly) -Name 'Partial Entra page overlaps never remove a complete Windows device'
    }

    $extended = '11111111-1111-4111-8111-111111111111' | Add-Member -NotePropertyName Fixture -NotePropertyValue 1 -PassThru
    $wrapped = [pscustomobject]@{id=$sameId;operatingSystem='Windows';azureADDeviceId=$extended;isEncrypted=($true | Add-Member -NotePropertyName Fixture -NotePropertyValue 1 -PassThru)}
    $row = Merge-IntuneLapsDeviceData -ManagedDevices @($wrapped)
    Assert-True -Condition ($row.EntraDeviceId -eq $extended -and $row.IsEncryptedDisplay -eq 'Yes') -Name 'Extended PowerShell primitives retain their GUID and boolean semantics'
    $recoveryOnly = @(Merge-IntuneLapsDeviceData -BitLockerMetadata @(
        [pscustomobject]@{id='55555555-5555-4555-8555-555555555555';deviceId='33333333-3333-4333-8333-333333333333'}
        [pscustomobject]@{id='66666666-6666-4666-8666-666666666666';deviceId='44444444-4444-4444-8444-444444444444'}
    ))
    Assert-True -Condition ($recoveryOnly.Count -eq 2 -and $recoveryOnly[0].DeviceName -ne $recoveryOnly[1].DeviceName) -Name 'Standalone key records have distinct device labels'
    foreach ($row in $recoveryOnly) {
        Assert-True -Condition (-not $row.IsEntraOnly -and -not $row.IsIntuneManaged -and $row.IsRecoveryMetadataOnly -and
            $row.ManagementStateDisplay -eq 'Recovery only' -and $row.PrimaryUser -eq 'Unavailable' -and
            $row.ManagementStateDescription -notlike '*exists in Microsoft Entra*' -and
            $row.DeviceName.Contains($row.EntraDeviceId) -and $row.SearchText.Contains($row.BitLockerKeys[0].Id) -and
            $null -eq (Get-DeviceAdminPortalUri Intune $row) -and $null -eq (Get-DeviceAdminPortalUri Entra $row)) -Name 'A standalone key remains searchable without inventing directory, management or assignment data'
    }
    $backup = Merge-IntuneLapsDeviceData -LapsMetadata @([pscustomobject]@{
        id='33333333-3333-4333-8333-333333333333';deviceName='DEMO-DEVICE-BACKUP'
    })
    Assert-True -Condition (-not $backup.IsEntraOnly -and $backup.IsRecoveryMetadataOnly -and $backup.LapsAvailable -and
        $backup.DeviceName -eq 'DEMO-DEVICE-BACKUP' -and -not $backup.SearchText.Contains('entra only')) -Name 'A backup without a matching directory row retains its metadata name and stays outside the Entra-only filter'

    $managed = [pscustomobject]@{
        id='11111111-1111-4111-8111-111111111111'; deviceName='DEMO-DEVICE-STATE'; operatingSystem='Windows'
        azureADDeviceId='33333333-3333-4333-8333-333333333333'; isEncrypted='false'
    }
    $keys = @(
        [pscustomobject]@{id='55555555-5555-4555-8555-555555555555'; deviceId=$managed.azureADDeviceId}
        [pscustomobject]@{id='22222222-2222-4222-8222-222222222222'; deviceId=$managed.azureADDeviceId}
    )
    $device = Merge-IntuneLapsDeviceData -ManagedDevices @($managed) -BitLockerMetadata $keys
    Assert-True -Condition ($null -eq $device.IsEncrypted -and $device.IsEncryptedDisplay -ne 'Yes') -Name 'A non-Boolean encryption state cannot become an affirmative encryption claim'
    Assert-True -Condition ($device.BitLockerKeys[0].Id -eq $keys[1].id -and $device.SearchText.Contains($keys[0].id) -and
        $device.SearchText.Contains($keys[1].id)) -Name 'Undated key choices have a stable order and both IDs remain searchable'
    Assert-True -Condition ($device.BitLockerKeys[0].SelectorDisplay.Contains($keys[1].id) -and
        $device.BitLockerKeys[1].SelectorDisplay.Contains($keys[0].id)) -Name 'Accessible key choices include the record ID when volume and backup time are identical'
    $pendingEnrollment = $managed.PSObject.Copy()
    $pendingEnrollment.azureADDeviceId = [guid]::Empty.ToString()
    foreach ($pages in @(@($managed,$pendingEnrollment),@($pendingEnrollment,$managed))) {
        $snapshot = Get-CurrentManagedDeviceMap -ManagedDevices $pages
        Assert-True -Condition ($snapshot.Count -eq 1 -and $snapshot.ContainsKey("entra:$($managed.azureADDeviceId)")) -Name 'Overlapping Intune pages retain a single linked enrollment regardless of arrival order'
    }
    $managed.isEncrypted = @($true)
    $device = Merge-IntuneLapsDeviceData -ManagedDevices @($managed)
    Assert-True -Condition ($null -eq $device.IsEncrypted -and $device.IsEncryptedDisplay -eq [string][char]0x2014) -Name 'An array instead of a Boolean leaves encryption unknown'
    $managed.isEncrypted = $true
    $device = Merge-IntuneLapsDeviceData -ManagedDevices @($managed)
    Assert-True -Condition ($device.IsEncrypted -and $device.IsEncryptedDisplay -eq 'Yes') -Name 'A Boolean true still displays encryption confirmed'
    $managed.isEncrypted = $false
    $managed.azureADDeviceId = @($managed.azureADDeviceId)
    $unlinked = @(Merge-IntuneLapsDeviceData -ManagedDevices @($managed) -BitLockerMetadata $keys)
    $pending = $unlinked | Where-Object IsIntuneManaged
    Assert-True -Condition ($unlinked.Count -eq 2 -and -not $pending.EntraDeviceId -and -not $pending.RecoveryAvailable -and
        $pending.IsEncryptedDisplay -eq 'No') -Name 'An array-shaped Entra ID cannot bind an unrelated record to an Intune enrollment'

    foreach ($operationName in @('Inventory', 'Credential', 'BitLockerKey')) {
        foreach ($status in @(401, 403, 404, 429, 503)) {
            $fixture = Invoke-GraphResponseFixture $operationName 'HttpError' $status
            Assert-True -Condition ($fixture.Results.Count -eq 1 -and $fixture.Results[0].Kind -eq 'Error' -and $fixture.Results[0].StatusCode -eq $status -and $fixture.Calls.Count -eq 1) -Name "$operationName preserves the SDK HTTP $status status for UI recovery"
        }
    }

    $batchFailure = [InvalidOperationException]::new('Synthetic batch failure')
    $batchFailure | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue 429
    Assert-True -Condition ((Get-GraphErrorStatusCode $batchFailure) -eq 429) -Name 'Batch subrequest status remains supported'
    $httpFailure = [Net.Http.HttpRequestException]::new('Synthetic transport failure', $null, [Net.HttpStatusCode]::ServiceUnavailable)
    Assert-True -Condition ((Get-GraphErrorStatusCode $httpFailure) -eq 503) -Name 'Standard HTTP exception status remains supported'
    foreach ($invalidStatus in @($null, 0, 99, 600, 'invalid')) {
        $failure = [Exception]::new('Synthetic failure')
        $failure | Add-Member -NotePropertyName ResponseStatusCode -NotePropertyValue $invalidStatus
        Assert-True -Condition ($null -eq (Get-GraphErrorStatusCode $failure)) -Name 'Missing or invalid HTTP status does not invent a status or hide the original failure'
    }
}
