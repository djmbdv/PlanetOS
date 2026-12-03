// Pure-Vala Cairo Context and SSE2 pixel primitives.
using Planet;

namespace Cairo {

    [AsmBody(@"
        # __c_fill32(addr in rdi, val in rsi, count in rdx)
        # Fills 'count' 32-bit ARGB pixels using AVX2 (32B/iter) + 4B tail
        mov %rdx, %rcx
        test %rcx, %rcx
        jle _cf_done
        mov %esi, %eax
        cmp $8, %rcx
        jb _cf_loop
        .byte 0xc5, 0xf9, 0x6e, 0xc6
        .byte 0xc4, 0xe2, 0x7d, 0x58, 0xc0
    _cf_avx:
        cmp $8, %rcx
        jb _cf_tail_vzu
        .byte 0xc5, 0xfe, 0x7f, 0x07
        add $32, %rdi
        sub $8, %rcx
        jmp _cf_avx
    _cf_tail_vzu:
        .byte 0xc5, 0xf8, 0x77
    _cf_loop:
        test %rcx, %rcx
        jz _cf_done
        mov %eax, (%rdi)
        add $4, %rdi
        dec %rcx
        jnz _cf_loop
    _cf_done:
        ret
    ")]
    private extern void __c_fill32 (int addr, int val, int count);

    [AsmBody(@"
        # __c_blit32(dst in rdi, src in rsi, count in rdx)
        # Copies 'count' 32-bit ARGB pixels using AVX2 (32B/iter) + 4B tail
        mov %rdx, %rcx
        test %rcx, %rcx
        jz _cb_done
    _cb_avx:
        cmp $8, %rcx
        jb _cb_tail_vzu
        .byte 0xc5, 0xfe, 0x6f, 0x06
        .byte 0xc5, 0xfe, 0x7f, 0x07
        add $32, %rsi
        add $32, %rdi
        sub $8, %rcx
        jmp _cb_avx
    _cb_tail_vzu:
        .byte 0xc5, 0xf8, 0x77
    _cb_loop:
        test %rcx, %rcx
        jz _cb_done
        mov (%rsi), %eax
        mov %eax, (%rdi)
        add $4, %rsi
        add $4, %rdi
        dec %rcx
        jnz _cb_loop
    _cb_done:
        ret
    ")]
    private extern void __c_blit32 (int dst, int src, int count);

    [AsmBody(@"
        # __c_blend_fill32(addr in rdi, col_argb in esi, count in rdx)
        # Alpha-blends 'count' pixels with constant col_argb = (a<<24)|(r<<16)|(g<<8)|b
        mov %rdx, %rcx
        test %rcx, %rcx
        jle _bf_done
        mov %esi, %eax
        shr $24, %eax
        test %eax, %eax
        jz _bf_done
        cmp $255, %eax
        jb _bf_setup
        call __c_fill32
        ret
    _bf_setup:
        # xmm7 = 0
        .byte 0x66, 0x0f, 0xef, 0xff
        # xmm4 = [b, g, r, a, b, g, r, a] 16-bit
        mov %esi, %eax
        .byte 0x66, 0x0f, 0x6e, 0xe0
        .byte 0x66, 0x0f, 0x70, 0xe4, 0x00
        .byte 0x66, 0x0f, 0x60, 0xe7
        # r8d = a, r9d = 255 - a
        mov %esi, %r8d
        shr $24, %r8d
        mov $255, %r9d
        sub %r8d, %r9d
        # xmm3 = [a x 8]
        mov %r8d, %eax
        shl $16, %eax
        or %r8d, %eax
        .byte 0x66, 0x0f, 0x6e, 0xd8
        .byte 0x66, 0x0f, 0x70, 0xdb, 0x00
        # xmm4 = src * a + 128
        .byte 0x66, 0x0f, 0xd5, 0xe3
        mov $0x00800080, %eax
        .byte 0x66, 0x0f, 0x6e, 0xd8
        .byte 0x66, 0x0f, 0x70, 0xdb, 0x00
        .byte 0x66, 0x0f, 0xfd, 0xe3
        # xmm5 = [ia x 8]
        mov %r9d, %eax
        shl $16, %eax
        or %r9d, %eax
        .byte 0x66, 0x0f, 0x6e, 0xe8
        .byte 0x66, 0x0f, 0x70, 0xed, 0x00
        # xmm6 = [0xFF000000 x 4]
        mov $0xFF000000, %eax
        .byte 0x66, 0x0f, 0x6e, 0xf0
        .byte 0x66, 0x0f, 0x70, 0xf6, 0x00
    _bf_simd:
        cmp $4, %rcx
        jb _bf_tail
        .byte 0xf3, 0x0f, 0x6f, 0x07
        .byte 0x66, 0x0f, 0x6f, 0xc8
        .byte 0x66, 0x0f, 0x60, 0xc7
        .byte 0x66, 0x0f, 0x68, 0xcf
        .byte 0x66, 0x0f, 0xd5, 0xc5
        .byte 0x66, 0x0f, 0xd5, 0xcd
        .byte 0x66, 0x0f, 0xfd, 0xc4
        .byte 0x66, 0x0f, 0xfd, 0xcc
        .byte 0x66, 0x0f, 0x6f, 0xd0
        .byte 0x66, 0x0f, 0x71, 0xd2, 0x08
        .byte 0x66, 0x0f, 0xfd, 0xc2
        .byte 0x66, 0x0f, 0x71, 0xd0, 0x08
        .byte 0x66, 0x0f, 0x6f, 0xd1
        .byte 0x66, 0x0f, 0x71, 0xd2, 0x08
        .byte 0x66, 0x0f, 0xfd, 0xca
        .byte 0x66, 0x0f, 0x71, 0xd1, 0x08
        .byte 0x66, 0x0f, 0x67, 0xc1
        .byte 0x66, 0x0f, 0xeb, 0xc6
        .byte 0xf3, 0x0f, 0x7f, 0x07
        add $16, %rdi
        sub $4, %rcx
        jmp _bf_simd
    _bf_tail:
        test %rcx, %rcx
        jz _bf_done
        mov (%rdi), %r10d
        # B
        mov %esi, %eax
        and $0xFF, %eax
        imul %r8d, %eax
        mov %r10d, %r11d
        and $0xFF, %r11d
        imul %r9d, %r11d
        add %r11d, %eax
        add $128, %eax
        mov %eax, %r11d
        shl $8, %r11d
        add %r11d, %eax
        shr $16, %eax
        mov %eax, %edx
        # G
        mov %esi, %eax
        shr $8, %eax
        and $0xFF, %eax
        imul %r8d, %eax
        mov %r10d, %r11d
        shr $8, %r11d
        and $0xFF, %r11d
        imul %r9d, %r11d
        add %r11d, %eax
        add $128, %eax
        mov %eax, %r11d
        shl $8, %r11d
        add %r11d, %eax
        shr $16, %eax
        shl $8, %eax
        or %eax, %edx
        # R
        mov %esi, %eax
        shr $16, %eax
        and $0xFF, %eax
        imul %r8d, %eax
        mov %r10d, %r11d
        shr $16, %r11d
        and $0xFF, %r11d
        imul %r9d, %r11d
        add %r11d, %eax
        add $128, %eax
        mov %eax, %r11d
        shl $8, %r11d
        add %r11d, %eax
        shr $16, %eax
        shl $16, %eax
        or %eax, %edx
        or $0xFF000000, %edx
        mov %edx, (%rdi)
        add $4, %rdi
        dec %rcx
        jmp _bf_tail
    _bf_done:
        ret
    ")]
    private extern void __c_blend_fill32 (int addr, int col_argb, int count);

    [AsmBody(@"
        # __c_blend_bgra_row(dst in rdi, src in rsi, count in rdx, alpha_scale in rcx)
        # Blends 'count' BGRA pixels from src onto dst, scaling src alpha by alpha_scale (0..255).
        test %rdx, %rdx
        jle _bbr_done
        push %rbx
        push %r12
        mov %rdx, %r12
    _bbr_loop:
        mov (%rsi), %r8d
        mov %r8d, %r9d
        shr $24, %r9d
        test %r9d, %r9d
        jz _bbr_next
        cmp $255, %ecx
        jae _bbr_alpha_ok
        imul %ecx, %r9d
        add $128, %r9d
        mov %r9d, %eax
        shl $8, %eax
        add %eax, %r9d
        shr $16, %r9d
        test %r9d, %r9d
        jz _bbr_next
    _bbr_alpha_ok:
        cmp $255, %r9d
        jb _bbr_blend
        or $0xFF000000, %r8d
        mov %r8d, (%rdi)
        jmp _bbr_next
    _bbr_blend:
        mov $255, %r10d
        sub %r9d, %r10d
        mov (%rdi), %r11d
        # B
        mov %r8d, %eax
        and $0xFF, %eax
        imul %r9d, %eax
        mov %r11d, %ebx
        and $0xFF, %ebx
        imul %r10d, %ebx
        add %ebx, %eax
        add $128, %eax
        mov %eax, %ebx
        shl $8, %ebx
        add %ebx, %eax
        shr $16, %eax
        mov %eax, %edx
        # G
        mov %r8d, %eax
        shr $8, %eax
        and $0xFF, %eax
        imul %r9d, %eax
        mov %r11d, %ebx
        shr $8, %ebx
        and $0xFF, %ebx
        imul %r10d, %ebx
        add %ebx, %eax
        add $128, %eax
        mov %eax, %ebx
        shl $8, %ebx
        add %ebx, %eax
        shr $16, %eax
        shl $8, %eax
        or %eax, %edx
        # R
        mov %r8d, %eax
        shr $16, %eax
        and $0xFF, %eax
        imul %r9d, %eax
        mov %r11d, %ebx
        shr $16, %ebx
        and $0xFF, %ebx
        imul %r10d, %ebx
        add %ebx, %eax
        add $128, %eax
        mov %eax, %ebx
        shl $8, %ebx
        add %ebx, %eax
        shr $16, %eax
        shl $16, %eax
        or %eax, %edx
        or $0xFF000000, %edx
        mov %edx, (%rdi)
    _bbr_next:
        add $4, %rsi
        add $4, %rdi
        dec %r12
        jnz _bbr_loop
        pop %r12
        pop %rbx
    _bbr_done:
        ret
    ")]
    private extern void __c_blend_bgra_row (int dst, int src, int count, int alpha_scale);

    [AsmBody(@"
        # __c_downsample2x2(dst in rdi, src0 in rsi, src1 in rdx, count in rcx)
        # Averages 2x2 pixel blocks using SSE2 pavgb (2 output pixels per iter).
        test %rcx, %rcx
        jle _ds_done
    _ds_simd2:
        cmp $2, %rcx
        jb _ds_tail
        .byte 0xf3, 0x0f, 0x6f, 0x06
        .byte 0xf3, 0x0f, 0x6f, 0x0a
        .byte 0x66, 0x0f, 0xe0, 0xc1
        .byte 0x66, 0x0f, 0x6f, 0xd0
        .byte 0x66, 0x0f, 0x73, 0xda, 0x04
        .byte 0x66, 0x0f, 0xe0, 0xc2
        .byte 0x66, 0x0f, 0x70, 0xc0, 0x88
        .byte 0x66, 0x0f, 0xd6, 0x07
        add $16, %rsi
        add $16, %rdx
        add $8, %rdi
        sub $2, %rcx
        jmp _ds_simd2
    _ds_tail:
        test %rcx, %rcx
        jz _ds_done
        .byte 0xf3, 0x0f, 0x7e, 0x06
        .byte 0xf3, 0x0f, 0x7e, 0x0a
        .byte 0x66, 0x0f, 0xe0, 0xc1
        .byte 0x66, 0x0f, 0x6f, 0xd0
        .byte 0x66, 0x0f, 0x73, 0xda, 0x04
        .byte 0x66, 0x0f, 0xe0, 0xc2
        .byte 0x66, 0x0f, 0x7e, 0xc0
        mov %eax, (%rdi)
    _ds_done:
        ret
    ")]
    private extern void __c_downsample2x2 (int dst, int src0, int src1, int count);

        // Writes one 32-bit ARGB pixel at 'addr'
    [AsmBody(@"
        # __c_poke32(addr in rdi, val in esi)
        movl %esi, (%rdi)
        ret
    ")]
    private extern void __c_poke32 (int addr, int val);

        // Reads one 32-bit ARGB pixel from 'addr'
    [AsmBody(@"
        # __c_peek32(addr in rdi) -> eax
        movl (%rdi), %eax
        ret
    ")]
    private extern int __c_peek32 (int addr);

        // Data pointer of a uint8[]
        private static int __c_arr_data (uint8[] a) {
            return Sys.byte_arr_addr (a);
        }

    [AsmBody(@"
        # __c_blend_mask_rect(dst in rdi, mask in rsi, span in rdx, rows in rcx,
        #                     strides in r8, col_sa in r9)
        # strides = (dst_stride_bytes << 32) | (mw & 0xFFFFFFFF)
        # col_sa  = (sa << 24) | (sr << 16) | (sg << 8) | sb
        push %rbx
        push %r12
        push %r13
        push %r14
        push %r15

        mov %r8d, %r11d
        shr $32, %r8

        # xmm15 = 0
        .byte 0x66, 0x45, 0x0f, 0xef, 0xff
        # xmm14 = [128 x 8]
        mov $0x00800080, %eax
        .byte 0x66, 0x44, 0x0f, 0x6e, 0xf0
        .byte 0x66, 0x45, 0x0f, 0x70, 0xf6, 0x00
        # xmm13 = [0xFF000000 x 4]
        mov $0xFF000000, %eax
        .byte 0x66, 0x44, 0x0f, 0x6e, 0xe8
        .byte 0x66, 0x45, 0x0f, 0x70, 0xed, 0x00
        # xmm12 = [255 x 8]
        mov $0x00FF00FF, %eax
        .byte 0x66, 0x44, 0x0f, 0x6e, 0xe0
        .byte 0x66, 0x45, 0x0f, 0x70, 0xe4, 0x00
        # xmm11 = [sa x 8]
        mov %r9d, %eax
        shr $24, %eax
        mov %eax, %r10d
        shl $16, %r10d
        or %r10d, %eax
        .byte 0x66, 0x44, 0x0f, 0x6e, 0xd8
        .byte 0x66, 0x45, 0x0f, 0x70, 0xdb, 0x00
        # xmm10 = src_16 [sb, sg, sr, 255, sb, sg, sr, 255]
        mov %r9d, %eax
        or $0xFF000000, %eax
        .byte 0x66, 0x44, 0x0f, 0x6e, 0xd0
        .byte 0x66, 0x45, 0x0f, 0x70, 0xd2, 0x00
        .byte 0x66, 0x45, 0x0f, 0x60, 0xd7
        # xmm9 = opaque_col x 4
        .byte 0x66, 0x44, 0x0f, 0x6e, 0xc8
        .byte 0x66, 0x45, 0x0f, 0x70, 0xc9, 0x00

    _bm_row:
        test %rcx, %rcx
        jz _bm_done
        mov %rdi, %rbx
        mov %rsi, %r12
        mov %rdx, %r10

    _bm_col4:
        cmp $4, %r10
        jb _bm_tail
        .byte 0x66, 0x41, 0x0f, 0x6e, 0x04, 0x24
        .byte 0x66, 0x0f, 0x7e, 0xc0
        test %eax, %eax
        jz _bm_skip4
        cmp $0xFF000000, %r9d
        jb _bm_sa4
        cmp $0xFFFFFFFF, %eax
        jne _bm_go4
        .byte 0xf3, 0x44, 0x0f, 0x7f, 0x0b
        jmp _bm_skip4

    _bm_sa4:
        .byte 0x66, 0x41, 0x0f, 0x60, 0xc7
        .byte 0x66, 0x41, 0x0f, 0xd5, 0xc3
        .byte 0x66, 0x41, 0x0f, 0xfd, 0xc6
        .byte 0x66, 0x0f, 0x6f, 0xc8
        .byte 0x66, 0x0f, 0x71, 0xd1, 0x08
        .byte 0x66, 0x0f, 0xfd, 0xc1
        .byte 0x66, 0x0f, 0x71, 0xd0, 0x08
        jmp _bm_unpacked4

    _bm_go4:
        .byte 0x66, 0x41, 0x0f, 0x60, 0xc7

    _bm_unpacked4:
        .byte 0x66, 0x0f, 0x61, 0xc0
        .byte 0x66, 0x0f, 0x70, 0xc8, 0x50
        .byte 0x66, 0x0f, 0x70, 0xd0, 0xfa
        .byte 0x66, 0x41, 0x0f, 0x6f, 0xdc
        .byte 0x66, 0x0f, 0xf9, 0xd9
        .byte 0x66, 0x41, 0x0f, 0x6f, 0xe4
        .byte 0x66, 0x0f, 0xf9, 0xe2

        .byte 0xf3, 0x0f, 0x6f, 0x03
        .byte 0x66, 0x0f, 0x6f, 0xe8
        .byte 0x66, 0x41, 0x0f, 0x60, 0xc7
        .byte 0x66, 0x41, 0x0f, 0x68, 0xef

        .byte 0x66, 0x41, 0x0f, 0x6f, 0xf2
        .byte 0x66, 0x0f, 0xd5, 0xf1
        .byte 0x66, 0x0f, 0xd5, 0xc3
        .byte 0x66, 0x0f, 0xfd, 0xc6
        .byte 0x66, 0x41, 0x0f, 0xfd, 0xc6
        .byte 0x66, 0x0f, 0x6f, 0xf0
        .byte 0x66, 0x0f, 0x71, 0xd6, 0x08
        .byte 0x66, 0x0f, 0xfd, 0xc6
        .byte 0x66, 0x0f, 0x71, 0xd0, 0x08

        .byte 0x66, 0x41, 0x0f, 0x6f, 0xfa
        .byte 0x66, 0x0f, 0xd5, 0xfa
        .byte 0x66, 0x0f, 0xd5, 0xec
        .byte 0x66, 0x0f, 0xfd, 0xef
        .byte 0x66, 0x41, 0x0f, 0xfd, 0xee
        .byte 0x66, 0x0f, 0x6f, 0xfd
        .byte 0x66, 0x0f, 0x71, 0xd7, 0x08
        .byte 0x66, 0x0f, 0xfd, 0xef
        .byte 0x66, 0x0f, 0x71, 0xd5, 0x08

        .byte 0x66, 0x0f, 0x67, 0xc5
        .byte 0x66, 0x41, 0x0f, 0xeb, 0xc5
        .byte 0xf3, 0x0f, 0x7f, 0x03

    _bm_skip4:
        add $16, %rbx
        add $4, %r12
        sub $4, %r10
        jmp _bm_col4

    _bm_tail:
        test %r10, %r10
        jz _bm_next_row
        movzbl (%r12), %r13d
        test %r13d, %r13d
        jz _bm_tail_next
        mov %r9d, %eax
        shr $24, %eax
        cmp $255, %eax
        jae _bm_tail_sa_ok
        imul %r13d, %eax
        add $128, %eax
        mov %eax, %r15d
        shl $8, %r15d
        add %r15d, %eax
        shr $16, %eax
        mov %eax, %r13d
        test %r13d, %r13d
        jz _bm_tail_next

    _bm_tail_sa_ok:
        cmp $255, %r13d
        jb _bm_tail_blend
        mov %r9d, %eax
        or $0xFF000000, %eax
        mov %eax, (%rbx)
        jmp _bm_tail_next

    _bm_tail_blend:
        mov $255, %r14d
        sub %r13d, %r14d

        movzbl 0(%rbx), %r15d
        imul %r14d, %r15d
        mov %r9d, %eax
        and $0xFF, %eax
        imul %r13d, %eax
        add %r15d, %eax
        add $128, %eax
        mov %eax, %r15d
        shl $8, %r15d
        add %r15d, %eax
        shr $16, %eax
        mov %al, 0(%rbx)

        movzbl 1(%rbx), %r15d
        imul %r14d, %r15d
        mov %r9d, %eax
        shr $8, %eax
        and $0xFF, %eax
        imul %r13d, %eax
        add %r15d, %eax
        add $128, %eax
        mov %eax, %r15d
        shl $8, %r15d
        add %r15d, %eax
        shr $16, %eax
        mov %al, 1(%rbx)

        movzbl 2(%rbx), %r15d
        imul %r14d, %r15d
        mov %r9d, %eax
        shr $16, %eax
        and $0xFF, %eax
        imul %r13d, %eax
        add %r15d, %eax
        add $128, %eax
        mov %eax, %r15d
        shl $8, %r15d
        add %r15d, %eax
        shr $16, %eax
        mov %al, 2(%rbx)

        movb $0xFF, 3(%rbx)

    _bm_tail_next:
        add $4, %rbx
        add $1, %r12
        dec %r10
        jmp _bm_tail

    _bm_next_row:
        add %r8, %rdi
        add %r11, %rsi
        dec %rcx
        jmp _bm_row

    _bm_done:
        pop %r15
        pop %r14
        pop %r13
        pop %r12
        pop %rbx
        ret
    ")]
    private extern void __c_blend_mask_rect (int dst, int mask, int span, int rows, int strides, int col_sa);

    public class Context : Object {
        private ImageSurface surf;
        private uint8 src_r = 255;
        private uint8 src_g = 255;
        private uint8 src_b = 255;
        private uint8 src_a = 255;
        private int16 line_w = 1;

        // Current path state (rect, circle/arc, line, rounded_rect)
        private uint8 path_kind = 0; // 0=none, 1=rect, 2=circle, 3=line, 4=rrect
        private int32 px = 0;
        private int32 py = 0;
        private int32 pw = 0;
        private int32 ph = 0;
        private int32 pr = 0;
        private int32 cur_x = 0;
        private int32 cur_y = 0;
        private uint8 font_scale = 2;

        // Drawing clip + save/restore stack
        private int32 clip_x0 = 0;
        private int32 clip_y0 = 0;
        private int32 clip_x1 = 0;
        private int32 clip_y1 = 0;
        private bool clip_on = false;

        private const int SAVE_MAX = 32;
        // Overflow ring: a widget tree deeper than the stack still has to
        // restore cleanly, so a save that finds the stack full keeps its state
        // here instead of dropping it.
        private const int OVERFLOW_MAX = 8;
        private uint8 saved_sp = 0;
        private int ov_sp = 0;
        // Saves dropped even by the overflow ring. They are counted so a
        // restore never pops a real entry: a desynchronised stack leaks a clip
        // into every later widget, which shows up as progressive smearing.
        private int save_bare = 0;
        private int32[] ov_cx0 = new int32[OVERFLOW_MAX];
        private int32[] ov_cy0 = new int32[OVERFLOW_MAX];
        private int32[] ov_cx1 = new int32[OVERFLOW_MAX];
        private int32[] ov_cy1 = new int32[OVERFLOW_MAX];
        private bool[] ov_con = new bool[OVERFLOW_MAX];
        private uint8[] ov_sr = new uint8[OVERFLOW_MAX];
        private uint8[] ov_sg = new uint8[OVERFLOW_MAX];
        private uint8[] ov_sb = new uint8[OVERFLOW_MAX];
        private uint8[] ov_sa = new uint8[OVERFLOW_MAX];
        private uint8[] ov_fs = new uint8[OVERFLOW_MAX];
        private int16[] ov_lw = new int16[OVERFLOW_MAX];
        private int32[] sv_cx0 = new int32[SAVE_MAX];
        private int32[] sv_cy0 = new int32[SAVE_MAX];
        private int32[] sv_cx1 = new int32[SAVE_MAX];
        private int32[] sv_cy1 = new int32[SAVE_MAX];
        private bool[] sv_con = new bool[SAVE_MAX];
        private uint8[] sv_sr = new uint8[SAVE_MAX];
        private uint8[] sv_sg = new uint8[SAVE_MAX];
        private uint8[] sv_sb = new uint8[SAVE_MAX];
        private uint8[] sv_sa = new uint8[SAVE_MAX];
        private uint8[] sv_fs = new uint8[SAVE_MAX];
        private int16[] sv_lw = new int16[SAVE_MAX];

        public Context (ImageSurface target) {
            surf = target;
        }

        private static uint8 clamp255 (double v) {
            int iv = (int) (v * 255.0);
            if (iv < 0) return 0;
            if (iv > 255) return 255;
            return (uint8) iv;
        }

        public void set_source_rgb (double r, double g, double b) {
            src_r = clamp255 (r);
            src_g = clamp255 (g);
            src_b = clamp255 (b);
            src_a = 255;
        }

        public void set_source_rgba (double r, double g, double b, double a) {
            src_r = clamp255 (r);
            src_g = clamp255 (g);
            src_b = clamp255 (b);
            src_a = clamp255 (a);
        }

        public void set_line_width (double w) {
            int iw = (int) w;
            if (iw < 1) iw = 1;
            if (iw > 32767) iw = 32767;
            line_w = (int16) iw;
        }

        public void select_font_face (string family, int slant, int weight) {}

        public void set_font_size (double sz) {
            int s = (int) (sz / 8.0);
            font_scale = (uint8) ((s < 1) ? 1 : ((s > 4) ? 4 : s));
        }

        private void blend_px (int x, int y, int a) {
            if (a <= 0 || surf == null || surf.buf_addr == 0)
                return;
            if (x < 0 || y < 0 || x >= surf.width || y >= surf.height)
                return;
            if (clip_on && (x < clip_x0 || y < clip_y0 || x >= clip_x1 || y >= clip_y1))
                return;
            int addr = surf.buf_addr + (y * surf.width + x) * 4;
            if (a >= 255) {
                int col = (255 << 24) | (src_r << 16) | (src_g << 8) | src_b;
                __c_poke32 (addr, col);
                return;
            }
            int dst = __c_peek32 (addr);
            int dr = (dst >> 16) & 0xFF;
            int dg = (dst >> 8) & 0xFF;
            int db = dst & 0xFF;
            int ia = 255 - a;
            int rr = ((src_r * a + dr * ia + 128) * 257) >> 16;
            int rg = ((src_g * a + dg * ia + 128) * 257) >> 16;
            int rb = ((src_b * a + db * ia + 128) * 257) >> 16;
            __c_poke32 (addr, (255 << 24) | (rr << 16) | (rg << 8) | rb);
        }

        private void put_px (int x, int y) {
            blend_px (x, y, src_a);
        }

        // Fills a closed polygon with 4x4 supersampling. Cairo's fill covers
        // arbitrary paths; the compat layer only had rect/circle, which is not
        // enough for an SVG path such as the cursor.
        [AsmBody(@"
            # __c_fma(a in xmm0, b in xmm1, c in xmm2) -> vfmadd213sd (a * b + c)
            .byte 0xc4, 0xe2, 0xf1, 0xa9, 0xc2
            ret
        ")]
        private static extern double __c_fma (double a, double b, double c);

        public void fill_polygon_range (double[] xs, double[] ys, int start, int n) {
            if (surf == null || surf.buf_addr == 0 || n < 3 || start < 0 || start + n > xs.length || start + n > ys.length)
                return;
            double min_x = xs[start];
            double max_x = xs[start];
            double min_y = ys[start];
            double max_y = ys[start];
            for (int i = start + 1; i < start + n; i++) {
                if (xs[i] < min_x) min_x = xs[i];
                if (xs[i] > max_x) max_x = xs[i];
                if (ys[i] < min_y) min_y = ys[i];
                if (ys[i] > max_y) max_y = ys[i];
            }
            int x0 = (int) min_x;
            int y0 = (int) min_y;
            int x1 = (int) max_x + 1;
            int y1 = (int) max_y + 1;
            if (min_x < 0) x0 = x0 - 1;
            if (min_y < 0) y0 = y0 - 1;
            if (x0 < 0) x0 = 0;
            if (y0 < 0) y0 = 0;
            if (x1 > surf.width) x1 = surf.width;
            if (y1 > surf.height) y1 = surf.height;
            if (clip_on) {
                if (x0 < clip_x0) x0 = clip_x0;
                if (y0 < clip_y0) y0 = clip_y0;
                if (x1 > clip_x1) x1 = clip_x1;
                if (y1 > clip_y1) y1 = clip_y1;
            }
            if (x1 <= x0 || y1 <= y0)
                return;

            // Precompute non-horizontal edges that overlap [y0, y1).
            var ey_min = new float[n];
            var ey_max = new float[n];
            var ex0 = new float[n];
            var ey0 = new float[n];
            var eslope = new float[n];
            int ec = 0;
            float dy0 = (float) y0;
            float dy1 = (float) y1;
            int j = start + n - 1;
            for (int i = start; i < start + n; i++) {
                float yi = (float) ys[i];
                float yj = (float) ys[j];
                if (yi != yj) {
                    float emin = (yi < yj) ? yi : yj;
                    float emax = (yi > yj) ? yi : yj;
                    if (emax > dy0 && emin < dy1) {
                        ey_min[ec] = emin;
                        ey_max[ec] = emax;
                        ex0[ec] = (float) xs[i];
                        ey0[ec] = yi;
                        eslope[ec] = ((float) xs[j] - (float) xs[i]) / (yj - yi);
                        ec++;
                    }
                }
                j = i;
            }
            if (ec == 0)
                return;

            int rw = x1 - x0;
            var row_hits = new uint8[rw];
            var row_edges = new int32[ec];
            var xcs = new float[ec];

            for (int y = y0; y < y1; y++) {
                float row_top = (float) y;
                float row_bot = row_top + 1.0f;
                int rc = 0;
                for (int e = 0; e < ec; e++) {
                    if (ey_min[e] < row_bot && ey_max[e] > row_top) {
                        row_edges[rc] = (int32) e;
                        rc++;
                    }
                }
                if (rc == 0)
                    continue;

                for (int k = 0; k < rw; k++)
                    row_hits[k] = 0;

                for (int sy = 0; sy < 4; sy++) {
                    float py = row_top + ((float) sy + 0.5f) * 0.25f;
                    int nx = 0;
                    for (int ri = 0; ri < rc; ri++) {
                        int e = (int) row_edges[ri];
                        if (ey_min[e] <= py && py < ey_max[e]) {
                            xcs[nx] = (float) __c_fma ((double) (py - ey0[e]), (double) eslope[e], (double) ex0[e]);
                            nx++;
                        }
                    }
                    if (nx < 2)
                        continue;

                    // Insertion sort intersections (small per-scanline count).
                    for (int a = 1; a < nx; a++) {
                        float key = xcs[a];
                        int b = a - 1;
                        while (b >= 0 && xcs[b] > key) {
                            xcs[b + 1] = xcs[b];
                            b--;
                        }
                        xcs[b + 1] = key;
                    }

                    for (int k = 0; k + 1 < nx; k += 2) {
                        float xa = xcs[k];
                        float xb = xcs[k + 1];
                        if (xb <= (float) x0 || xa >= (float) x1)
                            continue;
                        int p0 = (int) xa;
                        if (xa < 0.0f) p0 = p0 - 1;
                        if (p0 < x0) p0 = x0;
                        int p1 = (int) xb + 1;
                        if (p1 > x1) p1 = x1;

                        for (int x = p0; x < p1; x++) {
                            float fx = (float) x;
                            if (fx + 0.125f >= xa && fx + 0.875f < xb) {
                                row_hits[x - x0] += 4;
                            } else {
                                int h = 0;
                                if (fx + 0.125f >= xa && fx + 0.125f < xb) h++;
                                if (fx + 0.375f >= xa && fx + 0.375f < xb) h++;
                                if (fx + 0.625f >= xa && fx + 0.625f < xb) h++;
                                if (fx + 0.875f >= xa && fx + 0.875f < xb) h++;
                                row_hits[x - x0] += (uint8) h;
                            }
                        }
                    }
                }

                for (int i = 0; i < rw; i++) {
                    int hits = (int) row_hits[i];
                    if (hits > 0)
                        blend_px (x0 + i, y, (src_a * hits + 8) / 16);
                }
            }
        }

        public void fill_polygon (double[] xs, double[] ys, int n) {
            fill_polygon_range (xs, ys, 0, n);
        }

        public void clear () {
            for (int y = 0; y < surf.height; y++)
                __c_fill32 (surf.buf_addr + (y * surf.width) * 4, 0, surf.width);
        }

        // Blits a BGRA byte buffer (the layout the VirtIO-GPU cursor uses).
        public void draw_rgba (uint8[] pix, int w, int h, int dx, int dy) {
            if (w <= 0 || h <= 0 || pix.length < w * h * 4 || surf == null || surf.buf_addr == 0)
                return;
            int cx0 = clip_on ? clip_x0 : 0;
            int cy0 = clip_on ? clip_y0 : 0;
            int cx1 = clip_on ? clip_x1 : surf.width;
            int cy1 = clip_on ? clip_y1 : surf.height;
            if (cx0 < 0) cx0 = 0;
            if (cy0 < 0) cy0 = 0;
            if (cx1 > surf.width) cx1 = surf.width;
            if (cy1 > surf.height) cy1 = surf.height;
            int x0 = (dx > cx0) ? dx : cx0;
            int y0 = (dy > cy0) ? dy : cy0;
            int x1 = (dx + w < cx1) ? (dx + w) : cx1;
            int y1 = (dy + h < cy1) ? (dy + h) : cy1;
            int span = x1 - x0;
            if (span <= 0 || y1 <= y0)
                return;
            int pix_base = __c_arr_data (pix);
            for (int ty = y0; ty < y1; ty++) {
                int sy = ty - dy;
                int sx = x0 - dx;
                int dst_row = surf.buf_addr + (ty * surf.width + x0) * 4;
                int src_row = pix_base + (sy * w + sx) * 4;
                __c_blend_bgra_row (dst_row, src_row, span, 255);
            }
        }

        public void paint () {
            int x0 = clip_on ? clip_x0 : 0;
            int y0 = clip_on ? clip_y0 : 0;
            int x1 = clip_on ? clip_x1 : surf.width;
            int y1 = clip_on ? clip_y1 : surf.height;
            if (x1 > surf.width) x1 = surf.width;
            if (y1 > surf.height) y1 = surf.height;
            if (x1 <= x0 || y1 <= y0 || src_a <= 0)
                return;
            int col = (src_a << 24) | (src_r << 16) | (src_g << 8) | src_b;
            int span = x1 - x0;
            if (src_a >= 255) {
                col = (255 << 24) | (src_r << 16) | (src_g << 8) | src_b;
                for (int y = y0; y < y1; y++)
                    __c_fill32 (surf.buf_addr + (y * surf.width + x0) * 4, col, span);
                return;
            }
            for (int y = y0; y < y1; y++)
                __c_blend_fill32 (surf.buf_addr + (y * surf.width + x0) * 4, col, span);
        }

        public void clip () {
            if (path_kind != 1) {
                path_kind = 0;
                return;
            }
            int x0 = (px < 0) ? 0 : px;
            int y0 = (py < 0) ? 0 : py;
            int x1 = px + pw;
            int y1 = py + ph;
            if (x1 > surf.width) x1 = surf.width;
            if (y1 > surf.height) y1 = surf.height;
            if (clip_on) {
                if (x0 < clip_x0) x0 = clip_x0;
                if (y0 < clip_y0) y0 = clip_y0;
                if (x1 > clip_x1) x1 = clip_x1;
                if (y1 > clip_y1) y1 = clip_y1;
            }
            clip_x0 = x0;
            clip_y0 = y0;
            clip_x1 = x1;
            clip_y1 = y1;
            clip_on = true;
            path_kind = 0;
        }

        public void reset_clip () {
            clip_on = false;
        }

        public bool has_clip () {
            return clip_on;
        }

        public int clip_left () { return clip_on ? clip_x0 : 0; }
        public int clip_top () { return clip_on ? clip_y0 : 0; }
        public int clip_right () { return clip_on ? clip_x1 : surf.width; }
        public int clip_bottom () { return clip_on ? clip_y1 : surf.height; }

        public int current_x () { return cur_x; }
        public int current_y () { return cur_y; }

        // Reads a pixel back (0xAARRGGBB), for tests and damage bookkeeping.
        public int pixel_at (int x, int y) {
            if (surf == null || surf.buf_addr == 0 || x < 0 || y < 0 || x >= surf.width || y >= surf.height)
                return 0;
            return __c_peek32 (surf.buf_addr + (y * surf.width + x) * 4);
        }

        private void push_overflow_state () {
            ov_cx0[ov_sp] = clip_x0;
            ov_cy0[ov_sp] = clip_y0;
            ov_cx1[ov_sp] = clip_x1;
            ov_cy1[ov_sp] = clip_y1;
            ov_con[ov_sp] = clip_on;
            ov_sr[ov_sp] = src_r;
            ov_sg[ov_sp] = src_g;
            ov_sb[ov_sp] = src_b;
            ov_sa[ov_sp] = src_a;
            ov_fs[ov_sp] = font_scale;
            ov_lw[ov_sp] = line_w;
            ov_sp = ov_sp + 1;
        }

        private void pop_overflow_state () {
            ov_sp = ov_sp - 1;
            clip_x0 = ov_cx0[ov_sp];
            clip_y0 = ov_cy0[ov_sp];
            clip_x1 = ov_cx1[ov_sp];
            clip_y1 = ov_cy1[ov_sp];
            clip_on = ov_con[ov_sp];
            src_r = ov_sr[ov_sp];
            src_g = ov_sg[ov_sp];
            src_b = ov_sb[ov_sp];
            src_a = ov_sa[ov_sp];
            font_scale = ov_fs[ov_sp];
            line_w = ov_lw[ov_sp];
        }

        public void save () {
            if (saved_sp >= SAVE_MAX) {
                if (ov_sp < OVERFLOW_MAX)
                    push_overflow_state ();
                else
                    save_bare = save_bare + 1;
                return;
            }
            sv_cx0[saved_sp] = clip_x0;
            sv_cy0[saved_sp] = clip_y0;
            sv_cx1[saved_sp] = clip_x1;
            sv_cy1[saved_sp] = clip_y1;
            sv_con[saved_sp] = clip_on;
            sv_sr[saved_sp] = src_r;
            sv_sg[saved_sp] = src_g;
            sv_sb[saved_sp] = src_b;
            sv_sa[saved_sp] = src_a;
            sv_fs[saved_sp] = font_scale;
            sv_lw[saved_sp] = line_w;
            saved_sp++;
        }

        public void restore () {
            if (save_bare > 0) {
                save_bare = save_bare - 1;
                return;
            }
            if (ov_sp > 0) {
                pop_overflow_state ();
                return;
            }
            if (saved_sp <= 0)
                return;
            saved_sp--;
            clip_x0 = sv_cx0[saved_sp];
            clip_y0 = sv_cy0[saved_sp];
            clip_x1 = sv_cx1[saved_sp];
            clip_y1 = sv_cy1[saved_sp];
            clip_on = sv_con[saved_sp];
            src_r = sv_sr[saved_sp];
            src_g = sv_sg[saved_sp];
            src_b = sv_sb[saved_sp];
            src_a = sv_sa[saved_sp];
            font_scale = sv_fs[saved_sp];
            line_w = sv_lw[saved_sp];
        }

        public void rectangle (double x, double y, double w, double h) {
            path_kind = 1;
            px = (int) x;
            py = (int) y;
            pw = (int) w;
            ph = (int) h;
        }

        public void rounded_rectangle (double x, double y, double w, double h, double radius) {
            path_kind = 4;
            px = (int) x;
            py = (int) y;
            pw = (int) w;
            ph = (int) h;
            pr = (int) radius;
            if (pr < 0) pr = 0;
            if (pr * 2 > pw) pr = pw / 2;
            if (pr * 2 > ph) pr = ph / 2;
        }

        public void arc (double xc, double yc, double radius, double a1, double a2) {
            path_kind = 2;
            px = (int) xc;
            py = (int) yc;
            pw = (int) radius;
        }

        public void move_to (double x, double y) {
            cur_x = (int) x;
            cur_y = (int) y;
        }

        public void line_to (double x, double y) {
            path_kind = 3;
            px = cur_x;
            py = cur_y;
            pw = (int) x;
            ph = (int) y;
            cur_x = pw;
            cur_y = ph;
        }

        public void fill () {
            if (path_kind == 1) {
                int x0 = (px < 0) ? 0 : px;
                int y0 = (py < 0) ? 0 : py;
                int x1 = (px + pw > surf.width) ? surf.width : (px + pw);
                int y1 = (py + ph > surf.height) ? surf.height : (py + ph);
                if (clip_on) {
                    if (x0 < clip_x0) x0 = clip_x0;
                    if (y0 < clip_y0) y0 = clip_y0;
                    if (x1 > clip_x1) x1 = clip_x1;
                    if (y1 > clip_y1) y1 = clip_y1;
                }
                if (src_a == 255 && x1 > x0) {
                    int col = (255 << 24) | (src_r << 16) | (src_g << 8) | src_b;
                    int span = x1 - x0;
                    for (int y = y0; y < y1; y++) {
                        __c_fill32 (surf.buf_addr + (y * surf.width + x0) * 4, col, span);
                    }
                } else if (src_a > 0 && x1 > x0) {
                    int col = (src_a << 24) | (src_r << 16) | (src_g << 8) | src_b;
                    int span = x1 - x0;
                    for (int y = y0; y < y1; y++) {
                        __c_blend_fill32 (surf.buf_addr + (y * surf.width + x0) * 4, col, span);
                    }
                }
            } else if (path_kind == 2) {
                int r = pw;
                int r2 = r * r;
                for (int dy = -r; dy <= r; dy++) {
                    for (int dx = -r; dx <= r; dx++) {
                        if (dx * dx + dy * dy <= r2)
                            put_px (px + dx, py + dy);
                    }
                }
            } else if (path_kind == 4) {
                int r = pr;
                int r2 = r * r;
                int x0 = (px < 0) ? 0 : px;
                int y0 = (py < 0) ? 0 : py;
                int x1 = (px + pw > surf.width) ? surf.width : (px + pw);
                int y1 = (py + ph > surf.height) ? surf.height : (py + ph);
                if (clip_on) {
                    if (x0 < clip_x0) x0 = clip_x0;
                    if (y0 < clip_y0) y0 = clip_y0;
                    if (x1 > clip_x1) x1 = clip_x1;
                    if (y1 > clip_y1) y1 = clip_y1;
                }
                if (x1 > x0 && y1 > y0) {
                    if (src_a == 255) {
                        int col = (255 << 24) | (src_r << 16) | (src_g << 8) | src_b;
                        int mx0 = px + r;
                        int mx1 = px + pw - r;
                        if (mx0 < x0) mx0 = x0;
                        if (mx1 > x1) mx1 = x1;
                        for (int y = y0; y < y1; y++) {
                            int dy = 0;
                            if (y < py + r) dy = (py + r) - y;
                            else if (y >= py + ph - r) dy = y - (py + ph - r - 1);
                            if (dy == 0) {
                                __c_fill32 (surf.buf_addr + (y * surf.width + x0) * 4, col, x1 - x0);
                            } else {
                                if (mx1 > mx0)
                                    __c_fill32 (surf.buf_addr + (y * surf.width + mx0) * 4, col, mx1 - mx0);
                                for (int x = x0; x < mx0; x++) {
                                    int dx = (px + r) - x;
                                    if (dx * dx + dy * dy <= r2)
                                        __c_poke32 (surf.buf_addr + (y * surf.width + x) * 4, col);
                                }
                                for (int x = mx1; x < x1; x++) {
                                    int dx = x - (px + pw - r - 1);
                                    if (dx * dx + dy * dy <= r2)
                                        __c_poke32 (surf.buf_addr + (y * surf.width + x) * 4, col);
                                }
                            }
                        }
                    } else if (src_a > 0) {
                        int col = (src_a << 24) | (src_r << 16) | (src_g << 8) | src_b;
                        int mx0 = px + r;
                        int mx1 = px + pw - r;
                        if (mx0 < x0) mx0 = x0;
                        if (mx1 > x1) mx1 = x1;
                        for (int y = y0; y < y1; y++) {
                            int dy = 0;
                            if (y < py + r) dy = (py + r) - y;
                            else if (y >= py + ph - r) dy = y - (py + ph - r - 1);
                            if (dy == 0) {
                                __c_blend_fill32 (surf.buf_addr + (y * surf.width + x0) * 4, col, x1 - x0);
                            } else {
                                if (mx1 > mx0)
                                    __c_blend_fill32 (surf.buf_addr + (y * surf.width + mx0) * 4, col, mx1 - mx0);
                                for (int x = x0; x < mx0; x++) {
                                    int dx = (px + r) - x;
                                    if (dx * dx + dy * dy <= r2)
                                        put_px (x, y);
                                }
                                for (int x = mx1; x < x1; x++) {
                                    int dx = x - (px + pw - r - 1);
                                    if (dx * dx + dy * dy <= r2)
                                        put_px (x, y);
                                }
                            }
                        }
                    }
                }
            }
            path_kind = 0;
        }

        public void stroke () {
            if (path_kind == 1) {
                if (src_a == 255 && surf != null && surf.buf_addr != 0) {
                    int col = (255 << 24) | ((int) src_r << 16) | ((int) src_g << 8) | (int) src_b;
                    int x0 = clip_on ? clip_x0 : 0;
                    int y0 = clip_on ? clip_y0 : 0;
                    int x1 = clip_on ? clip_x1 : surf.width;
                    int y1 = clip_on ? clip_y1 : surf.height;
                    int hx0 = (px > x0) ? px : x0;
                    int hx1 = (px + pw < x1) ? (px + pw) : x1;
                    int hspan = hx1 - hx0;
                    for (int t = 0; t < line_w; t++) {
                        int yt = py + t;
                        int yb = py + ph - 1 - t;
                        if (hspan > 0) {
                            if (yt >= y0 && yt < y1)
                                __c_fill32 (surf.buf_addr + (yt * surf.width + hx0) * 4, col, hspan);
                            if (yb >= y0 && yb < y1 && yb != yt)
                                __c_fill32 (surf.buf_addr + (yb * surf.width + hx0) * 4, col, hspan);
                        }
                        int xl = px + t;
                        int xr = px + pw - 1 - t;
                        int vy0 = (py > y0) ? py : y0;
                        int vy1 = (py + ph < y1) ? (py + ph) : y1;
                        for (int y = vy0; y < vy1; y++) {
                            if (xl >= x0 && xl < x1)
                                __c_poke32 (surf.buf_addr + (y * surf.width + xl) * 4, col);
                            if (xr >= x0 && xr < x1 && xr != xl)
                                __c_poke32 (surf.buf_addr + (y * surf.width + xr) * 4, col);
                        }
                    }
                } else {
                    for (int t = 0; t < line_w; t++) {
                        for (int x = px; x < px + pw; x++) {
                            put_px (x, py + t);
                            put_px (x, py + ph - 1 - t);
                        }
                        for (int y = py; y < py + ph; y++) {
                            put_px (px + t, y);
                            put_px (px + pw - 1 - t, y);
                        }
                    }
                }
            } else if (path_kind == 2) {
                int r = pw;
                int r_out = r * r;
                int r_in = (r - line_w) * (r - line_w);
                if (r - line_w < 0) r_in = 0;
                for (int dy = -r; dy <= r; dy++) {
                    for (int dx = -r; dx <= r; dx++) {
                        int d2 = dx * dx + dy * dy;
                        if (d2 <= r_out && d2 >= r_in)
                            put_px (px + dx, py + dy);
                    }
                }
            } else if (path_kind == 3) {
                int x0 = px; int y0 = py;
                int x1 = pw; int y1 = ph;
                int dx = (x1 > x0) ? (x1 - x0) : (x0 - x1);
                int dy = (y1 > y0) ? (y1 - y0) : (y0 - y1);
                int sx = (x0 < x1) ? 1 : -1;
                int sy = (y0 < y1) ? 1 : -1;
                int err = dx - dy;
                while (true) {
                    for (int ty = 0; ty < line_w; ty++)
                        for (int tx = 0; tx < line_w; tx++)
                            put_px (x0 + tx, y0 + ty);
                    if (x0 == x1 && y0 == y1) break;
                    int e2 = 2 * err;
                    if (e2 > -dy) { err = err - dy; x0 = x0 + sx; }
                    if (e2 < dx)  { err = err + dx; y0 = y0 + sy; }
                }
            } else if (path_kind == 4) {
                int r = pr;
                int r_out = r * r;
                int inner = (r > line_w) ? (r - line_w) : 0;
                int r_in = inner * inner - (r > 1 ? (r - 1) : 0);
                if (r_in < 0) r_in = 0;
                for (int y = py; y < py + ph; y++) {
                    int dy = 0;
                    if (y < py + r) dy = (py + r) - y;
                    else if (y >= py + ph - r) dy = y - (py + ph - r - 1);
                    bool in_y_edge = (y < py + line_w || y >= py + ph - line_w);
                    for (int x = px; x < px + pw; x++) {
                        int dx = 0;
                        if (x < px + r) dx = (px + r) - x;
                        else if (x >= px + pw - r) dx = x - (px + pw - r - 1);
                        if (dx > 0 && dy > 0) {
                            int d2 = dx * dx + dy * dy;
                            if (d2 <= r_out && d2 >= r_in)
                                put_px (x, y);
                        } else if (in_y_edge || x < px + line_w || x >= px + pw - line_w) {
                            put_px (x, y);
                        }
                    }
                }
            }
            path_kind = 0;
        }

        public void fill_gradient_v (double x, double y, double w, double h,
                                     double r0, double g0, double b0,
                                     double r1, double g1, double b1) {
            if (surf == null || surf.buf_addr == 0)
                return;
            int ix = (int) x;
            int iy = (int) y;
            int iw = (int) w;
            int ih = (int) h;
            if (iw <= 0 || ih <= 0)
                return;
            int cx0 = clip_on ? clip_x0 : 0;
            int cy0 = clip_on ? clip_y0 : 0;
            int cx1 = clip_on ? clip_x1 : surf.width;
            int cy1 = clip_on ? clip_y1 : surf.height;
            int x0 = (ix > cx0) ? ix : cx0;
            int x1 = (ix + iw < cx1) ? (ix + iw) : cx1;
            int y0 = (iy > cy0) ? iy : cy0;
            int y1 = (iy + ih < cy1) ? (iy + ih) : cy1;
            int span = x1 - x0;
            if (span <= 0 || y1 <= y0)
                return;
            float inv = (ih > 1) ? (1.0f / (float) (ih - 1)) : 0.0f;
            float fr0 = (float) r0;
            float fg0 = (float) g0;
            float fb0 = (float) b0;
            float dr = (float) (r1 - r0);
            float dg = (float) (g1 - g0);
            float db = (float) (b1 - b0);
            for (int py0 = y0; py0 < y1; py0++) {
                float t = (float) (py0 - iy) * inv;
                int cr = (int) clamp255 ((double) (fr0 + dr * t));
                int cg = (int) clamp255 ((double) (fg0 + dg * t));
                int cb = (int) clamp255 ((double) (fb0 + db * t));
                int col = (255 << 24) | (cr << 16) | (cg << 8) | cb;
                __c_fill32 (surf.buf_addr + (py0 * surf.width + x0) * 4, col, span);
            }
        }

        public void blit_alpha_mask (uint8[] mask, int mw, int mh, int dx, int dy) {
            if (mw <= 0 || mh <= 0 || src_a == 0 || surf == null || surf.buf_addr == 0)
                return;
            if (mask.length < mw * mh)
                return;
            int cx0 = clip_on ? clip_x0 : 0;
            int cy0 = clip_on ? clip_y0 : 0;
            int cx1 = clip_on ? clip_x1 : surf.width;
            int cy1 = clip_on ? clip_y1 : surf.height;
            int x0 = (dx > cx0) ? dx : cx0;
            int y0 = (dy > cy0) ? dy : cy0;
            int x1 = (dx + mw < cx1) ? (dx + mw) : cx1;
            int y1 = (dy + mh < cy1) ? (dy + mh) : cy1;
            int span = x1 - x0;
            int rows = y1 - y0;
            if (span <= 0 || rows <= 0)
                return;
            int stride_bytes = surf.width * 4;
            int dst_addr = surf.buf_addr + y0 * stride_bytes + x0 * 4;
            int mask_addr = __c_arr_data (mask) + (y0 - dy) * mw + (x0 - dx);
            int strides = (stride_bytes << 32) | mw;
            int col_sa = ((int) src_a << 24) | ((int) src_r << 16) | ((int) src_g << 8) | (int) src_b;
            __c_blend_mask_rect (dst_addr, mask_addr, span, rows, strides, col_sa);
        }

        // Compact 5x7 bitmap glyph rows (encoded as 7 rows of 5 bits) for ASCII 32..126
        private static int glyph_row (int ch, int row) {
            if (ch == ' ') return 0;
            if (ch == '!') return (row == 0 || row == 1 || row == 2 || row == 3 || row == 5) ? 4 : 0;
            if (ch == '%') return (row == 1) ? 25 : ((row == 2) ? 2 : ((row == 3) ? 4 : ((row == 4) ? 8 : ((row == 5) ? 19 : 0))));
            if (ch == '.') return (row == 6) ? 4 : 0;
            if (ch == ',') return (row == 5) ? 4 : ((row == 6) ? 8 : 0);
            if (ch == ':') return (row == 2 || row == 5) ? 4 : 0;
            if (ch == '-') return (row == 3) ? 14 : 0;
            if (ch == '+') return (row == 3) ? 14 : ((row >= 1 && row <= 5) ? 4 : 0);
            if (ch == '=') return (row == 2 || row == 4) ? 14 : 0;
            if (ch == '/') return 1 << (row < 5 ? (4 - row) : 0);
            if (ch == '(') return (row == 0 || row == 6) ? 2 : ((row == 1 || row == 5) ? 4 : 8);
            if (ch == ')') return (row == 0 || row == 6) ? 8 : ((row == 1 || row == 5) ? 4 : 2);
            if (ch >= '0' && ch <= '9') {
                if (ch == '0') return (row == 0 || row == 6) ? 14 : 17;
                if (ch == '1') return (row == 0) ? 4 : ((row == 1) ? 12 : ((row == 6) ? 14 : 4));
                if (ch == '2') return (row == 0 || row == 3 || row == 6) ? 14 : ((row < 3) ? 1 : 16);
                if (ch == '3') return (row == 0 || row == 3 || row == 6) ? 14 : 1;
                if (ch == '4') return (row == 3) ? 31 : ((row < 3) ? 17 : 1);
                if (ch == '5') return (row == 0 || row == 3 || row == 6) ? 31 : ((row < 3) ? 16 : 1);
                if (ch == '6') return (row == 0 || row == 3 || row == 6) ? 14 : ((row < 3) ? 16 : 17);
                if (ch == '7') return (row == 0) ? 31 : (1 << (row / 2));
                if (ch == '8') return (row == 0 || row == 3 || row == 6) ? 14 : 17;
                if (ch == '9') return (row == 0 || row == 3 || row == 6) ? 14 : ((row < 3) ? 17 : 1);
            }
            int u = (ch >= 'a' && ch <= 'z') ? (ch - 32) : ch;
            if (u == 'A') return (row == 0) ? 14 : ((row == 3) ? 31 : 17);
            if (u == 'B') return (row == 0 || row == 3 || row == 6) ? 30 : 17;
            if (u == 'C') return (row == 0 || row == 6) ? 14 : 16;
            if (u == 'D') return (row == 0 || row == 6) ? 30 : 17;
            if (u == 'E') return (row == 0 || row == 6) ? 31 : ((row == 3) ? 28 : 16);
            if (u == 'F') return (row == 0) ? 31 : ((row == 3) ? 28 : 16);
            if (u == 'G') return (row == 0 || row == 6) ? 14 : ((row == 3) ? 23 : ((row > 3) ? 17 : 16));
            if (u == 'H') return (row == 3) ? 31 : 17;
            if (u == 'I') return (row == 0 || row == 6) ? 14 : 4;
            if (u == 'J') return (row == 6) ? 14 : ((row > 4) ? 17 : 1);
            if (u == 'K') return (row == 3) ? 24 : ((row == 2 || row == 4) ? 20 : 18);
            if (u == 'L') return (row == 6) ? 31 : 16;
            if (u == 'M') return (row == 1) ? 27 : ((row == 2) ? 21 : 17);
            if (u == 'N') return (row == 1) ? 25 : ((row == 2) ? 21 : ((row == 3) ? 19 : 17));
            if (u == 'O') return (row == 0 || row == 6) ? 14 : 17;
            if (u == 'P') return (row == 0 || row == 3) ? 30 : ((row < 3) ? 17 : 16);
            if (u == 'Q') return (row == 0) ? 14 : ((row == 5) ? 18 : ((row == 6) ? 13 : 17));
            if (u == 'R') return (row == 0 || row == 3) ? 30 : ((row < 3) ? 17 : (16 | (1 << (6 - row))));
            if (u == 'S') return (row == 0 || row == 3 || row == 6) ? 14 : ((row < 3) ? 16 : 1);
            if (u == 'T') return (row == 0) ? 31 : 4;
            if (u == 'U') return (row == 6) ? 14 : 17;
            if (u == 'V') return (row == 6) ? 4 : ((row == 5) ? 10 : 17);
            if (u == 'W') return (row == 5) ? 21 : ((row == 4) ? 21 : 17);
            if (u == 'X') return (row == 3) ? 4 : ((row == 2 || row == 4) ? 10 : 17);
            if (u == 'Y') return (row < 3) ? 17 : ((row == 3) ? 10 : 4);
            if (u == 'Z') return (row == 0 || row == 6) ? 31 : (1 << ((row <= 4) ? (row - 0) : 4));
            return (row == 0 || row == 6) ? 14 : 0;
        }

        public void show_text (string text) {
            show_text_range (text, 0, text.length);
        }

        // Draws at most max_chars glyphs, for text that must stay inside a widget.
        public void show_text_n (string text, int max_chars) {
            show_text_range (text, 0, max_chars);
        }

        // Draws count glyphs starting at start, advancing the current point.
        public void show_text_range (string text, int start, int count) {
            int cx = cur_x;
            int cy = cur_y;
            int s = font_scale;
            int n = count;
            if (start < 0)
                start = 0;
            if (start + n > text.length)
                n = text.length - start;
            if (n < 0)
                n = 0;
            for (int i = 0; i < n; i++) {
                int ch = (int) text[start + i];
                if (ch < 0x80) {
                    for (int r = 0; r < 7; r++) {
                        int bits = glyph_row (ch, r);
                        for (int c = 0; c < 5; c++) {
                            if ((bits & (16 >> c)) != 0) {
                                for (int sy = 0; sy < s; sy++)
                                    for (int sx = 0; sx < s; sx++)
                                        put_px (cx + c * s + sx, cy + r * s + sy);
                            }
                        }
                    }
                    cx = cx + 6 * s;
                }
            }
            cur_x = cx;
        }

        public void blit_surface (ImageSurface src, int dx, int dy, int w, int h) {
            if (surf == null || src == null || surf.buf_addr == 0 || src.buf_addr == 0 || w <= 0 || h <= 0)
                return;
            int bw = (w < src.width) ? w : src.width;
            int bh = (h < src.height) ? h : src.height;
            int x0 = dx;
            int y0 = dy;
            int x1 = dx + bw;
            int y1 = dy + bh;
            if (x0 < 0) x0 = 0;
            if (y0 < 0) y0 = 0;
            if (x1 > surf.width) x1 = surf.width;
            if (y1 > surf.height) y1 = surf.height;
            if (clip_on) {
                if (x0 < clip_x0) x0 = clip_x0;
                if (y0 < clip_y0) y0 = clip_y0;
                if (x1 > clip_x1) x1 = clip_x1;
                if (y1 > clip_y1) y1 = clip_y1;
            }
            int cw = x1 - x0;
            int sx0 = x0 - dx;
            if (cw <= 0 || y1 <= y0 || sx0 < 0 || sx0 >= src.width)
                return;
            if (sx0 + cw > src.width)
                cw = src.width - sx0;
            for (int ry = y0; ry < y1; ry++) {
                int sy = ry - dy;
                if (sy < 0 || sy >= src.height)
                    continue;
                int dst_row = surf.buf_addr + (ry * surf.width + x0) * 4;
                int src_row = src.buf_addr + (sy * src.width + sx0) * 4;
                __c_blit32 (dst_row, src_row, cw);
            }
        }

        // Blits a region from src onto this context, scaling src alpha by alpha_scale (0..255).
        public void blit_surface_alpha (ImageSurface src, int sx_off, int sy_off, int dx, int dy, int w, int h, int alpha_scale) {
            if (surf == null || src == null || surf.buf_addr == 0 || src.buf_addr == 0 || w <= 0 || h <= 0 || alpha_scale <= 0)
                return;
            if (alpha_scale >= 255) {
                // Fast path when opaque: delegate to clipped row copy if sx_off/sy_off == 0
                if (sx_off == 0 && sy_off == 0) {
                    blit_surface (src, dx, dy, w, h);
                    return;
                }
            }
            int x0 = dx;
            int y0 = dy;
            int x1 = dx + w;
            int y1 = dy + h;
            if (x0 < 0) x0 = 0;
            if (y0 < 0) y0 = 0;
            if (x1 > surf.width) x1 = surf.width;
            if (y1 > surf.height) y1 = surf.height;
            if (clip_on) {
                if (x0 < clip_x0) x0 = clip_x0;
                if (y0 < clip_y0) y0 = clip_y0;
                if (x1 > clip_x1) x1 = clip_x1;
                if (y1 > clip_y1) y1 = clip_y1;
            }
            int cw = x1 - x0;
            int sx0 = sx_off + (x0 - dx);
            if (cw <= 0 || y1 <= y0 || sx0 < 0 || sx0 >= src.width)
                return;
            if (sx0 + cw > src.width)
                cw = src.width - sx0;
            for (int ry = y0; ry < y1; ry++) {
                int sy = sy_off + (ry - dy);
                if (sy < 0 || sy >= src.height)
                    continue;
                int dst_row = surf.buf_addr + (ry * surf.width + x0) * 4;
                int src_row = src.buf_addr + (sy * src.width + sx0) * 4;
                __c_blend_bgra_row (dst_row, src_row, cw, alpha_scale);
            }
        }

        /**
         * Blits `src` into the rectangle at 1/scale, one destination pixel per
         * scale x scale source block. Used to composite a HiDPI client surface
         * into a logical-size window: scale 1 is a plain blit, scale 2 averages
         * each 2x2 block so downsampled text keeps its antialiasing.
         */
        public void blit_surface_scaled (ImageSurface src, int dx, int dy, int w, int h, int scale) {
            if (scale <= 1) {
                blit_surface (src, dx, dy, w, h);
                return;
            }
            if (surf == null || src == null || surf.buf_addr == 0 || src.buf_addr == 0 || w <= 0 || h <= 0)
                return;
            int bw = (w < src.width / scale) ? w : src.width / scale;
            int bh = (h < src.height / scale) ? h : src.height / scale;
            int x0 = dx;
            int y0 = dy;
            int x1 = dx + bw;
            int y1 = dy + bh;
            if (x0 < 0) x0 = 0;
            if (y0 < 0) y0 = 0;
            if (x1 > surf.width) x1 = surf.width;
            if (y1 > surf.height) y1 = surf.height;
            if (clip_on) {
                if (x0 < clip_x0) x0 = clip_x0;
                if (y0 < clip_y0) y0 = clip_y0;
                if (x1 > clip_x1) x1 = clip_x1;
                if (y1 > clip_y1) y1 = clip_y1;
            }
            if (x1 <= x0 || y1 <= y0)
                return;
            if (scale == 2) {
                int span = x1 - x0;
                for (int ry = y0; ry < y1; ry++) {
                    int sy = (ry - dy) * 2;
                    if (sy < 0 || sy + 2 > src.height)
                        continue;
                    int sx = (x0 - dx) * 2;
                    if (sx < 0 || sx + span * 2 > src.width)
                        continue;
                    int dst_row = surf.buf_addr + (ry * surf.width + x0) * 4;
                    int src_row0 = src.buf_addr + (sy * src.width + sx) * 4;
                    int src_row1 = src_row0 + src.width * 4;
                    __c_downsample2x2 (dst_row, src_row0, src_row1, span);
                }
                return;
            }
            int n = scale * scale;
            int half = n / 2;
            for (int ry = y0; ry < y1; ry++) {
                int sy = (ry - dy) * scale;
                if (sy < 0 || sy + scale > src.height)
                    continue;
                for (int rx = x0; rx < x1; rx++) {
                    int sx = (rx - dx) * scale;
                    if (sx < 0 || sx + scale > src.width)
                        continue;
                    // Box filter: average the block, alpha weighted not needed
                    // because a client surface is opaque where it matters.
                    int ab = 0;
                    int ag = 0;
                    int ar = 0;
                    int aa = 0;
                    for (int by = 0; by < scale; by++) {
                        int srow = src.buf_addr + ((sy + by) * src.width + sx) * 4;
                        for (int bx = 0; bx < scale; bx++) {
                            int px = __c_peek32 (srow + bx * 4);
                            ab += px & 0xFF;
                            ag += (px >> 8) & 0xFF;
                            ar += (px >> 16) & 0xFF;
                            aa += (px >> 24) & 0xFF;
                        }
                    }
                    int b8 = (ab + half) / n;
                    int g8 = (ag + half) / n;
                    int r8 = (ar + half) / n;
                    int a8 = (aa + half) / n;
                    __c_poke32 (surf.buf_addr + (ry * surf.width + rx) * 4,
                                (a8 << 24) | (r8 << 16) | (g8 << 8) | b8);
                }
            }
        }
    }
}
