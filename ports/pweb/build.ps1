<#
.SYNOPSIS
    Builds the PWeb port for PlanetOS (Windows).

.DESCRIPTION
    Native PowerShell counterpart of build.sh: compiles pweb.dlib (WebKit-style
    engine), pweb_test.elf and pweb.elf (the GTK browser) with planc against the
    SDK in the PlanetOS artifact directory. Build the SDK first with
    .\run-qemu.ps1 -BuildOnly.

.PARAMETER Out
    Artifact directory with the built SDK (library/). Defaults to
    $env:PLANETOS_OUT, or <msys64>\tmp\planetos-qemu.

.PARAMETER Rebuild
    Ignores incremental build stamps and forces recompilation.

.EXAMPLE
    .\run-qemu.ps1 -BuildOnly
    .\ports\pweb\build.ps1
    .\run-qemu.ps1 -Sdl -Serial -Add pweb.elf
    # at the guest shell: pweb.elf
#>
[CmdletBinding()]
param(
    [string]$Out = '',
    [switch]$Rebuild,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = 'Stop'

$Port = $PSScriptRoot
$Root = Split-Path -Parent (Split-Path -Parent $Port)

function Fail([string]$Text) {
    Write-Host ('build: ' + $Text) -ForegroundColor Red
    exit 1
}

. (Join-Path $Root 'tools\inc_build.ps1')
if ($Rebuild) {
    $script:ForceRebuild = $true
}

# Discover MSYS2 root for the default artifact directory, Python fallback, and UCRT64 DLLs.
$MsysCandidates = @()
if ($env:MSYS2_ROOT) { $MsysCandidates += $env:MSYS2_ROOT }
$MsysCandidates += 'C:\msys64'
if ($env:USERPROFILE) { $MsysCandidates += (Join-Path $env:USERPROFILE 'msys64') }
if ($env:LOCALAPPDATA) { $MsysCandidates += (Join-Path $env:LOCALAPPDATA 'msys64') }
$Msys = $null
foreach ($candidate in $MsysCandidates) {
    if ($candidate -and (Test-Path (Join-Path $candidate 'usr\bin\bash.exe'))) {
        $Msys = $candidate
        break
    }
}
if ($Msys) {
    $UcrtBin = Join-Path $Msys 'ucrt64\bin'
    if (Test-Path $UcrtBin) {
        $env:PATH = $UcrtBin + ';' + $env:PATH
    }
}

$PlancFromEnv = $false
if ($env:PLANC) {
    $PlancFromEnv = $true
    $Planc = $env:PLANC
} else {
    $Planc = Join-Path $Root 'planc\build\planc'
}
if (-not (Test-Path $Planc) -and (Test-Path ($Planc + '.exe'))) {
    $Planc = $Planc + '.exe'
}

if ($Out -eq '') { $Out = $env:PLANETOS_OUT }
if (-not $Out) {
    if ($Msys) {
        $Out = Join-Path $Msys 'tmp\planetos-qemu'
    } else {
        $Out = Join-Path $env:USERPROFILE 'msys64\tmp\planetos-qemu'
    }
}
$LibDir = Join-Path $Out 'library'
if (-not (Test-Path $Planc)) {
    if ($PlancFromEnv) {
        Fail ("PLANC=$env:PLANC is not found")
    }
    Fail ('missing ' + $Planc + '; run .\run-qemu.ps1 -BuildOnly')
}
if (-not (Test-Path $LibDir)) {
    Fail ('no SDK in ' + $Out + '; run .\run-qemu.ps1 -BuildOnly first (or set -Out)')
}

# python is used only to read the shared dlib image-base plan, so pweb.dlib
# lands at the same address the image and other ports expect.
$Python = 'python'
if (-not (Get-Command $Python -ErrorAction SilentlyContinue)) {
    if ($Msys) {
        $pyExe = Join-Path $Msys 'ucrt64\bin\python.exe'
        if (Test-Path $pyExe) { $Python = $pyExe }
    }
}
$BasePweb = ''
$layout = & $Python (Join-Path $Root 'tools\dlib_layout.py') plan $LibDir --ps1
if ($LASTEXITCODE -ne 0) { Fail 'tools/dlib_layout.py plan failed' }
foreach ($line in $layout) {
    $kv = $line -split '=', 2
    if ($kv.Count -eq 2 -and $kv[0] -eq 'pweb') { $BasePweb = $kv[1] }
}
if ($BasePweb -eq '') { Fail 'tools/dlib_layout.py did not report a pweb image base' }

$Dom = Join-Path $Port 'dom.plan'
$Css = Join-Path $Port 'css.plan'
$Layout = Join-Path $Port 'layout.plan'
$Paint = Join-Path $Port 'paint.plan'
$WebView = Join-Path $Port 'web_view.plan'
$TestApp = Join-Path $Port 'pweb_test.plan'
$Browser = Join-Path $Port 'pweb_app.plan'
$LibFlags = '--library-dir=' + $LibDir
$Dlib = Join-Path $LibDir 'pweb\pweb.dlib'

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Dlib) | Out-Null

$Extra = @()
if ($ExtraArgs -and $ExtraArgs.Count -gt 0) {
    $Extra = @($ExtraArgs | Where-Object { $null -ne $_ -and $_ -ne '' })
}

Write-Host 'planc: compiling pweb.dlib...'
Invoke-PlancCached $Planc (@('-O2', '--target=planetos', $LibFlags,
    '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', '--import-lib=cairo',
    '--import-lib=pango', '--import-lib=gdk', '--import-lib=pjs',
    '--format=dlib', "--image-base=$BasePweb",
    $Dom, $Css, $Layout, $Paint, $WebView, '-o', $Dlib) + $Extra)

Write-Host 'planc: compiling pweb_test.elf...'
$TestElf = Join-Path $Out 'pweb_test.elf'
Invoke-PlancCached $Planc (@('-O2', '--target=planetos', $LibFlags,
    '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', '--import-lib=cairo',
    '--import-lib=pango', '--import-lib=gdk', '--import-lib=pjs', '--import-lib=pweb',
    $TestApp, '-o', $TestElf) + $Extra)

Write-Host 'planc: compiling pweb.elf...'
$BrowserElf = Join-Path $Out 'pweb.elf'
Invoke-PlancCached $Planc (@('-O2', '--target=planetos', $LibFlags,
    '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', '--import-lib=cairo',
    '--import-lib=pango', '--import-lib=gdk', '--import-lib=spirv', '--import-lib=venus',
    '--import-lib=gsk', '--import-lib=gtk', '--import-lib=pjs', '--import-lib=pweb',
    $Browser, '-o', $BrowserElf) + $Extra)

Write-Host ''
Write-Host ('Built ' + $Dlib + ', ' + $TestElf + ', and ' + $BrowserElf)
Write-Host 'Run the browser:'
Write-Host '  .\run-qemu.ps1 -Sdl -Serial -Add pweb.elf   (then type: pweb.elf)'
Write-Host '  .\run-qemu.ps1 -Headless -Add pweb.elf -Run ''pweb.elf --once'' -RunSeconds 40'
