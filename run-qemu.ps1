#Requires -Version 5.1
<#
.SYNOPSIS
    Builds PlanetOS and boots it in QEMU from PowerShell.

.DESCRIPTION
    Native PowerShell counterpart of run-qemu.sh: compiles the kernel, the
    userland and planc.elf with planc, builds the XFS boot image with
    tools/mkdisk.py and starts QEMU.

    Requires MSYS2 (UCRT64) with qemu, python and vala. The script finds MSYS2
    in $env:MSYS2_ROOT, C:\msys64, %USERPROFILE%\msys64 or %LOCALAPPDATA%\msys64,
    or wherever bash.exe is on PATH.

.PARAMETER Headless
    Serial-only mode: no QEMU window, the guest shell uses this terminal.

.PARAMETER Display
    Forces a QEMU window. Windows always has a display, so this is the default;
    the switch exists for parity with run-qemu.sh.

.PARAMETER NoBuild
    Skips compiling and reuses the artifacts in <msys64>\tmp\planetos-qemu.

.PARAMETER Rebuild
    Ignores incremental build stamps and forces recompilation of all targets.

.PARAMETER BuildOnly
    Compiles everything and stops before starting QEMU. Prints the build
    directory so tests/qemu.py can reuse the artifacts.

.PARAMETER Vga
    Plain std VGA instead of the virtio-gpu default.

.PARAMETER Virtio
    virtio-gpu-pci without OpenGL: 2D resources over the virtio queue, no virgl.

.PARAMETER Venus
    virtio-gpu-gl-pci with venus/blob/hostmem enabled. Needs a virglrenderer
    built with the render server; the MSYS2 one is not, so it falls back to a
    plain virgl context there.

.PARAMETER VirtioGl
    Alias of -Venus, kept for invocations written before virtio-gl became the
    default.

.PARAMETER Sdl
    Uses the SDL window instead of GTK. SDL handles the pointer grab differently
    on Windows, which decides whether a relative PS/2 mouse gets motion events
    at all.

.PARAMETER Serial
    With a window, sends the guest serial console (the interactive shell) to
    this terminal instead of <out>\serial.log, so a program can be typed while
    the framebuffer is visible. Without it a windowed run cannot be typed into.

.PARAMETER Audio
    Enables Intel HDA audio (-device ich9-intel-hda -device hda-duplex).

.PARAMETER NoUsb
    Disables the default xHCI USB controller + usb-kbd/usb-mouse devices.

.PARAMETER Add
    Extra files to place in the image, e.g. a port's binary and its data files.
    Each one lands in the image root under its own name. The image is written
    from scratch on every build, so these files are not remembered: a later run
    without -Add boots an image that no longer has them.

.PARAMETER Run
    Command typed at the guest shell once the machine is up, so a headless run
    can exercise a program end to end. Needs -Headless (the serial console is
    the only channel QEMU can type into) and stops after -RunSeconds.

.PARAMETER RunSeconds
    How long -Run is left running before QEMU is stopped. Defaults to 60.

.EXAMPLE
    .\run-qemu.ps1

.EXAMPLE
    .\run-qemu.ps1 -Headless

.EXAMPLE
    .\run-qemu.ps1 -Vga

.EXAMPLE
    .\run-qemu.ps1 -Virtio -NoBuild

.EXAMPLE
    # Window plus a typeable shell: start a program by hand and watch it.
    .\run-qemu.ps1 -Sdl -Serial -NoBuild

