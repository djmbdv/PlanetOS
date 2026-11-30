<#
.SYNOPSIS
    Builds the DOOM port (doomgeneric) for PlanetOS.

.DESCRIPTION
    Compiles the hand-maintained doom.plan with planc against the SDK in the
    PlanetOS artifact directory. upstream/ is kept for reference only: the port
    has diverged from c2vala's output and is edited directly.

.PARAMETER Regenerate
    Rejected. doom.plan is hand-maintained; translating upstream/*.c again would
    discard the port fixes, so run c2vala and port the result manually.

.PARAMETER Out
    Artifact directory with the built SDK (library/). Defaults to
    $env:PLANETOS_OUT, or <msys64>\tmp\planetos-qemu. Build it first with
    .\run-qemu.ps1 -BuildOnly.

.EXAMPLE
    .\run-qemu.ps1 -BuildOnly
    .\ports\doom\build.ps1
    .\run-qemu.ps1 -Headless -Add doom.elf,freedoom1.wad `
        -Run 'doom.elf -iwad /freedoom1.wad' -RunSeconds 60
#>
[CmdletBinding()]
param(
    [switch]$Regenerate,
    [string]$Out = ''
)

$ErrorActionPreference = 'Stop'

$Port = $PSScriptRoot
$Root = Split-Path -Parent (Split-Path -Parent $Port)
$Upstream = Join-Path $Port 'upstream'
$Combined = Join-Path $Port 'doom.plan'
$Tables = Join-Path $Port 'tables.plan'
$Glue = Join-Path $Port 'doom_platform.plan'
$Runtime = Join-Path $Root 'tools\c2plan_rt.plan'
$Planc = Join-Path $Root 'planc\build\planc.exe'

function Fail([string]$Text) {
    Write-Host ('build: ' + $Text) -ForegroundColor Red
    exit 1
}

if ($Out -eq '') { $Out = $env:PLANETOS_OUT }
if (-not $Out) { $Out = Join-Path $env:USERPROFILE 'msys64\tmp\planetos-qemu' }
if (-not (Test-Path (Join-Path $Out 'library'))) {
    Fail ('no SDK in ' + $Out + '; run .\run-qemu.ps1 -BuildOnly first (or set -Out)')
}
if (-not (Test-Path $Planc)) { Fail ('missing ' + $Planc + '; run .\planc\build.sh') }

if ($Regenerate) {
    # doom.plan is maintained by hand: c2vala's output needs structural port
    # fixes, so translating upstream/*.c again would discard them.
    Fail 'doom.plan is hand-maintained; translate upstream/*.c with c2vala and port the result manually'
}

Write-Host 'planc: compiling doom.elf...'
$elf = Join-Path $Out 'doom.elf'
# -O2 enables the register allocator and the bounds-check elimination; the port
# needs planc >= the fix that stops the -O2 backend from releasing returned arrays.
# planc writes warnings to stderr; under $ErrorActionPreference = 'Stop' that
# would become a terminating NativeCommandError, so only the exit code decides.
$plancExit = 0
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    & $Planc -O2 --target=planetos ('--library-dir=' + (Join-Path $Out 'library')) `
        --import-lib=cairo --import-lib=gdk $Runtime $Combined $Tables $Glue -o $elf
    $plancExit = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prev
}
if ($plancExit -ne 0 -or -not (Test-Path $elf)) { Fail 'planc failed' }

Write-Host ''
Write-Host ('Built ' + $elf)
Write-Host 'Run it (needs freedoom1.wad, see README.md):'
Write-Host '  .\run-qemu.ps1 -Headless -Add doom.elf,freedoom1.wad -Run ''doom.elf -iwad /freedoom1.wad'' -RunSeconds 60'
