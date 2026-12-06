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

.EXAMPLE
    .\run-qemu.ps1 -BuildOnly
    .\ports\pweb\build.ps1
    .\run-qemu.ps1 -Sdl -Serial -Add pweb.elf
    # at the guest shell: pweb.elf
#>
[CmdletBinding()]
param(
    [string]$Out = ''
)

$ErrorActionPreference = 'Stop'

$Port = $PSScriptRoot
$Root = Split-Path -Parent (Split-Path -Parent $Port)
$Planc = Join-Path $Root 'planc\build\planc.exe'

function Fail([string]$Text) {
    Write-Host ('build: ' + $Text) -ForegroundColor Red
    exit 1
}

if ($Out -eq '') { $Out = $env:PLANETOS_OUT }
if (-not $Out) {
    $msys = if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { Join-Path $env:USERPROFILE 'msys64' }
    $Out = Join-Path $msys 'tmp\planetos-qemu'
}
$LibDir = Join-Path $Out 'library'
if (-not (Test-Path $LibDir)) {
    Fail ('no SDK in ' + $Out + '; run .\run-qemu.ps1 -BuildOnly first (or set -Out)')
}
if (-not (Test-Path $Planc)) { Fail ('missing ' + $Planc + '; run .\run-qemu.ps1 -BuildOnly') }

# python is used only to read the shared dlib image-base plan, so pweb.dlib
# lands at the same address the image and other ports expect.
$Python = 'python'
if (-not (Get-Command $Python -ErrorAction SilentlyContinue)) {
    $msys = if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { Join-Path $env:USERPROFILE 'msys64' }
    $pyExe = Join-Path $msys 'ucrt64\bin\python.exe'
    if (Test-Path $pyExe) { $Python = $pyExe }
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

# planc writes warnings to stderr; under $ErrorActionPreference = 'Stop' that
# would become a terminating NativeCommandError, so only the exit code decides.
function Invoke-Planc([object[]]$PlancArgs) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $Planc @PlancArgs
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($code -ne 0) { Fail ('planc failed: ' + ($PlancArgs -join ' ')) }
}

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Dlib) | Out-Null

Write-Host 'planc: compiling pweb.dlib...'
Invoke-Planc @('-O2', '--target=planetos', $LibFlags,
    '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', '--import-lib=cairo',
    '--import-lib=pango', '--import-lib=gdk', '--import-lib=pjs',
    '--format=dlib', "--image-base=$BasePweb",
    $Dom, $Css, $Layout, $Paint, $WebView, '-o', $Dlib)

Write-Host 'planc: compiling pweb_test.elf...'
$TestElf = Join-Path $Out 'pweb_test.elf'
Invoke-Planc @('-O2', '--target=planetos', $LibFlags,
    '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', '--import-lib=cairo',
    '--import-lib=pango', '--import-lib=gdk', '--import-lib=pjs', '--import-lib=pweb',
    $TestApp, '-o', $TestElf)

Write-Host 'planc: compiling pweb.elf...'
$BrowserElf = Join-Path $Out 'pweb.elf'
Invoke-Planc @('-O2', '--target=planetos', $LibFlags,
    '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', '--import-lib=cairo',
    '--import-lib=pango', '--import-lib=gdk', '--import-lib=spirv', '--import-lib=venus',
    '--import-lib=gsk', '--import-lib=gtk', '--import-lib=pjs', '--import-lib=pweb',
    $Browser, '-o', $BrowserElf)

Write-Host ''
Write-Host ('Built ' + $Dlib + ', ' + $TestElf + ', and ' + $BrowserElf)
Write-Host 'Run the browser:'
Write-Host '  .\run-qemu.ps1 -Sdl -Serial -Add pweb.elf   (then type: pweb.elf)'
Write-Host '  .\run-qemu.ps1 -Headless -Add pweb.elf -Run ''pweb.elf --once'' -RunSeconds 40'