.EXAMPLE
    # Run a port on the real image: add its binary and data, then type the
    # command at the shell.
    .\run-qemu.ps1 -Headless -Add .\build\doom.elf,.\build\freedoom1.wad `
        -Run 'doom.elf -iwad /freedoom1.wad' -RunSeconds 60

.EXAMPLE
    # Boot the PWeb browser: build the port, then add pweb.elf and launch it
    # from the shell (a windowed run needs -Serial to type the command).
    .\run-qemu.ps1 -BuildOnly
    .\ports\pweb\build.ps1
    .\run-qemu.ps1 -Sdl -Serial -Add pweb.elf

.NOTES
    If PowerShell refuses to run the script, start it with:
        powershell -NoProfile -ExecutionPolicy Bypass -File .\run-qemu.ps1
#>
[CmdletBinding()]
param(
    [switch]$Headless,
    [switch]$Display,
    [switch]$NoBuild,
    [switch]$Rebuild,
    [switch]$BuildOnly,
    [switch]$Vga,
    [switch]$Virtio,
    [switch]$Venus,
    [switch]$VirtioGl,
    [switch]$Sdl,
    [switch]$Serial,
    [switch]$Whpx,
    [switch]$DebugMemory,
    [int]$Smp = 4,
    [ValidateSet('ide','nvme','ahci')][string]$Storage = 'ide',
    [switch]$Usb,
    [switch]$NoUsb,
    [switch]$Audio,
    [ValidateSet('virtio','e1000')][string]$Net = 'virtio',
    # Extra files to place in the image (a port's binary and its data files).
    [string[]]$Add = @(),
    # Command to type at the shell prompt once the guest is up (needs -Headless).
    [string]$Run = '',
    # How long to let -Run go before stopping QEMU, in seconds.
    [int]$RunSeconds = 60
)

$ErrorActionPreference = 'Stop'

# `powershell -File run-qemu.ps1 -Add a.elf,b.wad` passes one string, so split
# the list on commas before it is used.
$Add = @($Add | ForEach-Object { $_ -split ',' } | Where-Object { $_ -and $_.Trim() -ne '' })

$Root = $PSScriptRoot
if (-not $Root) {
    $Root = Split-Path -Parent $MyInvocation.MyCommand.Definition
}

function Write-Step([string]$Text) {
    Write-Host $Text -ForegroundColor Cyan
}

function Fail([string]$Text) {
    Write-Host ("run-qemu: " + $Text) -ForegroundColor Red
    exit 1
}

if ($NoBuild -and $Add.Count -gt 0) {
    # The image is only written during the build, so -Add cannot take effect.
    Fail '-Add needs the image rebuilt; drop -NoBuild'
}

. (Join-Path $Root 'tools\inc_build.ps1')
if ($Rebuild) {
    $script:ForceRebuild = $true
}

function To-QemuPath([string]$Path) {
    return $Path.Replace('\', '/')
}

# Windows path -> MSYS2 path (/c/Users/...). Building it here instead of
# shelling out to `cygpath` keeps PowerShell 5.1 native-argument quoting from
# eating the backslashes.
function To-MsysPath([string]$Path) {
    $p = $Path -replace '\\', '/'
    if ($p -match '^([A-Za-z]):(.*)$') {
        $p = '/' + $Matches[1].ToLower() + $Matches[2]
    }
    return $p
}

function Invoke-Bash([string]$Command) {
    # valac/gcc write warnings to stderr, and PowerShell 5.1 turns native
    # stderr into a terminating NativeCommandError under
    # $ErrorActionPreference = 'Stop'. Surface it as plain text and let the
    # exit code decide instead.
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $Bash -lc $Command 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) {
            Write-Host $_.Exception.Message
        } else {
            Write-Host $_
        }
    }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    return $code
}

# --- MSYS2 discovery -------------------------------------------------------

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
if (-not $Msys) {
    $bashCommand = Get-Command bash.exe -ErrorAction SilentlyContinue
    if ($bashCommand) {
        $binDir = Split-Path -Parent $bashCommand.Source
        $usrDir = Split-Path -Parent $binDir
        $Msys = Split-Path -Parent $usrDir
    }
}
if (-not $Msys) {
    Fail 'MSYS2 not found. Install it (https://www.msys2.org) or set $env:MSYS2_ROOT.'
}

$Bash = Join-Path $Msys 'usr\bin\bash.exe'
$UcrtBin = Join-Path $Msys 'ucrt64\bin'
$Python = Join-Path $UcrtBin 'python.exe'
$Qemu = Join-Path $UcrtBin 'qemu-system-x86_64.exe'

if (-not (Test-Path $Python)) {
    Fail ("missing " + $Python + " (pacman -S mingw-w64-ucrt-x86_64-python)")
}
if (-not (Test-Path $Qemu)) {
    Fail ("missing " + $Qemu + " (pacman -S mingw-w64-ucrt-x86_64-qemu)")
}

# planc.exe and QEMU need the UCRT64 DLLs on PATH.
$env:PATH = $UcrtBin + ';' + $env:PATH

# --- planc ----------------------------------------------------------------

$PlancFromEnv = $false
if ($env:PLANC) {
    $PlancFromEnv = $true
    $Planc = $env:PLANC
    if (-not (Test-Path $Planc) -and (Test-Path ($Planc + '.exe'))) {
        $Planc = $Planc + '.exe'
    }
} else {
    $Planc = Join-Path $Root 'planc\build\planc.exe'
    if (-not (Test-Path $Planc)) {
        $PlancNoExt = Join-Path $Root 'planc\build\planc'
        if (Test-Path $PlancNoExt) {
            $Planc = $PlancNoExt
        }
    }
}

if (-not $NoBuild) {
    if ($PlancFromEnv) {
        if (-not (Test-Path $Planc)) {
            Fail ('PLANC=' + $env:PLANC + ' is not found')
        }
    } else {
        # A stage-0 planc built before the last pull rejects the newest flags
        # ("unknown option: --nostdlib"), so rebuild it when its sources are newer and
        # a build is actually going to run.
        $NeedPlanc = -not (Test-Path $Planc)
        if (-not $NeedPlanc) {
            $plancTime = (Get-Item $Planc).LastWriteTime
            $newestSrc = Get-ChildItem -Path @(
                (Join-Path $Root 'planc\src\*.vala'),
                (Join-Path $Root 'planc\src\*.plan'),
                (Join-Path $Root 'planc\stage0\*.vala'),
                (Join-Path $Root 'tools\build-planc-host.sh'),
                (Join-Path $Root 'tools\plan2vala\*.vala')
            ) -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Select-Object -First 1
            if ($newestSrc -and $newestSrc.LastWriteTime -gt $plancTime) {
                $NeedPlanc = $true
            }
        }
        if ($NeedPlanc) {
            # tools/build-planc-host.sh is the MSYS2 UCRT64 valac path; planc/build.sh
            # needs the Linux Vala oracle and only works where that is installed.
            Write-Step 'Building the stage-0 planc with valac (tools/build-planc-host.sh)...'
            $rootUnix = To-MsysPath $Root
            $bootCode = Invoke-Bash ("cd '" + $rootUnix + "' && ./tools/build-planc-host.sh")
            if ($bootCode -ne 0) {
                $bootCode = Invoke-Bash ("cd '" + $rootUnix + "' && ./planc/build.sh")
            }
            if ($bootCode -ne 0) {
                Fail 'planc bootstrap failed (tools/build-planc-host.sh and planc/build.sh)'
            }
            if (Test-Path (Join-Path $Root 'planc\build\planc.exe')) {
                $Planc = Join-Path $Root 'planc\build\planc.exe'
            } elseif (Test-Path (Join-Path $Root 'planc\build\planc')) {
                $Planc = Join-Path $Root 'planc\build\planc'
            } else {
                Fail 'the planc bootstrap did not produce planc'
            }
        }
    }
}

$Out = if ($env:PLANETOS_OUT) { $env:PLANETOS_OUT } else { Join-Path $Msys 'tmp\planetos-qemu' }
New-Item -ItemType Directory -Force -Path $Out | Out-Null

$UserDir = Join-Path $Root 'user'
$StdDir = Join-Path $Root 'stdlib'
$SrcDir = Join-Path $Root 'planc\src'
$KernelDir = Join-Path $Root 'kernel'
$RtDir = Join-Path $Root 'planetrt'

function Out-Path([string]$Name) {
    return (Join-Path $Out $Name)
}

function Invoke-MakeSdkCached {
    $sdkOut = Out-Path 'c2plan_sdk.plan'
    $makeSdk = Join-Path $Root 'tools\make_sdk.py'
    $sig = 'make_sdk:' + $makeSdk
    $deps = @($makeSdk)
    $deps += @(Get-ChildItem -Path (Join-Path $StdDir '*.plan') -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    $deps += @(Get-ChildItem -Path (Join-Path $StdDir '*\*.plan') -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    if (Test-TargetStale -OutPath $sdkOut -Signature $sig -Dependencies $deps) {
        & $Python $makeSdk $sdkOut
        if ($LASTEXITCODE -ne 0) {
            Fail 'tools/make_sdk.py failed'
        }
        Write-TargetStamp -OutPath $sdkOut -Signature $sig
    }
}

# --- build ----------------------------------------------------------------

if (-not $NoBuild) {
    Write-Host ('Compiler: ' + $Planc)
    Write-Step 'Building PlanetOS kernel and userland...'

    $Opt = @('-O2')
    if ($env:PLANC_OPT) {
        $Opt = @($env:PLANC_OPT -split '\s+' | Where-Object { $_ -ne '' })
    }
    # Diagnostic build: the allocator never recycles a freed block, so a
    # stale reference panics instead of aliasing a new allocation.
    if ($DebugMemory) { $Opt += '--debug-memory' }

    $Jobs = if ($env:PLANC_JOBS) { [int]$env:PLANC_JOBS } else { [Math]::Max(1, [Environment]::ProcessorCount) }
    Initialize-PlancWave -MaxJobs $Jobs

    $PlanetSys = Join-Path $StdDir 'planet_sys.plan'
    $GlibSrcs = @(
        (Join-Path $StdDir 'glib\core.plan'),
        (Join-Path $StdDir 'glib\filestream.plan'),
        (Join-Path $StdDir 'glib\utils.plan'),
        (Join-Path $StdDir 'glib\test_option.plan'),
        (Join-Path $StdDir 'glib\math.plan'),
        (Join-Path $StdDir 'glib\process.plan'),
        (Join-Path $StdDir 'glib\keyfile.plan'),
        (Join-Path $StdDir 'glib\mainloop.plan'),
        (Join-Path $StdDir 'glib\regex.plan'),
        (Join-Path $StdDir 'glib\variant.plan'),
        (Join-Path $StdDir 'glib\time.plan'),
        (Join-Path $StdDir 'glib\thread.plan'),
        (Join-Path $StdDir 'glib\uuid.plan'),
        (Join-Path $StdDir 'glib\bit.plan'),
        (Join-Path $StdDir 'glib\memory.plan'),
        (Join-Path $StdDir 'glib\slice.plan'),
        (Join-Path $StdDir 'glib\atomic.plan'),
        (Join-Path $StdDir 'glib\bytes.plan'),
        (Join-Path $StdDir 'glib\codec.plan'),
        (Join-Path $StdDir 'glib\hashtable.plan'),
        (Join-Path $StdDir 'glib\queue.plan'),
        (Join-Path $StdDir 'glib\uri.plan'),
        (Join-Path $StdDir 'glib\bookmark.plan'),
        (Join-Path $StdDir 'glib\arena.plan'),
        (Join-Path $StdDir 'glib\simd.plan'),
        (Join-Path $StdDir 'glib\str_rt.plan'),
        (Join-Path $StdDir 'glib\float_rt.plan'),
        (Join-Path $StdDir 'glib\bigint.plan')
    )
    $GeeSrcs = @(
        (Join-Path $StdDir 'gee\base.plan'),
        (Join-Path $StdDir 'gee\lists.plan'),
        (Join-Path $StdDir 'gee\maps.plan'),
        (Join-Path $StdDir 'gee\queues.plan'),
        (Join-Path $StdDir 'gee\trees.plan')
    )
    $GioSrcs = @(
        (Join-Path $StdDir 'gio\types.plan'),
        (Join-Path $StdDir 'gio\streams.plan'),
        (Join-Path $StdDir 'gio\converter.plan'),
        (Join-Path $StdDir 'gio\file.plan'),
        (Join-Path $StdDir 'gio\models.plan'),
        (Join-Path $StdDir 'gio\planet.plan'),
        (Join-Path $StdDir 'gio\stack.plan'),
        (Join-Path $StdDir 'gio\net.plan'),
        (Join-Path $StdDir 'gio\tls.plan'),
        (Join-Path $StdDir 'gio\dns.plan'),
        (Join-Path $StdDir 'gio\subprocess.plan')
    )
    $CairoSrcs = @(
        (Join-Path $StdDir 'cairo\surface.plan'),
        (Join-Path $StdDir 'cairo\context.plan')
    )
    $GdkSrcs = @(
        (Join-Path (Join-Path $Root 'tools') 'c2plan_rt.plan'),
        (Join-Path $StdDir 'gdk\rgba.plan'),
        (Join-Path $StdDir 'gdk\event.plan'),
        (Join-Path $StdDir 'gdk\window.plan'),
        (Join-Path $StdDir 'gdk\clipboard.plan'),
        (Join-Path $StdDir 'gdk\display.plan'),
        (Join-Path $StdDir 'gdk\svg.plan'),
        (Join-Path $StdDir 'gdk\webp_vp8.plan'),
        (Join-Path $StdDir 'gdk\webp.plan'),
        (Join-Path $StdDir 'gdk\stb_image.plan')
    )
    $GskSrcs = @(
        (Join-Path $StdDir 'gsk\path.plan'),
        (Join-Path $StdDir 'gsk\types.plan'),
        (Join-Path $StdDir 'gsk\nodes.plan'),
        (Join-Path $StdDir 'gsk\renderer.plan')
    )
    $GtkSrcs = @(
        (Join-Path $StdDir 'gtk\style.plan'),
        (Join-Path $StdDir 'gtk\text.plan'),
        (Join-Path $StdDir 'gtk\widget.plan'),
        (Join-Path $StdDir 'gtk\widgets.plan'),
        (Join-Path $StdDir 'gtk\container.plan'),
        (Join-Path $StdDir 'gtk\scrolled.plan'),
        (Join-Path $StdDir 'gtk\listview.plan'),
        (Join-Path $StdDir 'gtk\image.plan'),
        (Join-Path $StdDir 'gtk\layout.plan'),
        (Join-Path $StdDir 'gtk\textview.plan'),
        (Join-Path $StdDir 'gtk\popup.plan'),
        (Join-Path $StdDir 'gtk\window.plan')
    )
    $SoupSrcs = @(
        (Join-Path $StdDir 'soup\status.plan'),
        (Join-Path $StdDir 'soup\headers.plan'),
        (Join-Path $StdDir 'soup\http1.plan'),
        (Join-Path $StdDir 'soup\h2.plan'),
        (Join-Path $StdDir 'soup\session.plan')
    )
    $GstSrcs = @(
        (Join-Path $StdDir 'gst\core.plan'),
        (Join-Path $StdDir 'gst\audio.plan'),
        (Join-Path $StdDir 'gst\dr_mp3.plan'),
        (Join-Path $StdDir 'gst\mp3dec.plan')
    )
    $PjsSrcs = @(
        (Join-Path $Root 'ports\pjs\value.plan'),
        (Join-Path $Root 'ports\pjs\atom.plan'),
        (Join-Path $Root 'ports\pjs\object.plan'),
        (Join-Path $Root 'ports\pjs\lexer.plan'),
        (Join-Path $Root 'ports\pjs\bytecode.plan'),
        (Join-Path $Root 'ports\pjs\vm.plan'),
        (Join-Path $Root 'ports\pjs\compiler.plan'),
        (Join-Path $Root 'ports\pjs\builtins.plan'),
        (Join-Path $Root 'ports\pjs\intl.plan'),
        (Join-Path $Root 'ports\pjs\es2026.plan'),
        (Join-Path $Root 'ports\pjs\web_api.plan'),
        (Join-Path $Root 'ports\pjs\node_ext.plan'),
        (Join-Path $Root 'ports\pjs\engine.plan')
    )
    $PwebSrcs = @(
        (Join-Path $Root 'ports\pweb\dom.plan'),
        (Join-Path $Root 'ports\pweb\css.plan'),
        (Join-Path $Root 'ports\pweb\layout.plan'),
        (Join-Path $Root 'ports\pweb\paint.plan'),
        (Join-Path $Root 'ports\pweb\web_view.plan')
    )
    $CompositorSrcs = @(
        (Join-Path $StdDir 'ecma48.plan'),
        (Join-Path $UserDir 'compositor\apps.plan'),
        (Join-Path $UserDir 'compositor\win.plan'),
        (Join-Path $UserDir 'compositor\wm.plan'),
        (Join-Path $UserDir 'compositor\main.plan')
    )
    $C2planDir = Join-Path $Root 'tools\c2plan'
    $C2planSrcs = @(
        (Join-Path $SrcDir 'buffer.plan'),
        (Join-Path $SrcDir 'host_planetos.plan'),
        (Join-Path $C2planDir 'ast.plan'),
        (Join-Path $C2planDir 'preproc.plan'),
        (Join-Path $C2planDir 'lexer.plan'),
        (Join-Path $C2planDir 'parser.plan'),
        (Join-Path $C2planDir 'ptr_analyzer.plan'),
        (Join-Path $C2planDir 'translator_models.plan'),
        (Join-Path $C2planDir 'translator.plan'),
        (Join-Path $C2planDir 'main.plan')
    )
    $PlancSrcs = @(
        (Join-Path $SrcDir 'buffer.plan'),
        (Join-Path $SrcDir 'host_planetos.plan'),
        (Join-Path $SrcDir 'ast.plan'),
        (Join-Path $SrcDir 'diag.plan'),
        (Join-Path $SrcDir 'preproc.plan'),
        (Join-Path $SrcDir 'lexer.plan'),
        (Join-Path $SrcDir 'parser.plan'),
        (Join-Path $SrcDir 'asm.plan'),
        (Join-Path $SrcDir 'emitter.plan'),
        (Join-Path $SrcDir 'elf.plan'),
        (Join-Path $SrcDir 'dwarf.plan'),
        (Join-Path $SrcDir 'spirv.plan'),
        (Join-Path $SrcDir 'opt.plan'),
        (Join-Path $SrcDir 'pe.plan'),
        (Join-Path $SrcDir 'elem_layout.plan'),
        (Join-Path $SrcDir 'effects.plan'),
        (Join-Path $SrcDir 'ir.plan'),
        (Join-Path $SrcDir 'puzzle_ra.plan'),
        (Join-Path $SrcDir 'codegen.plan'),
        (Join-Path $SrcDir 'main.plan')
    )
    $KernelSrcs = @(
        (Join-Path $RtDir 'boot_mb2.plan'),
        (Join-Path $RtDir 'serial.plan'),
        (Join-Path $StdDir 'glib\str_rt.plan'),
        (Join-Path $StdDir 'glib\float_rt.plan'),
        (Join-Path $StdDir 'glib\bit.plan'),
        (Join-Path $StdDir 'glib\simd.plan'),
        (Join-Path $StdDir 'glib\arena.plan'),
        (Join-Path $StdDir 'glib\hashtable.plan'),
        (Join-Path $StdDir 'glib\memory.plan'),
        (Join-Path $StdDir 'glib\atomic.plan'),
        (Join-Path $StdDir 'glib\slice.plan'),
        (Join-Path $KernelDir 'kernel_sys.plan'),
        (Join-Path $KernelDir 'layout.plan'),
        (Join-Path $KernelDir 'klog.plan'),
        (Join-Path $KernelDir 'cpu.plan'),
        (Join-Path $KernelDir 'vga.plan'),
        (Join-Path $KernelDir 'fb.plan'),
        (Join-Path $KernelDir 'pmm.plan'),
        (Join-Path $KernelDir 'vmm.plan'),
        (Join-Path $KernelDir 'acpi.plan'),
        (Join-Path $KernelDir 'pci.plan'),
        (Join-Path $KernelDir 'memmap.plan'),
        (Join-Path $KernelDir 'dmap.plan'),
        (Join-Path $KernelDir 'fbcon.plan'),
        (Join-Path $KernelDir 'console_font.plan'),
        (Join-Path $KernelDir 'virtio_gpu.plan'),
        (Join-Path $KernelDir 'virtio_blk.plan'),
        (Join-Path $KernelDir 'netdev.plan'),
        (Join-Path $KernelDir 'virtio_net.plan'),
        (Join-Path $KernelDir 'e1000.plan'),
        (Join-Path $KernelDir 'env.plan'),
        (Join-Path $KernelDir 'ramfs.plan'),
        (Join-Path $KernelDir 'keyboard.plan'),
        (Join-Path $KernelDir 'rtc.plan'),
        (Join-Path $KernelDir 'mouse.plan'),
        (Join-Path $KernelDir 'xhci.plan'),
        (Join-Path $KernelDir 'hda.plan'),
        (Join-Path $KernelDir 'blockdev.plan'),
        (Join-Path $KernelDir 'ata.plan'),
        (Join-Path $KernelDir 'nvme.plan'),
        (Join-Path $KernelDir 'ahci.plan'),
        (Join-Path $KernelDir 'xfs.plan'),
        (Join-Path $KernelDir 'vfs.plan'),
        (Join-Path $KernelDir 'syscall.plan'),
        (Join-Path $KernelDir 'elf_loader.plan'),
        (Join-Path $KernelDir 'sched.plan'),
        (Join-Path $KernelDir 'smp.plan'),
        (Join-Path $KernelDir 'main.plan')
    )

    $LibDir = Out-Path 'library'
    foreach ($pkg in @('glib','gee','gio','cairo','gdk','pango','spirv','venus','gsk','gtk','gobject','gmodule','unsafe','soup','gst','pjs','pweb')) {
        New-Item -ItemType Directory -Force -Path (Join-Path $LibDir $pkg) | Out-Null
    }
    $LibFlags = '--library-dir=' + $LibDir
    function Lib-Dlib([string]$Pkg) { return (Join-Path (Join-Path $LibDir $Pkg) ($Pkg + '.dlib')) }
    function Lib-Hlib([string]$Pkg) { return (Join-Path (Join-Path $LibDir $Pkg) ($Pkg + '.hlib')) }

    # Wave 1: glib root (always starts at 0x1800000)
    Invoke-PlancCached $Planc (@($Opt, '--target=planetos', '--nostdlib', '--format=dlib', '--image-base=0x1800000', $PlanetSys) + $GlibSrcs + @('-o', (Lib-Dlib 'glib')))

    $BuildDlibWaves = {
        $DlibBases = @{}
        $layoutLines = & $Python (Join-Path $Root 'tools\dlib_layout.py') plan $LibDir --ps1
        if ($LASTEXITCODE -ne 0) {
            Fail 'tools/dlib_layout.py plan failed'
        }
        foreach ($line in $layoutLines) {
            $kv = $line -split '=', 2
            if ($kv.Count -eq 2) { $DlibBases[$kv[0]] = $kv[1] }
        }

        # Wave 2: base libs + freestanding/glib-only binaries
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--format=dlib', "--image-base=$($DlibBases['unsafe'])", (Join-Path $StdDir 'planet_unsafe.plan'), '-o', (Lib-Dlib 'unsafe')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--format=dlib', "--image-base=$($DlibBases['gee'])") + $GeeSrcs + @('-o', (Lib-Dlib 'gee')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--format=dlib', "--image-base=$($DlibBases['cairo'])") + $CairoSrcs + @('-o', (Lib-Dlib 'cairo')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--format=dlib', "--image-base=$($DlibBases['spirv'])", (Join-Path $StdDir 'spirv_compat.plan'), '-o', (Lib-Dlib 'spirv')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--format=dlib', "--image-base=$($DlibBases['venus'])", (Join-Path $StdDir 'venus_compat.plan'), '-o', (Lib-Dlib 'venus')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--format=dlib', "--image-base=$($DlibBases['gobject'])", (Join-Path $StdDir 'gobject_compat.plan'), '-o', (Lib-Dlib 'gobject')))
        # In-guest compiles need the GLib declarations (c2plan_sdk.plan),
        # packed into one file because the guest shell line buffer is only 480 bytes.
        Invoke-MakeSdkCached
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', '--nostdlib', (Join-Path $UserDir 'init.plan'), '-o', (Out-Path 'init.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, (Join-Path $UserDir 'worker.plan'), '-o', (Out-Path 'worker.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, (Join-Path $UserDir 'banner.plan'), '-o', (Out-Path 'banner.elf')))
        # --format=dlib defaults to image base 0x1800000 (glib's); a dlib loaded at
        # runtime (GModule.open) must sit above the packed library window instead.
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', '--nostdlib', '--image-base=0x1C00000', (Join-Path $StdDir 'planet_math_kernels.plan'), (Join-Path $UserDir 'mathlib.plan'), '-o', (Out-Path 'mathlib.dlib')))
        Start-PlancWaveJob $Planc @('--target=spirv', (Join-Path $UserDir 'frag_planet.plan'), '-o', (Out-Path 'frag.spv'))
        Start-PlancWaveJob $Planc @('--target=spirv', (Join-Path $UserDir 'frag_pattern.plan'), '-o', (Out-Path 'frag_pattern.spv'))
        Start-PlancWaveJob $Planc @('--target=spirv', (Join-Path $UserDir 'quad_tex.plan'), '-o', (Out-Path 'quad_tex.spv'))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, (Join-Path $UserDir 'pluto.plan'), '-o', (Out-Path 'pluto.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, (Join-Path $UserDir 'jsmn_demo.plan'), (Join-Path (Join-Path $Root 'tools') 'c2plan_rt.plan'), '-o', (Out-Path 'jsmn_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags) + $C2planSrcs + @('-o', (Out-Path 'c2plan.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags) + $PlancSrcs + @('-o', (Out-Path 'planc.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '-D', 'KERNEL', '--strict-ownership', '--freestanding') + $KernelSrcs + @('-o', (Out-Path 'planet-kernel')))
        Wait-PlancWave

        # Wave 3: mid-tier libs + binaries using Wave 2 libs
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--format=dlib', "--image-base=$($DlibBases['gio'])") + $GioSrcs + @('-o', (Lib-Dlib 'gio')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--import-lib=cairo', '--format=dlib', "--image-base=$($DlibBases['gdk'])") + $GdkSrcs + @('-o', (Lib-Dlib 'gdk')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=cairo', '--format=dlib', "--image-base=$($DlibBases['pango'])", (Join-Path $StdDir 'schrift.plan'), (Join-Path $StdDir 'pango_compat.plan'), '-o', (Lib-Dlib 'pango')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--format=dlib', "--image-base=$($DlibBases['gmodule'])", (Join-Path $StdDir 'gmodule_compat.plan'), '-o', (Lib-Dlib 'gmodule')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gee', (Join-Path $UserDir 'wc.plan'), '-o', (Out-Path 'wc.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, (Join-Path $UserDir 'top.plan'), '-o', (Out-Path 'top.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, (Join-Path $UserDir 'colors.plan'), '-o', (Out-Path 'colors.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gobject', (Join-Path $UserDir 'gobject_demo.plan'), '-o', (Out-Path 'gobject_demo.elf')))
        # sys_demo carries the `system` case checks (handles, grants, rings, blk):
        # without this line the suite runs whatever stale binary the image had.
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', (Join-Path $UserDir 'sys_demo.plan'), '-o', (Out-Path 'sys_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gee', (Join-Path $UserDir 'shell.plan'), '-o', (Out-Path 'shell.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gee', (Join-Path $UserDir 'shell.plan'), '-o', (Out-Path 'vte_sh.elf')))
        Wait-PlancWave

        # Wave 4: gsk + binaries using Wave 3 libs
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--import-lib=cairo', '--import-lib=gdk', '--import-lib=spirv', '--import-lib=venus', '--format=dlib', "--image-base=$($DlibBases['gsk'])") + $GskSrcs + @('-o', (Lib-Dlib 'gsk')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gio', (Join-Path $UserDir 'gio_demo.plan'), '-o', (Out-Path 'gio_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gmodule', (Join-Path $UserDir 'gmodule_demo.plan'), '-o', (Out-Path 'gmodule_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--import-lib=gmodule', (Join-Path $UserDir 'plan_demo.plan'), '-o', (Out-Path 'plan_demo.b')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gio', (Join-Path $UserDir 'mainloop_demo.plan'), '-o', (Out-Path 'mainloop_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=cairo', '--import-lib=gdk', (Join-Path $UserDir 'cairo_demo.plan'), '-o', (Out-Path 'cairo_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--import-lib=spirv', '--import-lib=cairo', '--import-lib=gdk', (Join-Path $UserDir 'spv_demo.plan'), '-o', (Out-Path 'spv_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=cairo', '--import-lib=pango', (Join-Path $UserDir 'pango_demo.plan'), '-o', (Out-Path 'pango_demo.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gio', (Join-Path $UserDir 'mercury.plan'), '-o', (Out-Path 'mercury.elf')))
        Wait-PlancWave

        # Wave 5: gtk + soup + gst + vk_demo
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gio', '--import-lib=cairo', '--import-lib=gdk', '--import-lib=gsk', '--import-lib=pango', '--import-lib=spirv', '--import-lib=venus', '--format=dlib', "--image-base=$($DlibBases['gtk'])") + $GtkSrcs + @('-o', (Lib-Dlib 'gtk')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gio', '--format=dlib', "--image-base=$($DlibBases['soup'])") + $SoupSrcs + @('-o', (Lib-Dlib 'soup')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gio', '--format=dlib', "--image-base=$($DlibBases['gst'])") + $GstSrcs + @('-o', (Lib-Dlib 'gst')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=spirv', '--import-lib=venus', '--import-lib=cairo', '--import-lib=gdk', '--import-lib=gsk', (Join-Path $UserDir 'vk_demo.plan'), '-o', (Out-Path 'vk_demo.elf')))
        Wait-PlancWave

        # Wave 6: pjs + gtk apps
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gio', '--import-lib=soup', '--format=dlib', "--image-base=$($DlibBases['pjs'])") + $PjsSrcs + @('-o', (Lib-Dlib 'pjs')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', (Join-Path $UserDir 'curl.plan'), '-o', (Out-Path 'curl.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--import-lib=gio', '--import-lib=cairo', '--import-lib=gdk', '--import-lib=pango', '--import-lib=spirv', '--import-lib=venus', '--import-lib=gsk', '--import-lib=gtk') + $CompositorSrcs + @('-o', (Out-Path 'compositor.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gee', '--import-lib=gio', '--import-lib=spirv', '--import-lib=venus', '--import-lib=cairo', '--import-lib=gdk', '--import-lib=gsk', '--import-lib=pango', '--import-lib=gtk', (Join-Path $UserDir 'pcm4.plan'), '-o', (Out-Path 'pcm4.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gst', (Join-Path $UserDir 'mp3play.plan'), '-o', (Out-Path 'mp3play.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--import-lib=gee', '--import-lib=gio', '--import-lib=spirv', '--import-lib=venus', '--import-lib=cairo', '--import-lib=gdk', '--import-lib=gsk', '--import-lib=pango', '--import-lib=gtk', (Join-Path $UserDir 'saturn.plan'), '-o', (Out-Path 'saturn.elf')))
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=unsafe', '--import-lib=gee', '--import-lib=gio', '--import-lib=spirv', '--import-lib=venus', '--import-lib=cairo', '--import-lib=gdk', '--import-lib=gsk', '--import-lib=pango', '--import-lib=gtk', (Join-Path $UserDir 'gtk_demo.plan'), '-o', (Out-Path 'gtk_demo.elf')))
        Wait-PlancWave

        # Wave 7: pweb (depends on soup + pjs)
        Start-PlancWaveJob $Planc (@($Opt, '--target=planetos', $LibFlags, '--import-lib=gee', '--import-lib=gio', '--import-lib=soup', '--import-lib=cairo', '--import-lib=pango', '--import-lib=gdk', '--import-lib=pjs', '--format=dlib', "--image-base=$($DlibBases['pweb'])") + $PwebSrcs + @('-o', (Lib-Dlib 'pweb')))
        Wait-PlancWave
    }

    & $BuildDlibWaves
    & $Python (Join-Path $Root 'tools\dlib_layout.py') verify $LibDir
    if ($LASTEXITCODE -ne 0) {
        # A library that grew (e.g. gdk with svg/stb_image) can outgrow the
        # spans used for the first packing pass; rebuild once with measured sizes.
        Write-Step 'Re-packing .dlib image bases with measured sizes...'
        & $BuildDlibWaves
        & $Python (Join-Path $Root 'tools\dlib_layout.py') verify $LibDir
        if ($LASTEXITCODE -ne 0) { Fail 'dlib_layout verify failed' }
    }

    # Fails the build when the fixed low-memory window in kernel/layout.plan is
    # broken (overlapping regions, image reaching into it, asm literals drifted).
    & $Python (Join-Path $Root 'tools\check_layout.py') (Out-Path 'planet-kernel')
    if ($LASTEXITCODE -ne 0) {
        Fail 'the kernel image overlaps its fixed data structures (tools/check_layout.py)'
    }

    Write-Step 'Building the boot disk image...'
$addArgs = @()
foreach ($addFile in $Add) {
    $tried = @()
    $resolved = $null
    $candidates = @($addFile, (Join-Path $Root $addFile))
    # Ports are usually built into the artifact directory, so a bare name works.
    if (-not [System.IO.Path]::IsPathRooted($addFile)) { $candidates += (Out-Path $addFile) }
    foreach ($cand in $candidates) {
        $tried += $cand
        if (Test-Path $cand) { $resolved = (Resolve-Path $cand).Path; break }
    }
    if ($resolved -eq $null) {
        Fail ('-Add: file not found: ' + $addFile + ' (tried: ' + ($tried -join ', ') +
              '; pass an absolute path if it lives elsewhere)')
    }
    $addArgs += @('--add', ((Split-Path -Leaf $resolved) + '=' + $resolved))
}
    & $Python (Join-Path $Root 'tools\mkdisk.py') `
        (Out-Path 'disk.img') `
        (Out-Path 'init.elf') `
        (Out-Path 'shell.elf') `
        (Out-Path 'planc.elf') `
        (Out-Path 'banner.elf') `
        (Out-Path 'worker.elf') `
        (Out-Path 'wc.elf') `
        (Out-Path 'cairo_demo.elf') `
        (Out-Path 'frag.spv') `
        (Out-Path 'spv_demo.elf') `
        (Out-Path 'gio_demo.elf') `
        (Join-Path $Root 'planc\tests\valid\utf8.plan') `
        (Join-Path $Root 'planc\tests\valid\class_basic.plan') `
        (Out-Path 'gobject_demo.elf') `
        (Out-Path 'gmodule_demo.elf') `
        (Out-Path 'mainloop_demo.elf') `
        (Out-Path 'compositor.elf') `
        (Out-Path 'pango_demo.elf') `
        (Out-Path 'vk_demo.elf') `
        (Out-Path 'c2plan.elf') `
        (Join-Path $Root 'tools\c2plan_tests\cases\arith\main.c') `
        (Out-Path 'frag_pattern.spv') `
        (Join-Path $Root 'assets\Tahoma.ttf') `
        (Join-Path $Root 'assets\Consolas-Regular.ttf') `
        (Join-Path $Root 'cursor.svg') `
        (Out-Path 'pcm4.elf') `
        (Out-Path 'mathlib.dlib') `
        (Out-Path 'plan_demo.b') `
        (Out-Path 'vte_sh.elf') `
        (Out-Path 'pluto.elf') `
        (Out-Path 'saturn.elf') `
        (Out-Path 'jsmn_demo.elf') `
        (Out-Path 'c2plan_sdk.plan') `
        (Out-Path 'sys_demo.elf') `
        (Out-Path 'mercury.elf') `
        (Out-Path 'curl.elf') `
        (Join-Path $Root 'assets\winxp.jpg') `
        '--lib' (Lib-Dlib 'glib') '--lib' (Lib-Hlib 'glib') `
        '--lib' (Lib-Dlib 'gee') '--lib' (Lib-Hlib 'gee') `
        '--lib' (Lib-Dlib 'gio') '--lib' (Lib-Hlib 'gio') `
        '--lib' (Lib-Dlib 'cairo') '--lib' (Lib-Hlib 'cairo') `
        '--lib' (Lib-Dlib 'gdk') '--lib' (Lib-Hlib 'gdk') `
        '--lib' (Lib-Dlib 'pango') '--lib' (Lib-Hlib 'pango') `
        '--lib' (Lib-Dlib 'spirv') '--lib' (Lib-Hlib 'spirv') `
        '--lib' (Lib-Dlib 'venus') '--lib' (Lib-Hlib 'venus') `
        '--lib' (Lib-Dlib 'gsk') '--lib' (Lib-Hlib 'gsk') `
        '--lib' (Lib-Dlib 'gtk') '--lib' (Lib-Hlib 'gtk') `
        '--lib' (Lib-Dlib 'gobject') '--lib' (Lib-Hlib 'gobject') `
        '--lib' (Lib-Dlib 'gmodule') '--lib' (Lib-Hlib 'gmodule') `
        '--lib' (Lib-Dlib 'unsafe') '--lib' (Lib-Hlib 'unsafe') `
        '--lib' (Lib-Dlib 'soup') '--lib' (Lib-Hlib 'soup') `
        '--lib' (Lib-Dlib 'gst') '--lib' (Lib-Hlib 'gst') `
        '--lib' (Lib-Dlib 'pjs') '--lib' (Lib-Hlib 'pjs') `
        '--lib' (Lib-Dlib 'pweb') '--lib' (Lib-Hlib 'pweb') `
        '--add' ("quad_tex.spv=" + (Out-Path 'quad_tex.spv')) `
        '--add' ("top.elf=" + (Out-Path 'top.elf')) `
        '--add' ("colors.elf=" + (Out-Path 'colors.elf')) `
        '--add' ("gtk_demo.elf=" + (Out-Path 'gtk_demo.elf')) `
        '--add' ("mp3play.elf=" + (Out-Path 'mp3play.elf')) `
        @addArgs
    if ($LASTEXITCODE -ne 0) {
        Fail 'mkdisk.py failed'
    }

} else {
    Write-Host 'Skipping build (-NoBuild).'
}

$kernelPath = Out-Path 'planet-kernel'
$diskPath = Out-Path 'disk.img'
if (-not (Test-Path $kernelPath)) { Fail ('missing ' + $kernelPath + ' (run without -NoBuild)') }
if (-not (Test-Path $diskPath)) { Fail ('missing ' + $diskPath + ' (run without -NoBuild)') }

if ($BuildOnly) {
    Write-Host ('PLANETOS_OUT=' + $Out)
    Write-Host ('PLANETOS_QEMU=' + $Qemu)
    Write-Host 'Build complete (build-only).'
    exit 0
}

# --- QEMU -----------------------------------------------------------------

# Window by default (Windows always has a display); -Headless forces the
# serial-only mode, -Display is accepted for parity with run-qemu.sh.
if ($Headless -and $Display) {
    Fail 'use either -Headless or -Display, not both'
}

$gpuSwitches = @()
if ($Vga) { $gpuSwitches += '-Vga' }
if ($Virtio) { $gpuSwitches += '-Virtio' }
if ($Venus) { $gpuSwitches += '-Venus' }
if ($VirtioGl -and -not $Venus) { $gpuSwitches += '-VirtioGl' }
if ($gpuSwitches.Count -gt 1) {
    Fail ('use only one GPU mode, not ' + ($gpuSwitches -join ' + '))
}

# virtio-gpu with virgl is the default: the guest driver (kernel/virtio_gpu.plan)
# negotiates VIRGL and the compositor draws through it. blob=on exposes
# RESOURCE_BLOB so the Phase 3 context/blob path can be probed; it needs no
# hostmem for guest blobs. -Vga goes back to the plain BGA/VGA path, -Virtio
# keeps virtio-gpu without GL, and -Venus asks for venus plus hostmem, which
# needs a render-server virglrenderer.
$GpuMode = 'gl'
if ($Vga) { $GpuMode = 'std' }
elseif ($Virtio) { $GpuMode = 'virtio' }
elseif ($Venus -or $VirtioGl) { $GpuMode = 'venus' }

if ($GpuMode -eq 'venus') {
    # Every MSYS2 virglrenderer so far is built without the render server, so
    # venus cannot come up and QEMU leaves the guest on plain virgl. Say it here
    # instead of letting the failure look like a guest bug.
    Write-Host 'QEMU: -Venus needs a virglrenderer built with the render server; if QEMU reports "failed to initialize venus renderer", this host cannot do venus and the guest keeps plain virgl.'
}

if ($Headless -and ($GpuMode -eq 'gl' -or $GpuMode -eq 'venus')) {    # A GL device needs a GL-capable display backend, and QEMU on Windows has
    # none without a window: '-display egl-headless' boots but its scanouts
    # fail (VIRTIO_GPU_RESP_ERR_INVALID_PARAMETER), so headless stays on the
    # non-GL virtio-gpu where the serial console is all that matters.
    Write-Host 'QEMU: -Headless has no OpenGL backend here; using virtio-gpu-pci instead of virtio-gpu-gl-pci.'
    $GpuMode = 'virtio'
}

switch ($GpuMode) {
    'std'    { $vgaArgs = @('-vga', 'std') }
    'virtio' { $vgaArgs = @('-vga', 'none', '-device', 'virtio-gpu-pci') }
    'venus'  { $vgaArgs = @('-vga', 'none', '-device', 'virtio-gpu-gl-pci,venus=on,blob=on,hostmem=256M') }
    default  { $vgaArgs = @('-vga', 'none', '-device', 'virtio-gpu-gl-pci,blob=on') }
}

$displayArgs = @()
if ($Headless) {
    $displayArgs = @('-display', 'none')
} else {
    # grab-on-hover is a GTK-only sub-option: passing it to SDL makes QEMU refuse
    # to start ("Parameter 'grab-on-hover' is unexpected").
    $backend = if ($Sdl) { 'sdl' } else { 'gtk' }
    $grab = if ($Sdl) { '' } else { ',grab-on-hover=on' }
    if ($GpuMode -eq 'gl' -or $GpuMode -eq 'venus') {
        $displayArgs = @('-display', ($backend + ',gl=on' + $grab))
    } elseif ($GpuMode -eq 'virtio') {
        $displayArgs = @('-display', ($backend + $grab))
    } elseif ($Display) {
        # run-qemu.sh only spells the backend out for std VGA when --display
        # was asked for explicitly; otherwise QEMU picks its default.
        $displayArgs = @('-display', ($backend + $grab))
    }
}

# A virtio-gpu-gl device only exists on top of an OpenGL display backend: QEMU
# refuses to start without one ("The display backend does not have OpenGL
# support enabled"), and a GL device paired with a plain backend is how a run
# silently loses virgl. Keep device and display in sync and say so out loud.
$gpuLine = ($vgaArgs + $displayArgs) -join ' '
$dispLine = $displayArgs -join ' '
if ($gpuLine -match 'virtio-gpu-gl' -and $dispLine -notmatch 'gl=on') {
    Fail ('the GL device needs a gl=on display backend, got: ' + $gpuLine)
}
Write-Host ('GPU: ' + $GpuMode + ' [' + $gpuLine + ']')

$accelArgs = @()
if ($Whpx) {
    $accelArgs = @('-accel', 'whpx,kernel-irqchip=off')
}

$smpArgs = @()
if ($Smp -gt 1) {
    $smpArgs = @('-smp', "$Smp")
}

switch ($Storage) {
    'ide'  { $storageArgs = @('-drive', ('file=' + (To-QemuPath $diskPath) + ',format=raw,if=ide')) }
    'nvme' { $storageArgs = @('-drive', ('file=' + (To-QemuPath $diskPath) + ',format=raw,if=none,id=nvm'), '-device', 'nvme,serial=deadbeef,drive=nvm') }
    'ahci' { $storageArgs = @('-device', 'ahci,id=ahci', '-drive', ('file=' + (To-QemuPath $diskPath) + ',format=raw,if=none,id=sata0'), '-device', 'ide-hd,drive=sata0,bus=ahci.0') }
}

$usbArgs = @()
if ($Usb -or -not $NoUsb) {
    $usbArgs = @('-device', 'qemu-xhci,id=xhci', '-device', 'usb-kbd,bus=xhci.0', '-device', 'usb-mouse,bus=xhci.0')
}

$audioArgs = @()
if ($Audio) {
    $audioBackend = if ($Headless) { 'none' } else { 'dsound' }
    $audioArgs = @('-audiodev', ($audioBackend + ',id=snd0'), '-device', 'ich9-intel-hda', '-device', 'hda-duplex,audiodev=snd0')
}

$qemuArgs = $accelArgs + @(
    '-cpu', 'max'
) + $smpArgs + @(
    '-m', '1024M',
    '-kernel', (To-QemuPath $kernelPath)
) + $storageArgs + $usbArgs + $audioArgs + @(
    '-netdev', 'user,id=net0',
    '-device', ($(if ($Net -eq 'e1000') { 'e1000' } else { 'virtio-net-pci' }) + ',netdev=net0')
) + $vgaArgs + @(
    '-no-reboot',
    '-device', 'isa-debug-exit,iobase=0xf4,iosize=0x04'
) + $displayArgs

if ($Serial) {
    # Window plus a shell this terminal can type into: no monitor multiplexing,
    # so every keystroke goes to the guest.
    $qemuArgs += @('-serial', 'stdio')
} elseif ($Headless) {
    if ($Run -ne '') {
        # mon:stdio hands the keyboard to the monitor, so keep plain stdio to
        # type the command into the guest shell.
        $qemuArgs += @('-serial', 'stdio')
    } else {
        $qemuArgs += @('-serial', 'mon:stdio')
    }
} else {
    if ($Run -ne '') {
        Fail '-Run types into the serial console; use it with -Headless or -Serial'
    }
    $serialLog = Out-Path 'serial.log'
    $qemuArgs += @('-serial', ('file:' + (To-QemuPath $serialLog)))
    Write-Host ('Serial log: ' + $serialLog)
}

Write-Step "Booting PlanetOS in QEMU (type 'exit' in the guest shell to quit)..."

if ($Run -ne '') {
    # Headless smoke run: wait for the guest shell, type the command, and let it
    # run until QEMU exits (the guest's `exit`, or a timeout the caller sets).
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Qemu
    $psi.Arguments = (($qemuArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $qemuProc = [System.Diagnostics.Process]::Start($psi)
    Start-Sleep -Seconds 12
    # The guest line discipline drops characters typed in one burst, so pace
    # them like a terminal would.
    foreach ($ch in $Run.ToCharArray()) {
        $qemuProc.StandardInput.Write([string]$ch)
        $qemuProc.StandardInput.Flush()
        Start-Sleep -Milliseconds 25
    }
    $qemuProc.StandardInput.Write("`n")
    $qemuProc.StandardInput.Flush()
    Write-Host ('Typed into the guest shell: ' + $Run)
    if (-not $qemuProc.WaitForExit($RunSeconds * 1000)) {
        Write-Host ('Stopping QEMU after ' + $RunSeconds + 's (-RunSeconds)')
        $qemuProc.Kill()
        $qemuProc.WaitForExit(5000)
    }
    exit 0
}

& $Qemu @qemuArgs
exit $LASTEXITCODE
