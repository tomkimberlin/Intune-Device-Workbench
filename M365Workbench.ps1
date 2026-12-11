# Compatibility entry point for existing shortcuts and command lines.
[CmdletBinding()]
param(
    [switch]$DemoMode,
    [switch]$NoAutoConnect,
    [string]$RenderPreviewPath,
    [ValidateSet('Workspace', 'MicrosoftVerification', 'LapsClipboard', 'BitLockerClipboard', 'InventoryRefreshing')]
    [string]$RenderPreviewState = 'Workspace',
    [ValidateRange(100, 200)]
    [int]$TextScalePercent = 100
)

& (Join-Path $PSScriptRoot 'IntuneDeviceWorkbench.ps1') @PSBoundParameters
if (-not $?) { exit 1 }
