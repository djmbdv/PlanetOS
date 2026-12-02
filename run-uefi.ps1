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

$Out = Join-Path $Root 'build'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Kernel = Join-Path $Out 'planet-kernel-limine'
$Planc = Join-Path $Root 'planc\build\planc.exe'
if (-not (Test-Path $Planc)) { throw "missing $Planc (build the toolchain first)" }
$Python = (Get-Command python -ErrorAction Stop).Source

if (-not $NoBuild) {
    $srcs = @(
        'planetrt\boot_limine.vala', 'planetrt\serial.vala',
        'kernel\layout.vala', 'kernel\klog.vala', 'kernel\cpu.vala', 'kernel\vga.vala',
        'kernel\fb.vala', 'kernel\pmm.vala', 'kernel\vmm.vala', 'kernel\acpi.vala', 'kernel\pci.vala', 'kernel\memmap.vala', 'kernel\dmap.vala', 'kernel\fbcon.vala',
        'kernel\limine.vala', 'kernel\console_font.vala', 'kernel\virtio_gpu.vala',
        'kernel\virtio_blk.vala', 'kernel\virtio_net.vala', 'kernel\env.vala',
        'kernel\ramfs.plan', 'kernel\keyboard.vala', 'kernel\rtc.vala', 'kernel\mouse.vala',
        'kernel\ata.vala', 'kernel\blockdev.vala', 'kernel\xfs.vala', 'kernel\vfs.plan', 'kernel\syscall.vala',
        'kernel\elf_loader.vala', 'kernel\sched.vala', 'kernel\main.vala'
    )
    Write-Host 'building the higher-half kernel (--boot=limine)...'
    & $Planc '-O2' '--freestanding' '--boot=limine' '--image-base=0xFFFFFFFF80000000' @srcs '-o' $Kernel
    if ($LASTEXITCODE -ne 0) { throw 'planc failed' }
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
# direct map, the memory map and the framebuffer; see planetrt/boot_limine.vala.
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
    $found = @(
        'C:\Users\Lenovo\qemu\qemu-system-x86_64.exe',
        'C:\Program Files\qemu\qemu-system-x86_64.exe'
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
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
