// PS/2 Keyboard driver (IRQ1 / vector 33, scancode Set 1 ring buffer).

namespace Planet.Kernel {

    [AsmBody(@"
        push %rax
        push %rcx
        push %rdx
        mov $0x60, %dx
        in %dx, %al
        movzbl %al, %eax
        mov $0x106140, %rcx
        mov (%rcx), %edx
        and $63, %edx
        mov %al, 0x106100(%rdx)
        inc %edx
        and $63, %edx
        mov %edx, (%rcx)
        mov $0x20, %al
        out %al, $0x20
        pop %rdx
        pop %rcx
        pop %rax
        iretq
    ")]
    public extern void isr_irq1 ();

    [AsmBody(@"
        lea isr_irq1(%rip), %rax
        ret
    ")]
    public extern int addr_isr_irq1 ();

    [AsmBody(@"
    _ps2_drain:
        in $0x64, %al
        cmp $0xff, %al
        je _ps2_done
        test $0x01, %al
        jz _ps2_done
        in $0x60, %al
        jmp _ps2_drain
    _ps2_done:
        ret
    ")]
    public extern void ps2_drain ();

    public sealed class Keyboard : Object {
        private static int kb_shift = 0;
        private static int kb_ext = 0;
        private static int kb_ctrl = 0;
        private static int kb_alt = 0;
        private static int kb_super = 0;
        public static void init () {
            ps2_drain ();
            kb_shift = 0;
            kb_ext = 0;
            kb_ctrl = 0;
            kb_alt = 0;
            kb_super = 0;
            mmio_write32 (KernelLayout.KB_HEAD, 0);
            mmio_write32 (KernelLayout.KB_TAIL, 0);
            Hal.set_idt_gate_dpl (33, addr_isr_irq1 (), 0);
        }

        public static int poll_scancode () {
            int head = mmio_read32 (KernelLayout.KB_HEAD);
            int tail = mmio_read32 (KernelLayout.KB_TAIL);
            if (head == tail)
                return -1;
            int addr = KernelLayout.KB_RING + (tail & 63);
            int v = (mmio_read32 (addr & ~3) >> ((addr & 3) * 8)) & 0xFF;
            mmio_write32 (KernelLayout.KB_TAIL, (tail + 1) & 63);
            return v;
        }

        // Modifier state for the last decoded key (bit0 shift, bit1 ctrl,
        // bit2 alt, bit3 super), read by SYS_KEY_MODS so userland can bind
        // Alt+Tab / Super+arrows without modifier-encoded key values.
        public static int modifiers () {
            int m = 0;
            if (kb_shift != 0) m = m | 1;
            if (kb_ctrl != 0) m = m | 2;
            if (kb_alt != 0) m = m | 4;
            if (kb_super != 0) m = m | 8;
            return m;
        }

        // Decodes one scancode. Break codes (bit 7 set) report the same key
        // with pressed = false so a client can see the key go up; modifier
        // state is updated on both edges.
        public static int decode_scancode (int sc, out bool pressed) {
            pressed = (sc & 0x80) == 0;
            if (sc == 0xE0) {
                kb_ext = 1;
                pressed = true;
                return 0;
            }
            int code = sc & 0x7F;
            if (kb_ext != 0) {
                kb_ext = 0;
                switch (code) {
                    case 0x5B: kb_super = pressed ? 1 : 0; return 0;
                    case 0x38: kb_alt = pressed ? 1 : 0; return 0;
                    // Extended keys are reported as KEY_UP/DOWN/LEFT/RIGHT (0x81..0x84)
                    case 0x48: return 0x81;
                    case 0x50: return 0x82;
                    case 0x4B: return 0x83;
                    case 0x4D: return 0x84;
                    case 0x47: return 0x85;
                    case 0x4F: return 0x86;
                    case 0x49: return 0x87;
                    case 0x51: return 0x88;
                    default: return 0;
                }
            }
            switch (code) {
                case 0x2A, 0x36: kb_shift = pressed ? 1 : 0; return 0;
                case 0x1D: kb_ctrl = pressed ? 1 : 0; return 0;
                case 0x38: kb_alt = pressed ? 1 : 0; return 0;
                case 0x01: return 27;
                case 0x1C: return '\n';
                case 0x39: return ' ';
                case 0x0E: return 8;
                case 0x0F: return '\t';
                default: break;
            }
            if (code >= 0x02 && code <= 0x0B) {
                if (kb_shift != 0) {
                    if (code == 0x02) return '!';
                    if (code == 0x03) return '@';
                    if (code == 0x04) return '#';
                    if (code == 0x05) return '$';
                    if (code == 0x06) return '%';
                    if (code == 0x07) return '^';
                    if (code == 0x08) return '&';
                    if (code == 0x09) return '*';
                    if (code == 0x0A) return '(';
                    return ')';
                }
                return (code == 0x0B) ? '0' : ('1' + (code - 0x02));
            }
            int ch = 0;
            if (code == 0x1E) ch = 'a';
            else if (code == 0x30) ch = 'b';
            else if (code == 0x2E) ch = 'c';
            else if (code == 0x20) ch = 'd';
            else if (code == 0x12) ch = 'e';
            else if (code == 0x21) ch = 'f';
            else if (code == 0x22) ch = 'g';
            else if (code == 0x23) ch = 'h';
            else if (code == 0x17) ch = 'i';
            else if (code == 0x24) ch = 'j';
            else if (code == 0x25) ch = 'k';
            else if (code == 0x26) ch = 'l';
            else if (code == 0x32) ch = 'm';
            else if (code == 0x31) ch = 'n';
            else if (code == 0x18) ch = 'o';
            else if (code == 0x19) ch = 'p';
            else if (code == 0x10) ch = 'q';
            else if (code == 0x13) ch = 'r';
            else if (code == 0x1F) ch = 's';
            else if (code == 0x14) ch = 't';
            else if (code == 0x16) ch = 'u';
            else if (code == 0x2F) ch = 'v';
            else if (code == 0x11) ch = 'w';
            else if (code == 0x2D) ch = 'x';
            else if (code == 0x15) ch = 'y';
            else if (code == 0x2C) ch = 'z';
            if (ch != 0)
                return (kb_shift != 0) ? (ch - 32) : ch;
            if (code == 0x0C) return (kb_shift != 0) ? '_' : '-';
            if (code == 0x0D) return (kb_shift != 0) ? '+' : '=';
            if (code == 0x1A) return (kb_shift != 0) ? '{' : '[';
            if (code == 0x1B) return (kb_shift != 0) ? '}' : ']';
            if (code == 0x27) return (kb_shift != 0) ? ':' : ';';
            if (code == 0x28) return (kb_shift != 0) ? '"' : '\'';
            if (code == 0x33) return (kb_shift != 0) ? '<' : ',';
            if (code == 0x34) return (kb_shift != 0) ? '>' : '.';
            if (code == 0x35) return (kb_shift != 0) ? '?' : '/';
            if (code == 0x2B) return (kb_shift != 0) ? '|' : '\\';
            return 0;
        }

        // Console/shell view of the keyboard: presses only. Release codes come
        // back as 0 here and are carried to window clients by SYS_READ_KEY.
        public static int scancode_to_ascii (int sc) {
            bool down = true;
            int k = decode_scancode (sc, out down);
            return down ? k : 0;
        }
    }
}
