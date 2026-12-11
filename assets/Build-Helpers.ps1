#Requires -Version 7.6
# Optional offline build. Only the source release can authorize a binary for loading.
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 7 -or $PSVersionTable.PSVersion.Minor -ne 6 -or
    [Environment]::Version.Major -ne 10 -or -not $IsWindows) {
    throw 'This optional build targets PowerShell 7.6 on Windows with .NET 10. Launch normally to compile from source.'
}

$root = Split-Path -Parent $PSScriptRoot
$files = 'Inventory.cs', 'assets/WindowsShellIdentity.cs', 'SecureClipboard.cs', 'WindowsHelloVerifier.cs', 'WindowsSessionNotifications.cs'
$trees = foreach ($file in $files) {
    $source = [IO.File]::ReadAllText((Join-Path $root $file)).Replace("`r`n", "`n")
    [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($source)
}

# Use only the compiler and reference assemblies shipped with this PowerShell.
$refs = foreach ($file in [IO.Directory]::GetFiles((Join-Path $PSHOME 'ref'), '*.dll') | Sort-Object) {
    [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($file)
}
$refs += [Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile([psobject].Assembly.Location)
$options = [Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new(
    [Microsoft.CodeAnalysis.OutputKind]::DynamicallyLinkedLibrary
).WithDeterministic($true).WithOptimizationLevel([Microsoft.CodeAnalysis.OptimizationLevel]::Release)
$compiler = [Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create(
    'M365Workbench.Helpers', [Microsoft.CodeAnalysis.SyntaxTree[]]$trees,
    [Microsoft.CodeAnalysis.MetadataReference[]]$refs, $options)
$buffer = [IO.MemoryStream]::new()
try {
    $result = $compiler.Emit($buffer)
    if (-not $result.Success) { throw "Helper compilation failed. $($result.Diagnostics -join [Environment]::NewLine)" }
    $bytes = $buffer.ToArray()
}
finally { $buffer.Dispose() }

$digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
if ($digest -cne 'F4229DD9DDBE05EAEE7A3BC572B8C3846932CC192A698B8D6C6FAE0A2771F604') {
    throw "This compiler produced an unrecognized build ($digest). No file was installed. Launch normally to compile from source."
}

$directory = Join-Path $root 'artifacts'
$null = [IO.Directory]::CreateDirectory($directory)
$path = Join-Path $directory 'Workbench.Helpers.dll'
$temp = Join-Path $directory ([IO.Path]::GetRandomFileName())
$file = [IO.File]::Open($temp, [IO.FileMode]::CreateNew)
try {
    try { $file.Write($bytes, 0, $bytes.Length) }
    finally { $file.Dispose() }
    [IO.File]::Move($temp, $path, $true)
}
finally { [IO.File]::Delete($temp) }
Write-Output $path
