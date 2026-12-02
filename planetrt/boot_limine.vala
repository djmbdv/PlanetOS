// Limine boot entry for PlanetOS (protocol base revision 3, docs/10 §4).
//
// The firmware enters `_start` in 64-bit long mode, paging on, the kernel
// already mapped in the higher half and a valid stack in place. There is no
// 32-bit trampoline and no Multiboot1 header in this mode: the requests below
// are what tells the bootloader what we need.
//
// The request block lives in `.data` on purpose. Limine fills the `response`
// field of every request it recognises, and the base revision tag gets its
// second and third words rewritten, so the bytes have to be writable; `.text`
// is mapped read-only and executing.
//
// Request layout (limine.h): uint64 id[4]; uint64 revision; void* response.
// The common magic is the first two words of every id.

namespace Planet.Rt {

    [AsmBody(@"
        .data
        .align 8
    limine_base_revision:
        .quad 0xf9562b2d5c95a6c8
        .quad 0x6a7b384944536bdc
        .quad 3
    limine_hhdm_request:
        .quad 0xc7b1dd30df4c8b88
        .quad 0x0a82e883a194f07b
        .quad 0x48dcf1cb8ad2b852
        .quad 0x63984e959a98244b
        .quad 0
        .quad 0
    limine_memmap_request:
        .quad 0xc7b1dd30df4c8b88
        .quad 0x0a82e883a194f07b
        .quad 0x67cf3d9d378a806f
        .quad 0xe304acdfc50c3c62
        .quad 0
        .quad 0
    limine_framebuffer_request:
        .quad 0xc7b1dd30df4c8b88
        .quad 0x0a82e883a194f07b
        .quad 0x9d5827dcd881dd75
        .quad 0xa3148604f6fab11b
        .quad 0
        .quad 0
    limine_rsdp_request:
        .quad 0xc7b1dd30df4c8b88
        .quad 0x0a82e883a194f07b
        .quad 0xc5e77b6b397e7b43
        .quad 0x27637845accdcf3c
        .quad 0
        .quad 0
    limine_module_request:
        .quad 0xc7b1dd30df4c8b88
        .quad 0x0a82e883a194f07b
        .quad 0x3e7e279702be32af
        .quad 0xca1c4f3bd1280cee
        .quad 0
        .quad 0

        .text
    _start:
        cli
        # Base revision 3 supported? Limine writes 0 into the third word when
        # it is, and the loaded revision into the second.
        lea limine_base_revision(%rip), %rax
        cmpq $0, 16(%rax)
        jne _limine_bad_revision
        # rdi = hhdm, rsi = memmap, rdx = framebuffer, rcx = RSDP, r8 = modules
        lea limine_hhdm_request(%rip), %rax
        mov 40(%rax), %rdi
        lea limine_memmap_request(%rip), %rax
        mov 40(%rax), %rsi
        lea limine_framebuffer_request(%rip), %rax
        mov 40(%rax), %rdx
        lea limine_rsdp_request(%rip), %rax
        mov 40(%rax), %rcx
        lea limine_module_request(%rip), %rax
        mov 40(%rax), %r8
        call limine_boot
        call main
        cli
    _limine_halt:
        hlt
        jmp _limine_halt
    _limine_bad_revision:
        call limine_bad_revision
        jmp _limine_halt
    ")]
    public extern void _start ();
}
