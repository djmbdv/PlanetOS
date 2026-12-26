# Boots PlanetOS through Limine on UEFI (docs/10 §4, phase F0).
#
# This is the UEFI path: the kernel is linked in the higher half
# (--image-base=0xFFFFFFFF80000000, --boot=limine), copied into a FAT32 ESP
# together with the Limine loader, and started by OVMF. The Multiboot1 path
# (`qemu -kernel`) stays with run-qemu.ps1, so tests/qemu.py keeps working.
#
# usage:
#   .\run-uefi.ps1                      # build the kernel and boot
#   .\run-uefi.ps1 -NoBuild             # reuse build\planet-kernel-limine
#   .\run-uefi.ps1 -Cpu Nehalem         # exercise the x86-64-v3 refusal
#   .\run-uefi.ps1 -Mem 2048M
#
# The kernel source list below is the same set run-qemu.ps1 compiles; it is
# duplicated here because that script owns the Multiboot1 build and its option
# parsing. Keep both lists in step when a kernel file is added.
param(
    [switch]$NoBuild,
    [string]$Cpu = 'Haswell',
    [string]$Mem = '1024M',
    [int]$Seconds = 180,
    # Data disk built by run-qemu.ps1 (XFS root, shell.elf, demos). Without it the
    # kernel reaches kernel:ok and stops: there is nothing to run.
    [string]$Disk = '',
    # OVMF boots on both chipsets; pc is the one with the PIIX IDE controller the
    # ATA driver (and therefore XFS) needs, so -Disk runs want -Machine pc.
    [string]$Machine = 'q35'
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root

# Discover MSYS2 UCRT64 bin so planc.exe can load its DLLs from any PowerShell session.
$MsysCandidates = @()
if ($env:MSYS2_ROOT) { $MsysCandidates += $env:MSYS2_ROOT }
$MsysCandidates += 'C:\msys64'
if ($env:USERPROFILE) { $MsysCandidates += (Join-Path $env:USERPROFILE 'msys64') }
if ($env:LOCALAPPDATA) { $MsysCandidates += (Join-Path $env:LOCALAPPDATA 'msys64') }
$MsysUcrtBin = $null
foreach ($candidate in $MsysCandidates) {
    $ucrt = Join-Path $candidate 'ucrt64\bin'
    if ($candidate -and (Test-Path $ucrt)) {
        $MsysUcrtBin = $ucrt
        $env:PATH = $ucrt + ';' + $env:PATH
        break
    }
}

$Out = Join-Path $Root 'build'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Kernel = Join-Path $Out 'planet-kernel-limine'
if ($env:PLANC) {
    $Planc = $env:PLANC
    if (-not (Test-Path $Planc) -and (Test-Path ($Planc + '.exe'))) {
        $Planc = $Planc + '.exe'
    }
    if (-not (Test-Path $Planc)) { throw "PLANC=$env:PLANC not found" }
} else {
    $Planc = Join-Path $Root 'planc\build\planc.exe'
    if (-not (Test-Path $Planc)) {
        $PlancNoExt = Join-Path $Root 'planc\build\planc'
        if (Test-Path $PlancNoExt) { $Planc = $PlancNoExt }
    }
    if (-not (Test-Path $Planc)) { throw "missing $Planc (build the toolchain first)" }
}
$Python = (Get-Command python -ErrorAction Stop).Source

if (-not $NoBuild) {
    $srcs = @(
        'planetrt\boot_limine.plan',
        'planetrt\serial.plan',
        'stdlib\glib\str_rt.plan',
        'stdlib\glib\float_rt.plan',
        'stdlib\glib\bit.plan',
        'stdlib\glib\simd.plan',
        'stdlib\glib\arena.plan',
        'stdlib\glib\hashtable.plan',
        'stdlib\glib\memory.plan',
        'stdlib\glib\atomic.plan',
        'stdlib\glib\slice.plan',
        'kernel\kernel_sys.plan',
        'kernel\layout.plan',
        'kernel\klog.plan',
        'kernel\cpu.plan',
        'kernel\vga.plan',
        'kernel\fb.plan',
        'kernel\pmm.plan',
        'kernel\vmm.plan',
        'kernel\acpi.plan',
        'kernel\pci.plan',
        'kernel\memmap.plan',
        'kernel\dmap.plan',
        'kernel\fbcon.plan',
        'kernel\limine.plan',
        'kernel\console_font.plan',
        'kernel\virtio_gpu.plan',
        'kernel\virtio_blk.plan',
        'kernel\netdev.plan',
        'kernel\virtio_net.plan',
        'kernel\e1000.plan',
        'kernel\env.plan',
        'kernel\ramfs.plan',
        'kernel\keyboard.plan',
        'kernel\rtc.plan',
        'kernel\mouse.plan',
        'kernel\xhci.plan',
        'kernel\hda.plan',
        'kernel\blockdev.plan',
        'kernel\ata.plan',
        'kernel\nvme.plan',
        'kernel\ahci.plan',
        'kernel\xfs.plan',
        'kernel\vfs.plan',
        'kernel\syscall.plan',
        'kernel\elf_loader.plan',
        'kernel\sched.plan',
        'kernel\smp.plan',
        'kernel\main.plan'
    )
    Write-Host 'building the higher-half kernel (--boot=limine)...'
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $Planc '-O2' '-D' 'KERNEL' '--strict-ownership' '--freestanding' '--boot=limine' '--image-base=0xFFFFFFFF80000000' @srcs '-o' $Kernel 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) {
                Write-Host $_.Exception.Message
            } else {
                Write-Host $_
            }
        }
        $plancCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($plancCode -ne 0) { throw 'planc failed' }
}
if (-not (Test-Path $Kernel)) { throw "missing $Kernel (run without -NoBuild)" }

