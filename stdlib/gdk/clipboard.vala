// Shared clipboard (selection) and cursor shapes for PlanetOS.
using Planet;

namespace Gdk {
    /**
     * Layout of the clipboard block: one 4 KiB header page followed by the
     * UTF-8 text buffer.
     *
     * The compositor allocates it once and exports its address as
     * `PLANET_SEL_SHM`; every client maps the same frames with
     * SYS_MAP_SHARED, so a copy or a paste is a memcpy and no message. The
     * model is the "one clipboard buffer" one (Windows-like) rather than
     * X11's owner-answers-protocol: the text is copied in when it is set, so
     * it survives the copying application exiting.
     */
    public class SharedSelection : Object {
        public const int MAGIC = 0x4C43534F; // "OSCL"
        public const int HDR_BYTES = 4096;
        public const int TEXT_BYTES = 65536;
        public const int BYTES = HDR_BYTES + TEXT_BYTES;
        public const int PAGES = (BYTES + 4095) / 4096;

        public const int OFF_MAGIC = 0;
        public const int OFF_OWNER = 4;   // window id that wrote the text, 0 = none
        public const int OFF_SEQ = 8;     // bumped after every write
        public const int OFF_LEN = 12;    // UTF-8 bytes
        public const int OFF_TEXT = HDR_BYTES;
    }

    /**
     * GdkClipboard-shaped accessor over the shared selection block.
     *
     * `get_default ()` maps the block the compositor exported; the compositor
     * itself uses `for_address ()`, since it already owns the frames. When no
     * block exists (a program running straight from the shell, with no display
     * server) every operation degrades to a local buffer instead of failing.
     */
    public class Clipboard : Object {
        private int addr = 0;
        private int len = 0;
        private int seq = 0;
        private int owner = 0;
        // Used when there is no shared block: copy/paste inside one process.
        private string local_text = "";
        private static Clipboard? shared;
        private static bool shared_probed;

        public Clipboard () {
        }

        // Reads one byte without ever loading past the 4-byte word it belongs
        // to: the text area ends exactly on a page boundary, so a plain
        // 4-byte load at the last byte would touch the next, unmapped page.
        private int read_byte (int blk, int off) {
            int w = Unsafe.peek32 (blk + (off & ~3));
            return (w >> ((off & 3) * 8)) & 0xFF;
        }

        // Wraps a block the caller already has mapped.
        public static Clipboard for_address (int block) {
            var cb = new Clipboard ();
            if (block > 0) {
                cb.addr = block;
                cb.refresh ();
            }
            return cb;
        }

        public static Clipboard? get_default () {
            if (shared_probed)
                return shared;
            shared_probed = true;
            string s = Sys.getenv ("PLANET_SEL_SHM");
            int block = 0;
            for (int i = 0; i < s.length; i++) {
                int c = (int) s[i];
                if (c < '0' || c > '9') {
                    block = 0;
                    break;
                }
                block = block * 10 + (c - '0');
            }
            if (block <= 0)
                return null;
            // The compositor's address is not ours to assume: ask the kernel
            // for a mapping of the frames it granted, exactly like a surface.
            int mapped = Sys.map_shared (block, SharedSelection.PAGES * 4096);
            if (mapped <= 0 && Sys.map_user_at (block, SharedSelection.PAGES * 4096) == 0)
                mapped = block;
            if (mapped <= 0)
                return null;
            var cb = new Clipboard ();
            cb.addr = mapped;
            cb.refresh ();
            if (cb.magic_ok ())
                shared = cb;
            return shared;
        }

        // Drops the cached mapping, so a test can re-probe after the
        // compositor published a new block.
        public static void reset () {
            shared = null;
            shared_probed = false;
        }

        public static void publish (int block) {
            shared = null;
            shared_probed = false;
            if (block > 0)
                Sys.setenv ("PLANET_SEL_SHM", @"$block");
        }

        public bool is_available () {
            return addr > 0;
        }

        private bool magic_ok () {
            return addr > 0 && Unsafe.peek32 (addr + SharedSelection.OFF_MAGIC) == SharedSelection.MAGIC;
        }

        public void refresh () {
            if (addr <= 0)
                return;
            len = Unsafe.peek32 (addr + SharedSelection.OFF_LEN);
            seq = Unsafe.peek32 (addr + SharedSelection.OFF_SEQ);
            owner = Unsafe.peek32 (addr + SharedSelection.OFF_OWNER);
        }

        /** Serial bumped on every write; a paste poller can compare it. */
        public int serial () {
            refresh ();
            return seq;
        }

        /** Window id that put the current text on the clipboard, 0 = nobody. */
        public int selection_owner () {
            refresh ();
            return owner;
        }

        public int text_length () {
            refresh ();
            return len;
        }

