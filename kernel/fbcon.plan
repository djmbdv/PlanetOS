// Framebuffer console (docs/10 §4, item 2).
//
// Under UEFI the firmware hands over a linear framebuffer through Limine and
// there is no VGA text mode, so `print` — which only ever went to COM1 — was
// invisible on a machine without a serial port. This renders the same stream
// on the framebuffer with the 10x20 font the VirtIO-GPU console already uses,
// and honours the real pitch instead of assuming width * 4.
//
// Addresses are 64-bit on purpose. The framebuffer is not guaranteed to land in
// the low identity map or in the MMIO slot: QEMU puts it at 0xFD000000 and
// other machines elsewhere. Three cases: identity (< 1 GiB), the 2 MiB MMIO
// window (0xC0000000..0xFFFFFFFF), and the direct map Limine calls HHDM
// (hhdm + phys) for everything else.

namespace Planet.Kernel {

    [AsmBody(@"
        movzbl (%rdi), %eax
        ret
    ")]
    public extern int fbcon_rd8 (uint64 addr);

    [AsmBody(@"
        mov (%rdi), %eax
        ret
    ")]
    public extern int fbcon_rd32 (uint64 addr);

    [AsmBody(@"
        mov %esi, (%rdi)
        ret
    ")]
    public extern void fbcon_wr32 (uint64 addr, int val);

    public sealed class Fbcon : Object {
        private const int CELL_W = 10;
        private const int CELL_H = 20;
        private const int FG = 0xFFD8DEE9;
        private const int BG = 0xFF0B0F14;

        private static uint64 fb_va = 0;
        private static int fb_width = 0;
        private static int fb_height = 0;
        private static int fb_pitch = 0;
        private static int cols = 0;
        private static int rows = 0;
        private static int cur_row = 0;
        private static int cur_col = 0;
        private static int esc = 0;
        private static int ready = 0;
        private static int via_hhdm = 0;
        // Stashed by the boot path and installed from main () once the IDT is
        // up, so a bad address is a reported fault and not a triple fault.
        private static int pend_ready = 0;
        private static uint64 pend_hhdm = 0;
        private static uint64 pend_pa = 0;
        private static int pend_w = 0;
        private static int pend_h = 0;
        private static int pend_pitch = 0;
        private static int pend_bpp = 0;

        public static void stash (uint64 hhdm, uint64 pa, int w, int h, int pitch, int bpp) {
            pend_hhdm = hhdm;
            pend_pa = pa;
            pend_w = w;
            pend_h = h;
            pend_pitch = pitch;
            pend_bpp = bpp;
            pend_ready = 1;
        }

        public static void install () {
            if (pend_ready == 0) {
                print ("fbcon:ready=0 no-framebuffer\n");
                return;
            }
            if (init (pend_hhdm, pend_pa, pend_w, pend_h, pend_pitch, pend_bpp))
                self_test ();
            else
                print ("fbcon:ready=0 unsupported-framebuffer\n");
        }

        public static bool is_ready () { return ready != 0; }
        public static int width () { return fb_width; }
        public static int height () { return fb_height; }
        public static int via_hhdm_mode () { return via_hhdm; }

        public static bool init (uint64 hhdm, uint64 pa, int w, int h, int pitch, int bpp) {
            if (pa == 0 || w < CELL_W || h < CELL_H || bpp != 32)
                return false;
            if (pitch < w * 4)
                return false;
            uint64 va = pa;
            via_hhdm = 0;
            if (pa >= 0x40000000) {
                if (pa >= 0xC0000000 && pa < 0x100000000) {
                    Vmm.map_mmio_2m ((int) pa);
                } else {
                    if (hhdm == 0)
                        return false;
                    va = hhdm + pa;
                    via_hhdm = 1;
                }
            }
            fb_va = va;
            fb_width = w;
            fb_height = h;
            fb_pitch = pitch;
            cols = w / CELL_W;
            rows = h / CELL_H;
            cur_row = 0;
            cur_col = 0;
            esc = 0;
            ready = 1;
            clear ();
            return true;
        }

        private static uint64 pixel_addr (int x, int y) {
            return fb_va + (uint64) (y * fb_pitch + x * 4);
        }

        public static void clear () {
            if (ready == 0)
                return;
            int y = 0;
            while (y < fb_height) {
                uint64 row = pixel_addr (0, y);
                int x = 0;
                while (x < fb_width) {
                    fbcon_wr32 (row + (uint64) (x * 4), BG);
                    x = x + 1;
                }
                y = y + 1;
            }
            cur_row = 0;
            cur_col = 0;
        }

        private static void draw_cell (int row, int col, int ch) {
            int x0 = col * CELL_W;
            int y0 = row * CELL_H;
            int glyph = ch & 0xFF;
            int q = 0;
            while (q < 7) {
                int packed = ConsoleFont.pack (glyph, q);
                int r = 0;
                while (r < 3) {
                    int py = y0 + q * 3 + r;
                    if (py >= y0 + CELL_H)
                        break;
                    int rbits = (packed >> (r * 20)) & 0xFFFFF;
                    uint64 line = pixel_addr (x0, py);
                    int c = 0;
                    while (c < CELL_W) {
                        int lvl = (rbits >> ((CELL_W - 1 - c) * 2)) & 3;
                        if (lvl != 0)
                            fbcon_wr32 (line + (uint64) (c * 4), (lvl == 3) ? FG : BG);
                        c = c + 1;
                    }
                    r = r + 1;
                }
                q = q + 1;
            }
        }

        private static void clear_row (int row) {
            int y = row * CELL_H;
            int yend = y + CELL_H;
            while (y < yend && y < fb_height) {
                uint64 line = pixel_addr (0, y);
                int x = 0;
                while (x < cols * CELL_W) {
                    fbcon_wr32 (line + (uint64) (x * 4), BG);
                    x = x + 1;
                }
                y = y + 1;
            }
        }

        private static void scroll () {
            int y = CELL_H;
            int limit = rows * CELL_H;
            while (y < limit) {
                uint64 dst = pixel_addr (0, y - CELL_H);
                uint64 src = pixel_addr (0, y);
                int x = 0;
                while (x < cols * CELL_W) {
                    fbcon_wr32 (dst + (uint64) (x * 4), fbcon_rd32 (src + (uint64) (x * 4)));
                    x = x + 1;
                }
                y = y + 1;
            }
            clear_row (rows - 1);
            cur_row = rows - 1;
        }

        private static void newline () {
            cur_col = 0;
            cur_row = cur_row + 1;
            if (cur_row >= rows)
                scroll ();
        }

        public static void putc (int b) {
            if (ready == 0)
                return;
            if (esc == 1) {
                if (b == '[')
                    esc = 2;
                else
                    esc = 0;
                return;
            }
            if (esc == 2) {
                if (b >= 0x40 && b <= 0x7E)
                    esc = 0;
                return;
            }
            if (b == 27) {
                esc = 1;
                return;
            }
            if (b == '\n') {
                newline ();
                return;
            }
            if (b == '\r') {
                cur_col = 0;
                return;
            }
            if (b == 8) {
                if (cur_col > 0) {
                    cur_col = cur_col - 1;
                    draw_cell (cur_row, cur_col, ' ');
                }
                return;
            }
            if (b == '\t') {
                int stop = (cur_col / 4 + 1) * 4;
                while (cur_col < stop && cur_col < cols) {
                    draw_cell (cur_row, cur_col, ' ');
                    cur_col = cur_col + 1;
                }
                return;
            }
            if (b < 32)
                return;
            draw_cell (cur_row, cur_col, b);
            cur_col = cur_col + 1;
            if (cur_col >= cols)
                newline ();
        }

        public static void write_bytes (uint64 ptr, int len) {
            if (ready == 0)
                return;
            int i = 0;
            while (i < len) {
                putc (fbcon_rd8 (ptr + (uint64) i));
                i = i + 1;
            }
        }

        public static void write_string (string s) {
            if (ready == 0)
                return;
            int i = 0;
            while (i < s.length) {
                putc (s[i]);
                i = i + 1;
            }
        }

        // Counts non-background pixels in a rectangle; the boot self test turns
        // "the console drew something" into a number.
        public static int lit_pixels (int x, int y, int w, int h) {
            if (ready == 0)
                return 0;
            int lit = 0;
            int yy = y;
            while (yy < y + h && yy < fb_height) {
                int xx = x;
                while (xx < x + w && xx < fb_width) {
                    if (fbcon_rd32 (pixel_addr (xx, yy)) != BG)
                        lit = lit + 1;
                    xx = xx + 1;
                }
                yy = yy + 1;
            }
            return lit;
        }

        public static void self_test () {
            if (ready == 0) {
                print ("fbcon:ok=0 no-framebuffer\n");
                return;
            }
            clear ();
            write_string ("PLANETOS");
            int lit = lit_pixels (0, 0, CELL_W * 8, CELL_H);
            print (@"fbcon:ok=$(lit > 8 ? 1 : 0) cols=$cols rows=$rows lit=$lit hhdm=$via_hhdm\n");
            clear ();
        }
    }

    // Called from `__planet_console_write` (planetrt/serial.vala) after the
    // COM1 path, so every `print` reaches both consoles.
    public void __planet_console_tap (uint64 ptr, int len) {
        Fbcon.write_bytes (ptr, len);
    }
}
