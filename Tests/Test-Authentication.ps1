# Run the actual authentication operation in an isolated runspace. Replace only
# the SDK boundary; no installed Graph module, cached credentials, or tenant is used.
& {
    $authPath = Join-Path $productionOperations 'Authenticate.ps1'

    function Invoke-AuthenticationFixture {
        param([string]$Scenario)
        $worker = [PowerShell]::Create()
        try {
            $null = $worker.AddScript({
                param($OperationPath, $ModulePath, $Scenario)
                $authFixture = @{ ConnectCalls=0; ConnectArguments=$null; SessionUsable=($Scenario -eq 'Cached') }
                $authFixture.Context = [pscustomobject]@{
                    Account = 'admin@contoso.com'
                    TenantId = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
                    AuthType = 'Delegated'
                    Scopes = @('Device.Read.All', 'DeviceManagementManagedDevices.Read.All')
                }
                if ($Scenario -eq 'FirstSignIn') { $authFixture.Context = $null }
                function Import-Module {
                    param($Name, [switch]$Force, $MinimumVersion, $ErrorAction)
                    if ($Name -eq 'Microsoft.Graph.Authentication') { return }
                    Microsoft.PowerShell.Core\Import-Module -Name $Name -Force:$Force -ErrorAction Stop
                }
                function Get-MgContext { $authFixture.Context }
                function Set-MgRequestContext { param($ClientTimeout,$MaxRetry) }
                function Invoke-MgGraphRequest {
                    param($Method,$Uri,$OutputType,$ErrorAction)
                    if(-not $authFixture.SessionUsable) { throw 'Synthetic session was not authenticated.' }
                    [pscustomobject]@{value=@([pscustomobject]@{id='11111111-1111-4111-8111-111111111111'})}
                }
                function Connect-MgGraph {
                    param($TenantId, [switch]$UseDeviceCode, $Scopes, $ContextScope, $ClientTimeout, [switch]$NoWelcome, $ErrorAction)
                    $authFixture.ConnectCalls++
                    $authFixture.ConnectArguments = @{
                        TenantId = $TenantId; UseDeviceCode = [bool]$UseDeviceCode
                        Scopes = @($Scopes); ContextScope = $ContextScope
                    }
                    if ($Scenario -eq 'AuthenticationFails') {
                        throw [Net.Http.HttpRequestException]::new('Synthetic expired sign-in', $null, [Net.HttpStatusCode]::Unauthorized)
                    }
                    $authFixture.Context = [pscustomobject]@{
                        Account = 'admin@contoso.com'
                        TenantId = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
                        AuthType = 'Delegated'
                        Scopes = @('Device.Read.All', 'DeviceManagementManagedDevices.Read.All')
                    }
                    if ($Scenario -eq 'SdkOutput') {
                        Write-Host 'Synthetic SDK diagnostic'
                        [pscustomobject]@{ Kind='SdkDiagnostic'; Detail='Extra context' }
                    }
                    if ($Scenario -ne 'Cached') {
                        $prompt = 'To sign in, use a web browser to open the page https://microsoft.com/devicelogin and enter the code A1B2C3D4E to authenticate.'
                        if ($Scenario -eq 'InformationPrompt') { Write-Host $prompt } else { $prompt }
                    }
                    switch ($Scenario) {
                        'WrongAccount' { $authFixture.Context.Account = 'other@contoso.com' }
                        'WrongTenant' { $authFixture.Context.TenantId = '11111111-1111-4111-8111-111111111111' }
                        'MissingScopes' { $authFixture.Context.Scopes = @('Device.Read.All') }
                        'NotDelegated' { $authFixture.Context.AuthType = 'AppOnly' }
                    }
                    $authFixture.SessionUsable = $true
                }
                $output = @(& $OperationPath 'contoso.onmicrosoft.com' 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee' 'admin@contoso.com' @('Device.Read.All', 'DeviceManagementManagedDevices.Read.All') $ModulePath '2.38.0')
                [pscustomobject]@{
                    Output = $output
                    Results = @($output | Where-Object { $_.PSObject.Properties['Kind'] })
                    Codes = @($output | ForEach-Object { Get-DeviceCodeFromMessage -Message $_ } | Where-Object { $null -ne $_ })
                    ConnectCalls = $authFixture.ConnectCalls
                    ConnectArguments = $authFixture.ConnectArguments
                    SessionUsable = $authFixture.SessionUsable
                }
            }).AddArgument($authPath).AddArgument($modulePath).AddArgument($Scenario)
            $output = @($worker.Invoke())
            if ($worker.HadErrors) { throw 'Authentication fixture failed outside the operation result path.' }
            return $output[0]
        }
        finally { $worker.Dispose() }
    }

    $stale = Invoke-AuthenticationFixture 'Expired'
    Assert-True -Condition ($stale.ConnectCalls -eq 1 -and $stale.SessionUsable -and $stale.Results.Count -eq 1 -and $stale.Results[0].Kind -eq 'AuthResult') -Name 'Reconnect establishes authentication even when an expired session still has matching account, tenant, and scope metadata'
    Assert-True -Condition ($stale.Codes.Count -eq 1 -and $stale.Codes[0].UserCode -eq 'A1B2C3D4E') -Name 'A fresh reconnect device-code prompt reaches the existing UI output stream'
    $informationPrompt = Invoke-AuthenticationFixture 'InformationPrompt'
    Assert-True -Condition ($informationPrompt.Codes.Count -eq 1 -and $informationPrompt.Codes[0].UserCode -eq 'A1B2C3D4E') -Name 'The sign-in UI also accepts SDK device-code prompts written to the host information stream'

    $noisy = Invoke-AuthenticationFixture 'SdkOutput'
    Assert-True -Condition ($noisy.Output.Count -eq 2 -and $noisy.Output[0] -ceq 'Enter the code A1B2C3D4E to authenticate.' -and
        $noisy.Output[1].Kind -eq 'AuthResult') -Name 'Only a normalized device prompt and validated result cross the authentication worker boundary'

    $cached = Invoke-AuthenticationFixture 'Cached'
    Assert-True -Condition ($cached.ConnectCalls -eq 1 -and $cached.Results.Count -eq 1 -and $cached.Results[0].Kind -eq 'AuthResult' -and $cached.Codes.Count -eq 0) -Name 'Sign-in lets the SDK reuse a valid cache without inventing an interactive verification grant'
    $arguments = $cached.ConnectArguments
    Assert-True -Condition ($null -ne $arguments -and $arguments.ContextScope -eq 'CurrentUser' -and $arguments.UseDeviceCode -and $arguments.TenantId -eq 'contoso.onmicrosoft.com' -and ($arguments.Scopes -join ',') -eq 'Device.Read.All,DeviceManagementManagedDevices.Read.All') -Name 'Reconnect preserves the configured tenant, scopes, device-code flow, and secure CurrentUser cache'

    $failed = Invoke-AuthenticationFixture 'AuthenticationFails'
    Assert-True -Condition ($failed.ConnectCalls -eq 1 -and $failed.Results.Count -eq 1 -and $failed.Results[0].Kind -eq 'Error' -and $failed.Results[0].StatusCode -eq 401 -and -not $failed.SessionUsable) -Name 'Failed authentication cannot become sign-in success just because old context metadata still matches'

    foreach ($reason in @('WrongAccount', 'WrongTenant', 'MissingScopes', 'NotDelegated')) {
        $rejected = Invoke-AuthenticationFixture $reason
        Assert-True -Condition ($rejected.ConnectCalls -eq 1 -and $rejected.Results.Count -eq 1 -and $rejected.Results[0].Kind -eq 'Error' -and $rejected.Results[0].ErrorCode -eq $reason) -Name "The newly authenticated context must still pass $reason validation"
    }
    $first = Invoke-AuthenticationFixture 'FirstSignIn'
    Assert-True -Condition ($first.ConnectCalls -eq 1 -and $first.Results.Count -eq 1 -and $first.Results[0].Kind -eq 'AuthResult' -and $first.Codes.Count -eq 1) -Name 'First sign-in without a previous Graph context still completes normally'
}