& (Join-Path $Root 'tools\get-limine.ps1') | Out-Host
$Limine = Join-Path $Root 'build\limine'

# ESP tree: the firmware looks for \EFI\BOOT\BOOTX64.EFI, Limine reads
# \limine.conf from the same volume, and the kernel is a plain file next to it.
$Esp = Join-Path $Out 'esp'
New-Item -ItemType Directory -Force -Path (Join-Path $Esp 'EFI\BOOT') | Out-Null
Copy-Item (Join-Path $Limine 'BOOTX64.EFI') (Join-Path $Esp 'EFI\BOOT\BOOTX64.EFI') -Force
Copy-Item $Kernel (Join-Path $Esp 'PLKERNEL.SYS') -Force
$conf = @'
# PlanetOS through Limine (protocol base revision 3). The kernel requests the
# direct map, the memory map and the framebuffer; see planetrt/boot_limine.plan.
timeout: 0
/PlanetOS
    protocol: limine
    path: boot():/PLKERNEL.SYS
'@
[IO.File]::WriteAllText((Join-Path $Esp 'limine.conf'), ($conf -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
$espImg = Join-Path $Out 'esp.img'
& $Python (Join-Path $Root 'tools\mkfat32.py') $espImg '--size-mb' '64' '--label' 'PLANETOS' `
    '--add' ("EFI/BOOT/BOOTX64.EFI=" + (Join-Path $Esp 'EFI\BOOT\BOOTX64.EFI')) `
    '--add' ("limine.conf=" + (Join-Path $Esp 'limine.conf')) `
    '--add' ("PLKERNEL.SYS=" + (Join-Path $Esp 'PLKERNEL.SYS'))
if ($LASTEXITCODE -ne 0) { throw 'mkfat32.py failed' }

$Qemu = Join-Path $Root 'qemu\qemu-system-x86_64.exe'
if (-not (Test-Path $Qemu)) {
    $qemuCandidates = @()
    if ($MsysUcrtBin) { $qemuCandidates += (Join-Path $MsysUcrtBin 'qemu-system-x86_64.exe') }
    $qemuCandidates += @(
        'C:\Users\Lenovo\qemu\qemu-system-x86_64.exe',
        'C:\Program Files\qemu\qemu-system-x86_64.exe'
    )
    $found = $qemuCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $found) {
        $cmd = Get-Command qemu-system-x86_64 -ErrorAction SilentlyContinue
        if ($cmd) { $found = $cmd.Source }
    }
    if (-not $found) { throw 'qemu-system-x86_64 not found' }
    $Qemu = $found
}
$share = Join-Path (Split-Path -Parent $Qemu) 'share'
$code = Join-Path $share 'edk2-x86_64-code.fd'
if (-not (Test-Path $code)) { throw "missing OVMF firmware: $code" }

$vars = Join-Path $Out 'ovmf-vars.fd'
$fs = [IO.File]::Create($vars); $fs.SetLength(540672); $fs.Close()
$serial = Join-Path $Out 'uefi-serial.log'
Remove-Item $serial -Force -ErrorAction SilentlyContinue

function To-Q([string]$p) { return ($p -replace '\\', '/') }
$qemuArgs = @(
    '-M', ($Machine + ',accel=tcg'),
    '-cpu', $Cpu,
    '-m', $Mem,
    '-drive', ('if=pflash,format=raw,readonly=on,file=' + (To-Q $code)),
    '-drive', ('if=pflash,format=raw,file=' + (To-Q $vars)),
    '-drive', ('file=' + (To-Q $espImg) + ',format=raw,if=none,id=esp'),
    '-device', 'virtio-blk-pci,drive=esp',
    '-display', 'none',
    '-serial', ('file:' + (To-Q $serial)),
    '-no-reboot',
    '-device', 'isa-debug-exit,iobase=0xf4,iosize=0x04'
)
if ($Disk -ne '') {
    if (-not (Test-Path $Disk)) { throw ('missing disk image: ' + $Disk) }
    $qemuArgs += @('-drive', ('file=' + (To-Q (Resolve-Path $Disk).Path) + ',format=raw,if=ide,file.locking=off'))
    Write-Host ('data disk: ' + $Disk)
}
Write-Host ('booting through UEFI: ' + $Cpu + ' ' + $Mem + ' (serial: ' + $serial + ')')
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $Qemu
$psi.Arguments = ($qemuArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
$psi.UseShellExecute = $false
$proc = [System.Diagnostics.Process]::Start($psi)
if (-not $proc.WaitForExit($Seconds * 1000)) {
    $proc.Kill()
    Write-Host ("stopped after ${Seconds}s")
} else {
    Write-Host ('qemu exit ' + $proc.ExitCode + ' (1 = guest exited with code 0)')
}
Get-Content $serial -ErrorAction SilentlyContinue
