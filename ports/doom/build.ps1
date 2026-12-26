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

function Fail([string]$Text) {
    Write-Host ('build: ' + $Text) -ForegroundColor Red
    exit 1
}

# Discover MSYS2 root for the default artifact directory and UCRT64 DLLs.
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
if (-not (Test-Path $Planc)) {
    if ($PlancFromEnv) {
        Fail ("PLANC=$env:PLANC is not found")
    }
    Fail ('missing ' + $Planc + '; run .\planc\build.sh')
}
if (-not (Test-Path (Join-Path $Out 'library'))) {
    Fail ('no SDK in ' + $Out + '; run .\run-qemu.ps1 -BuildOnly first (or set -Out)')
}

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
        --import-lib=cairo --import-lib=gdk $Combined $Tables $Glue -o $elf 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) {
                Write-Host $_.Exception.Message
            } else {
                Write-Host $_
            }
        }
    $plancExit = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prev
}
if ($plancExit -ne 0 -or -not (Test-Path $elf)) { Fail 'planc failed' }

Write-Host ''
Write-Host ('Built ' + $elf)
Write-Host 'Run it (needs freedoom1.wad, see README.md):'
Write-Host '  .\run-qemu.ps1 -Headless -Add doom.elf,freedoom1.wad -Run ''doom.elf -iwad /freedoom1.wad'' -RunSeconds 60'
