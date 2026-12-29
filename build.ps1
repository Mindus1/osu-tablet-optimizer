<#
.SYNOPSIS
    Builds osu-tablet-optimizer (pure x86-64 MASM Assembly, zero external runtime dependencies).
.DESCRIPTION
    Locates Visual Studio BuildTools (ml64.exe & link.exe) and the Windows SDK,
    assembles all asm\*.asm files, and links osu-tablet-optimizer.exe against
    Win32 system libraries only.
#>
[CmdletBinding()]
param(
    [switch]$Clean
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$AsmDir   = Join-Path $RepoRoot "asm"
$BuildDir = Join-Path $RepoRoot "build"
$OutExe   = Join-Path $RepoRoot "osu-tablet-optimizer.exe"

if ($Clean) {
    if (Test-Path $BuildDir) { Remove-Item -Recurse -Force $BuildDir }
    if (Test-Path $OutExe)   { Remove-Item -Force $OutExe }
    Write-Host "Cleaned build artifacts."
    exit 0
}

# 1. Locate VS BuildTools / MSVC Hostx64\x64
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsRoot = $null
if (Test-Path $vswhere) {
    $vsRoot = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
    if (-not $vsRoot) {
        $vsRoot = & $vswhere -latest -products * -property installationPath 2>$null
    }
}
if (-not $vsRoot) {
    $candidates = @(
        "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools",
        "C:\Program Files\Microsoft Visual Studio\2022\Community",
        "C:\Program Files\Microsoft Visual Studio\2022\Professional",
        "C:\Program Files\Microsoft Visual Studio\2022\Enterprise"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { $vsRoot = $c; break }
    }
}
if (-not $vsRoot) {
    throw "Visual Studio / BuildTools with MSVC x64 tools not found."
}

$msvcBase = Join-Path $vsRoot "VC\Tools\MSVC"
$msvcVer  = Get-ChildItem $msvcBase -Directory | Sort-Object Name -Descending | Select-Object -First 1
if (-not $msvcVer) {
    throw "No MSVC version found under $msvcBase"
}
$binDir  = Join-Path $msvcVer.FullName "bin\Hostx64\x64"
$ml64    = Join-Path $binDir "ml64.exe"
$linkExe = Join-Path $binDir "link.exe"
if (-not (Test-Path $ml64))    { throw "ml64.exe not found at $ml64" }
if (-not (Test-Path $linkExe)) { throw "link.exe not found at $linkExe" }

# 2. Locate Windows SDK um\x64 library directory
$sdkLibBase = "C:\Program Files (x86)\Windows Kits\10\Lib"
$sdkVer = Get-ChildItem $sdkLibBase -Directory | Sort-Object Name -Descending | Select-Object -First 1
if (-not $sdkVer) {
    throw "Windows 10/11 SDK not found under $sdkLibBase"
}
$sdkUmLib = Join-Path $sdkVer.FullName "um\x64"
if (-not (Test-Path $sdkUmLib)) {
    throw "Windows SDK um\x64 lib directory not found at $sdkUmLib"
}

Write-Host "Using MASM:   $ml64"
Write-Host "Using Linker: $linkExe"
Write-Host "Using SDK:    $sdkUmLib"

# 3. Assemble all asm\*.asm
if (-not (Test-Path $BuildDir)) {
    New-Item -ItemType Directory -Path $BuildDir | Out-Null
}

$asmFiles = Get-ChildItem -Path $AsmDir -Filter "*.asm" | Sort-Object Name
if ($asmFiles.Count -eq 0) {
    throw "No .asm files found in $AsmDir"
}

$objFiles = @()
foreach ($f in $asmFiles) {
    $obj = Join-Path $BuildDir ($f.BaseName + ".obj")
    $objFiles += $obj
    Write-Host "Assembling $($f.Name)..."
    & $ml64 /nologo /c /W3 /I "$AsmDir" /Fo "$obj" "$($f.FullName)"
    if ($LASTEXITCODE -ne 0) {
        throw "ml64.exe failed on $($f.Name) with exit code $LASTEXITCODE"
    }
}

# 4. Link osu-tablet-optimizer.exe
Write-Host "Linking $OutExe..."
$linkArgs = @(
    "/nologo",
    "/SUBSYSTEM:WINDOWS",
    "/ENTRY:WinMainCRTStartup",
    "/MACHINE:X64",
    "/OPT:REF",
    "/OPT:ICF",
    "/OUT:$OutExe",
    "/LIBPATH:$sdkUmLib"
) + $objFiles + @(
    "kernel32.lib",
    "user32.lib",
    "gdi32.lib",
    "comdlg32.lib",
    "shell32.lib",
    "comctl32.lib"
)

& $linkExe @linkArgs
if ($LASTEXITCODE -ne 0) {
    throw "link.exe failed with exit code $LASTEXITCODE"
}

$size = (Get-Item $OutExe).Length
Write-Host "Build succeeded: $OutExe ($size bytes)"