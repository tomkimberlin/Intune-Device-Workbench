param($DeviceId, $CoreModulePath)

$ErrorActionPreference = 'Stop'
Import-Module $CoreModulePath
$response = $null
$records = @()
$credential = $null
$password = $null

try {
    $parsedId = [Guid]::Empty
    if (-not [Guid]::TryParse($DeviceId, [ref]$parsedId) -or $parsedId -eq [Guid]::Empty) {
        throw 'The selected computer does not have a usable Microsoft Entra device ID.'
    }

    $escapedId = [Uri]::EscapeDataString($parsedId.ToString())
    $uri = "https://graph.microsoft.com/v1.0/directory/deviceLocalCredentials/$escapedId`?`$select=id,credentials"
    $response = Invoke-MgGraphRequest -Method GET -Uri $uri -OutputType PSObject -ErrorAction Stop
    $records = @($response)
    if ($null -ne $response -and $null -ne $response.PSObject.Properties['value']) {
        $records = @($response.value)
    }
    $returnedId = [guid]::Empty
    if ($records.Count -ne 1 -or $null -eq $records[0] -or $null -eq $records[0].PSObject.Properties['id'] -or
        ($records[0].id -isnot [string] -and $records[0].id -isnot [guid]) -or
        -not [guid]::TryParse([string]$records[0].id, [ref]$returnedId) -or $returnedId -ne $parsedId) {
        throw 'Microsoft Graph returned a LAPS credential for a different device.'
    }

    $entries = $records[0].PSObject.Properties['credentials']
    if ($null -ne $entries -and $null -ne $entries.Value) {
        if ($entries.Value -isnot [array]) { throw 'The LAPS password payload is malformed.' }
        foreach ($entry in $entries.Value) {
            if ($entry -isnot [pscustomobject]) { throw 'The LAPS password payload is malformed.' }
            foreach ($field in @('passwordBase64', 'accountName')) {
                $property = $entry.PSObject.Properties[$field]
                if ($null -ne $property -and $null -ne $property.Value -and $property.Value -isnot [string]) {
                    throw 'The LAPS password payload is malformed.'
                }
            }
        }
        $credential = Select-CurrentLapsCredential -Credentials $entries.Value
    }
    if ($null -eq $credential) {
        [pscustomobject]@{ Kind = 'Error'; ErrorCode = 'NoCredential'; Message = 'No current LAPS credential was returned.'; StatusCode = 404 }
        return
    }

    $password = ConvertFrom-LapsPasswordBase64 -PasswordBase64 ([string]$credential.passwordBase64)

    [pscustomobject]@{
        Kind = 'CredentialResult'
        DeviceId = $parsedId.ToString()
        AccountName = [string]$credential.accountName
        Password = $password
    }
}
catch {
    ConvertTo-GraphOperationError -ErrorRecord $_
}
finally {
    foreach ($record in $records) {
        if ($null -eq $record -or $null -eq $record.PSObject.Properties['credentials']) { continue }
        foreach ($item in @($record.credentials)) {
            if ($null -ne $item -and $null -ne $item.PSObject.Properties['passwordBase64']) { $item.passwordBase64 = $null }
        }
    }
    $password = $null
    $credential = $null
    $response = $null
}
