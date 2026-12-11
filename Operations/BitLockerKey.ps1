param($DeviceId, $RecoveryKeyId, $CoreModulePath)

$ErrorActionPreference = 'Stop'
Import-Module $CoreModulePath
$response = $null
$recoveryKey = $null

try {
    $parsedDeviceId = [Guid]::Empty
    $parsedKeyId = [Guid]::Empty
    if (-not [Guid]::TryParse($DeviceId, [ref]$parsedDeviceId) -or $parsedDeviceId -eq [Guid]::Empty) {
        throw 'The selected computer does not have a usable Microsoft Entra device ID.'
    }
    if (-not [Guid]::TryParse($RecoveryKeyId, [ref]$parsedKeyId) -or $parsedKeyId -eq [Guid]::Empty) {
        throw 'The selected BitLocker recovery-key record is invalid.'
    }

    $escapedKeyId = [Uri]::EscapeDataString($parsedKeyId.ToString())
    $uri = "https://graph.microsoft.com/v1.0/informationProtection/bitlocker/recoveryKeys/$escapedKeyId`?`$select=id,key,deviceId"
    $response = Invoke-MgGraphRequest -Method GET -Uri $uri -OutputType PSObject -ErrorAction Stop
    if ($response -isnot [pscustomobject] -or
        ($response.id -isnot [string] -and $response.id -isnot [guid]) -or
        [guid]$response.id -ne $parsedKeyId) {
        throw 'Microsoft Graph returned a different BitLocker recovery-key record.'
    }
    $responseDeviceId = [guid]::Empty
    if (($response.deviceId -isnot [string] -and $response.deviceId -isnot [guid]) -or
        -not [guid]::TryParse([string]$response.deviceId, [ref]$responseDeviceId) -or $responseDeviceId -ne $parsedDeviceId) {
        throw 'Microsoft Graph returned a BitLocker key for a different device.'
    }

    if ($response.key -is [string]) { $recoveryKey = $response.key.Trim() }
    if ($null -eq $recoveryKey -or -not (Test-BitLockerRecoveryKey -Value $recoveryKey)) {
        throw 'Microsoft Graph did not return a valid 48-digit BitLocker recovery key.'
    }

    [pscustomobject]@{
        Kind = 'BitLockerKeyResult'
        DeviceId = $parsedDeviceId.ToString()
        RecoveryKeyId = $parsedKeyId.ToString()
        RecoveryKey = $recoveryKey
    }
}
catch {
    ConvertTo-GraphOperationError -ErrorRecord $_
}
finally {
    foreach ($record in @($response)) {
        if ($null -ne $record -and $null -ne $record.PSObject.Properties['key']) { $record.key = $null }
    }
    $recoveryKey = $null
    $response = $null
}