        /**
         * Copies `text` into the shared block and claims the selection. Returns
         * false only when the block is full or absent; the caller keeps working
         * either way.
         */
        public bool set_text (string text) {
            if (addr <= 0) {
                local_text = text;
                return true;
            }
            int n = text.length;
            if (n > SharedSelection.TEXT_BYTES - 1)
                n = SharedSelection.TEXT_BYTES - 1;
            for (int i = 0; i < n; i++)
                Unsafe.poke8 (addr + SharedSelection.OFF_TEXT + i, (int) text[i]);
            Unsafe.poke8 (addr + SharedSelection.OFF_TEXT + n, 0);
            Unsafe.poke32 (addr + SharedSelection.OFF_LEN, n);
            Unsafe.mfence ();
            // The sequence is the publication point: a reader that sees the new
            // seq is guaranteed to see the new length and bytes.
            Unsafe.poke32 (addr + SharedSelection.OFF_SEQ,
                           Unsafe.peek32 (addr + SharedSelection.OFF_SEQ) + 1);
            return true;
        }

        /** Same as set_text, recording which window owns the selection. */
        public bool set_text_from (int win_id, string text) {
            if (addr > 0)
                Unsafe.poke32 (addr + SharedSelection.OFF_OWNER, win_id);
            return set_text (text);
        }

        /** Current clipboard text, or null when the clipboard is empty. */
        public string? get_text () {
            if (addr <= 0)
                return (local_text.length > 0) ? local_text : null;
            int n = Unsafe.peek32 (addr + SharedSelection.OFF_LEN);
            if (n <= 0)
                return null;
            if (n > SharedSelection.TEXT_BYTES - 1)
                n = SharedSelection.TEXT_BYTES - 1;
            // One string, not a builder: Gdk has to compile without GLib in the
            // freestanding test, and `substring` is a language builtin.
            int end = 0;
            while (end < n && read_byte (addr, SharedSelection.OFF_TEXT + end) != 0)
                end = end + 1;
            if (end == 0)
                return null;
            var buf = new uint8[end];
            for (int i = 0; i < end; i++)
                buf[i] = (uint8) read_byte (addr, SharedSelection.OFF_TEXT + i);
            return __planc_host_bytes_to_str (buf, end);
        }

        // Convenience for demos and tests: the text or "".
        public string text_or_empty () {
            var t = get_text ();
            return (t != null) ? t : "";
        }
    }

    /**
     * Pointer shape a window asks the compositor to show while the pointer is
     * inside it. The set is deliberately small: each shape has to be drawn by
     * the compositor, and a wrong shape is worse than no shape.
     */
    public class Cursor : Object {
        public const int SHAPE_ARROW = SharedSurface.CURSOR_ARROW;
        public const int SHAPE_IBEAM = SharedSurface.CURSOR_IBEAM;
        public const int SHAPE_HAND = SharedSurface.CURSOR_HAND;
        public const int SHAPE_CROSSHAIR = SharedSurface.CURSOR_CROSSHAIR;
        public const int SHAPE_MOVE = SharedSurface.CURSOR_MOVE;
        public const int SHAPE_WAIT = SharedSurface.CURSOR_WAIT;
        public const int SHAPE_FORBIDDEN = SharedSurface.CURSOR_FORBIDDEN;

        public int shape = SHAPE_ARROW;

        public Cursor (int shape) {
            this.shape = Cursor.clamp_shape (shape);
        }

        public static Cursor? from_name (string name) {
            if (name == "text" || name == "xterm" || name == "ibeam")
                return new Cursor (SHAPE_IBEAM);
            if (name == "pointer" || name == "hand")
                return new Cursor (SHAPE_HAND);
            if (name == "crosshair" || name == "cross")
                return new Cursor (SHAPE_CROSSHAIR);
            if (name == "move" || name == "fleur")
                return new Cursor (SHAPE_MOVE);
            if (name == "wait" || name == "progress")
                return new Cursor (SHAPE_WAIT);
            if (name == "not-allowed" || name == "forbidden")
                return new Cursor (SHAPE_FORBIDDEN);
            if (name == "default" || name == "arrow")
                return new Cursor (SHAPE_ARROW);
            return null;
        }

        public static string name_of (int shape) {
            if (shape == SHAPE_IBEAM)
                return "text";
            if (shape == SHAPE_HAND)
                return "pointer";
            if (shape == SHAPE_CROSSHAIR)
                return "crosshair";
            if (shape == SHAPE_MOVE)
                return "move";
            if (shape == SHAPE_WAIT)
                return "wait";
            if (shape == SHAPE_FORBIDDEN)
                return "not-allowed";
            return "default";
        }

        // Unknown values fall back to the arrow: a client cannot make the
        // compositor chase a shape it does not know how to draw.
        public static int clamp_shape (int shape) {
            if (shape < SHAPE_ARROW || shape > SHAPE_FORBIDDEN)
                return SHAPE_ARROW;
            return shape;
        }
    }
}
