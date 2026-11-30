// Pure-Vala Gdk.Window framebuffer/compositor surface and input polling for PlanetOS.

using Planet;

namespace Gdk {
    using Cairo;

    [AsmBody(@"
        # __gdk_copy_dwords(dst in rdi, src in rsi, count in rdx)
        mov %rdx, %rcx
        test %rcx, %rcx
        jle _gcd_done
    _gcd_sse:
        cmp $4, %rcx
        jb _gcd_tail
        .byte 0xf3, 0x0f, 0x6f, 0x06
        .byte 0xf3, 0x0f, 0x7f, 0x07
        add $16, %rsi
        add $16, %rdi
        sub $4, %rcx
        jmp _gcd_sse
    _gcd_tail:
        test %rcx, %rcx
        jle _gcd_done
        .byte 0xf3, 0xa5
    _gcd_done:
        ret
    ")]
    private extern void __gdk_copy_dwords (int dst, int src, int count);

    /**
     * Layout of the compositor shared window block (PLANET_WIN_SHM).
     *
     * One 4 KiB header page followed by one or two ARGB pixel planes. The
     * compositor owns the memory: it allocates the frames and exports the base
     * address, and the client asks the kernel (Sys.map_shared) for its own
     * address for those frames, so nothing depends on where the compositor
     * allocated them. The client writes the pixels straight into a plane, so a
     * frame costs no copy.
     *
     * Double buffering: when the block is big enough for two planes the client
     * alternates planes per frame and waits for OFF_FB_ACK before reusing one,
     * so the compositor never reads a plane the client is still drawing into
     * (that was the source of the tearing with a single plane). OFF_PLANES is
     * 1 for blocks that only fit one plane, and then the client simply keeps
     * drawing into plane 0.
     */
    public class SharedSurface : Object {
        public const int MAGIC = 0x4D48534F; // "OSHM"
        public const int HDR_BYTES = 4096;
        // 16 MiB is the kernel's per-call frame budget (SYS_ALLOC_PAGE).
        public const int MAX_PAGES = 4096;

        public const int OFF_MAGIC = 0;
        public const int OFF_WIDTH = 4;
        public const int OFF_HEIGHT = 8;
        public const int OFF_SEQ = 12;      // client: newest published frame
        public const int OFF_FB_ACK = 16;   // compositor: newest frame it drew
        public const int OFF_PLANES = 20;   // 1 or 2 pixel planes in the block
        public const int OFF_PLANE = 24;    // plane holding the newest frame
        public const int OFF_DCOUNT = 28;   // damage rectangles in that frame
        public const int OFF_DX = 32;
        public const int OFF_DY = 36;
        public const int OFF_DW = 40;
        public const int OFF_DH = 44;
        // Up to four damage rectangles per published frame; rectangle 0 uses the
        // offsets above, rectangles 1..3 follow.
        public const int OFF_RECT1 = 48;
        public const int MAX_RECTS = 4;
        // Title: the client bumps OFF_TITLE_SEQ after writing OFF_TITLE_LEN
        // bytes of UTF-8 into the fixed buffer, so the compositor only copies
        // when it actually changed.
        public const int OFF_TITLE_SEQ = 96;
        public const int OFF_TITLE_LEN = 100;
        public const int OFF_TITLE = 104;
        public const int TITLE_BYTES = 56;
        // Size negotiation, all window-local pixels; 0 means "no limit".
        public const int OFF_MIN_W = 160;
        public const int OFF_MIN_H = 164;
        public const int OFF_MAX_W = 168;
        public const int OFF_MAX_H = 172;
        // Client -> compositor requests.
        public const int OFF_FLAGS = 176;
        public const int OFF_REQ_W = 180;
        public const int OFF_REQ_H = 184;
        // Input ring. The compositor writes a slot and then bumps OFF_EV_SEQ; the
        // client copies up to that sequence and acknowledges with OFF_EV_ACK, so
        // the two ends never need a syscall to exchange an event.
        public const int OFF_EV_SEQ = 188;
        public const int OFF_EV_ACK = 192;
        public const int OFF_EV_SLOT = 196;
        public const int EV_SLOTS = 128;
        public const int EV_WORDS = 4;      // type, p1, p2, p3
        // HiDPI and window identity. The compositor writes OFF_SCALE and
        // OFF_WIN_ID when it maps the window; the client publishes its parent
        // (0 = none) and whether it is modal, which the compositor reads in
        // sync_client_state before it routes input.
        // These live after the event ring (196 + 128 * 16 = 2244) so they can
        // never alias a slot payload; the header page has room up to 4096.
        public const int OFF_SCALE = 2248;     // device pixels per logical pixel
        public const int OFF_WIN_ID = 2252;    // this window's compositor id
        public const int OFF_PARENT = 2256;    // transient parent id, 0 = none
        public const int OFF_MODAL = 2260;     // 1 = modal dialog
        public const int OFF_TYPE = 2264;      // 0 normal, 1 dialog, 2 menu
        // Bumped on every queued event, including motion coalesced into an
        // existing slot. The client sleeps on this word: it changes exactly when
        // there is something new to read.
        public const int OFF_EV_WAKE = 2268;
        // Cursor shape the client wants while the pointer is over its window.
        // 0 is the default arrow, so a client that never sets it keeps the
        // arrow the compositor draws.
        public const int OFF_CURSOR = 2272;
        // Notification text: the client bumps OFF_NOTIFY_SEQ after writing
        // OFF_NOTIFY_LEN bytes into the fixed buffer, and the compositor shows
        // a toast for a few seconds. The client never waits for it, so an app
        // cannot be blocked by the display server.
        public const int OFF_NOTIFY_SEQ = 2276;
        public const int OFF_NOTIFY_LEN = 2280;
        public const int OFF_NOTIFY_TEXT = 2284;
        public const int NOTIFY_BYTES = 120;
        // Application id (the GApplication id). It is how the shell, the dock
        // and any launcher group windows by application instead of by title.
        public const int OFF_APP_LEN = 2408;
        public const int OFF_APP_ID = 2412;
        public const int APP_ID_BYTES = 64;

        // Cursor shapes (OFF_CURSOR), matching Gdk.Cursor.
        public const int CURSOR_ARROW = 0;
        public const int CURSOR_IBEAM = 1;
        public const int CURSOR_HAND = 2;
        public const int CURSOR_CROSSHAIR = 3;
        public const int CURSOR_MOVE = 4;
        public const int CURSOR_WAIT = 5;
        public const int CURSOR_FORBIDDEN = 6;

        // Futex words the client parks on: OFF_EV_SEQ for input and OFF_FB_ACK
        // for the double-buffer flip. SYS_WAIT_ADDR/SYS_WAKE_ADDR in the kernel
        // make those waits real sleeps instead of polls.

        // Client -> compositor request bits (OFF_FLAGS).
        public const int FLAG_CLOSE = 1;
        public const int FLAG_RESIZE = 2;
        // The client started a text drag: the payload is already in the
        // clipboard block, so the compositor only has to track the pointer and
        // deliver EV_DROP to whatever window it is released over.
        public const int FLAG_DRAG_BEGIN = 4;

        // Compositor -> client events (slot word 0).
        public const int EV_KEY = 1;
        public const int EV_PRESS = 2;
        public const int EV_RELEASE = 3;
        public const int EV_MOTION = 4;
        public const int EV_SCROLL = 5;
        public const int EV_ENTER = 6;
        public const int EV_LEAVE = 7;
        public const int EV_FOCUS_IN = 8;
        public const int EV_FOCUS_OUT = 9;
        // The compositor asks the client to close (p1 = reason); the client
        // answers by running its own close path so `close_request` handlers and
        // file flush work still run.
        public const int EV_CLOSE = 10;
        // A drag payload was released over this window (p1, p2 = local logical
        // coordinates). The text itself is in the shared clipboard block, so a
        // drop costs one event and no copy.
        public const int EV_DROP = 11;
        // The compositor re-allocated this window's surface: p1 = the new
        // block, p2/p3 = its device width/height. The client maps the new block
        // and repaints in full; the scale is in the new block's own header.
        public const int EV_CONFIGURE = 12;

        public static int pixel_offset () {
            return HDR_BYTES;
        }

        // Byte offset of `plane` inside a `w` x `h` block.
        public static int pixel_offset_for (int w, int h, int plane) {
            if (plane <= 0)
                return HDR_BYTES;
            return HDR_BYTES + plane * w * h * 4;
        }

        public static int ev_slot (int idx) {
            return OFF_EV_SLOT + idx * EV_WORDS * 4;
        }

        public static int rect_off (int idx) {
            return (idx == 0) ? OFF_DX : OFF_RECT1 + (idx - 1) * 16;
        }

        public static int bytes_for (int w, int h) {
            return bytes_for_planes (w, h, 1);
        }

        public static int bytes_for_planes (int w, int h, int planes) {
            if (w <= 0 || h <= 0 || w > Window.MAX_DIM || h > Window.MAX_DIM)
                return 0;
            if (planes < 1)
                planes = 1;
            int64 total = (int64) HDR_BYTES + (int64) planes * (int64) w * (int64) h * 4;
            if (total > 0x7FFFFFFF)
                return 0;
            return (int) total;
        }

        public static int pages_for (int w, int h) {
            return pages_for_planes (w, h, 1);
        }

        public static int pages_for_planes (int w, int h, int planes) {
            int bytes = bytes_for_planes (w, h, planes);
            if (bytes <= 0)
                return 0;
            return (bytes + 4095) / 4096;
        }

        // Planes a block can hold within the kernel's 1024-page allocation
        // budget: 2 (double buffered) when it fits, otherwise 1.
        public static int max_planes (int w, int h) {
            if (pages_for_planes (w, h, 2) <= MAX_PAGES && bytes_for_planes (w, h, 2) > 0)
                return 2;
            if (pages_for_planes (w, h, 1) <= MAX_PAGES)
                return 1;
            return 0;
        }
    }

    /**
     * Window backed by either the kernel linear framebuffer or a compositor
     * shared surface. The compositor block is the only compositing transport:
     * there is no file fallback, so a client either gets a shared surface or
     * runs standalone on the framebuffer.
     */
    public class Window : Object {
        public const int MIN_DIM = 1;
        public const int MAX_DIM = 8192;

        public int width { get; private set; }
        public int height { get; private set; }
        public ImageSurface surface { get; private set; }
        public int comp_shm = 0;
        // Device pixels per logical pixel. 1 for the framebuffer and for an
        // unscaled compositor block; the compositor writes it into the header.
        public int scale = 1;
        public bool closed { get; private set; }
        private int comp_shm_seq = 0;
        private int shm_px = 0;
        // Previous plane, kept for the duration of a partial repaint so
        // carry_rect() can copy just the damage.
        private int prev_px = 0;
        private int planes = 1;
        private int plane = 0;
        private bool frame_open = false;
        private int last_title_seq = 0;
        // Set when the compositor handed this window a new surface, so the
        // toolkit knows to rebuild its context and repaint everything.
        private bool reconfigured = false;
        private int shm_bytes = 0;

        private int mouse_buf = 0;
        private int last_mx = -1;
        private int last_my = -1;
        private int last_mb = 0;
        private int last_wheel = 0;
        private int32[] ev_q;
        private int16 ev_q_len = 0;
        private int16 ev_q_pos = 0;

        private int cur_x = 0;
        private int cur_y = 0;
        private int cur_mask = 0;
        private int cur_wheel = 0;

        // Plane count for a block: what the compositor said, or the best the
        // budget allows when it said nothing (an older compositor).
        private static int parse_planes (string s, int dev_w, int dev_h) {
            int v = 0;
            if (s.length > 0) {
                for (int i = 0; i < s.length; i++) {
                    int c = (int) s[i];
                    if (c < '0' || c > '9') {
                        v = 0;
                        break;
                    }
                    v = v * 10 + (c - '0');
                }
            }
            if (v >= 1 && v <= 2)
                return v;
            int m = SharedSurface.max_planes (dev_w, dev_h);
            return (m > 0) ? m : 1;
        }

        private static int clamp_dim (int d) {
            if (d < MIN_DIM) return MIN_DIM;
            if (d > MAX_DIM) return MAX_DIM;
            return d;
        }

        public Window (int w, int h) {
            scale = 1;
            width = clamp_dim (w);
            height = clamp_dim (h);
            closed = false;
            surface = new ImageSurface (Format.ARGB32, width, height);
            mouse_buf = Sys.alloc_pages (1);
        }

        /**
         * Shared-surface client: attaches the block the compositor allocated and
         * draws straight into its pixel buffer. A block that cannot be mapped or
         * that is not an OSHM block leaves the window invalid.
         */
        public Window.compositor_shared (int w, int h, int shm_base) {
            int logical_w = clamp_dim (w);
            int logical_h = clamp_dim (h);
            closed = false;
            ev_q = new int32[SharedSurface.EV_SLOTS * 4];
            // The scale is needed to size the mapping, and the header cannot be
            // read before it is mapped, so the compositor also exports it.
            int env_scale = 1;
            string ss = Sys.getenv ("PLANET_WIN_SCALE");
            if (ss.length > 0) {
                int v = 0;
                for (int i = 0; i < ss.length; i++) {
                    int c = (int) ss[i];
                    if (c < '0' || c > '9') {
                        v = 0;
                        break;
                    }
                    v = v * 10 + (c - '0');
                }
                if (v >= 1 && v <= 4)
                    env_scale = v;
            }
            scale = env_scale;
            int dev_w = logical_w * scale;
            int dev_h = logical_h * scale;
            int px = 0;
            // The compositor allocates two planes when it can and one when the
            // frame pool cannot serve that much contiguously, so it exports the
            // count instead of letting the client guess and map past its block.
            int want = parse_planes (Sys.getenv ("PLANET_WIN_PLANES"), dev_w, dev_h);
            int bytes = SharedSurface.bytes_for_planes (dev_w, dev_h, want);
            // The block lives wherever the compositor allocated it, which is
            // nothing the client can predict: ask the kernel for a client-side
            // address instead of mapping the compositor's own address.
            int mapped_base = 0;
            if (shm_base > 0 && bytes > 0) {
                mapped_base = Sys.map_shared (shm_base, bytes);
                if (mapped_base <= 0 && Sys.map_user_at (shm_base, bytes) == 0)
                    mapped_base = shm_base;
                if (mapped_base > 0)
                    shm_bytes = bytes;
            }
            if (mapped_base > 0 && Unsafe.peek32 (mapped_base + SharedSurface.OFF_MAGIC) == SharedSurface.MAGIC) {
                // The header is authoritative once the block is readable.
                int hs = Unsafe.peek32 (mapped_base + SharedSurface.OFF_SCALE);
                if (hs >= 1 && hs <= 4)
                    scale = hs;
                dev_w = logical_w * scale;
                dev_h = logical_h * scale;
                int p = Unsafe.peek32 (mapped_base + SharedSurface.OFF_PLANES);
                planes = (p >= 2) ? 2 : 1;
                plane = 0;
                shm_px = mapped_base + SharedSurface.pixel_offset ();
                px = shm_px;
                comp_shm = mapped_base;
                comp_shm_seq = Unsafe.peek32 (mapped_base + SharedSurface.OFF_SEQ);
                // Frame 1 is drawn into plane 0, so record that now: the
                // compositor reads OFF_PLANE for every published frame.
                Unsafe.poke32 (mapped_base + SharedSurface.OFF_PLANE, 0);
            }
            // `width`/`height` are the device size, which is what the toolkit
            // lays out and paints into; `logical_w/h` is what the compositor
            // shows, `scale` times smaller.
            width = dev_w;
            height = dev_h;
            surface = new ImageSurface.wrap (px, dev_w, dev_h);
        }

        ~Window () {
            close ();
        }

        public bool is_valid () {
            return !closed && surface != null && surface.buf_addr != 0;
        }

        // True when the pixels live in a compositor surface, so the window must
        // not draw its own cursor nor touch the kernel framebuffer.
        public bool composited () {
            return comp_shm != 0;
        }

        public Context create_cairo_context () {
            return new Context (surface);
        }

        public int logical_w () { return width / scale; }
        public int logical_h () { return height / scale; }

        /** Compositor window id, 0 for a standalone framebuffer window. */
        public int window_id () {
            if (comp_shm == 0)
                return 0;
            return Unsafe.peek32 (comp_shm + SharedSurface.OFF_WIN_ID);
        }

        /**
         * Marks the window transient for `parent` and optionally modal. A modal
         * window takes all input until it closes: the compositor refuses to
         * focus or click anything outside its chain. Sizes are logical pixels.
         */
        public void set_transient_for (int parent, bool modal) {
            if (comp_shm == 0)
                return;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_PARENT, parent);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_MODAL, modal ? 1 : 0);
            Unsafe.mfence ();
        }

        /** Window kind hint used by the compositor's frame drawing. */
        public void set_window_type (int t) {
            if (comp_shm == 0)
                return;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_TYPE, t);
        }

        /**
         * Cursor shape shown while the pointer is over this window
         * (Gdk.Cursor.SHAPE_*). The compositor switches at the window
         * boundary, so a text view can show an I-beam without an event per
         * pointer sample.
         */
        public void set_cursor (int shape) {
            if (comp_shm == 0 || shape < 0)
                return;
            if (Unsafe.peek32 (comp_shm + SharedSurface.OFF_CURSOR) == shape)
                return;
            Unsafe.mfence ();
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_CURSOR, shape);
        }

        public int cursor_shape () {
            if (comp_shm == 0)
                return SharedSurface.CURSOR_ARROW;
            return Unsafe.peek32 (comp_shm + SharedSurface.OFF_CURSOR);
        }

        /**
         * Publishes the application id (the GApplication id of the program
         * owning this window). The compositor and the dock group windows by it,
         * which is what turns a pile of titles into applications.
         */
        public void set_application_id (string id) {
            if (comp_shm == 0)
                return;
            int len = id.length;
            if (len > SharedSurface.APP_ID_BYTES)
                len = SharedSurface.APP_ID_BYTES;
            for (int i = 0; i < len; i++)
                Unsafe.poke8 (comp_shm + SharedSurface.OFF_APP_ID + i, (int) id[i]);
            Unsafe.poke8 (comp_shm + SharedSurface.OFF_APP_ID + len, 0);
            Unsafe.mfence ();
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_APP_LEN, len);
        }

        /**
         * Shows a desktop toast. The text is copied into the header and the
         * sequence bumped, so the call never blocks on the compositor: a busy
         * or paused display server costs a dropped toast, never a frozen app.
         */
        public void send_notification (string text) {
            if (comp_shm == 0)
                return;
            int len = text.length;
            if (len > SharedSurface.NOTIFY_BYTES)
                len = SharedSurface.NOTIFY_BYTES;
            for (int i = 0; i < len; i++)
                Unsafe.poke8 (comp_shm + SharedSurface.OFF_NOTIFY_TEXT + i, (int) text[i]);
            Unsafe.poke8 (comp_shm + SharedSurface.OFF_NOTIFY_TEXT + len, 0);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_NOTIFY_LEN, len);
            Unsafe.mfence ();
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_NOTIFY_SEQ,
                           Unsafe.peek32 (comp_shm + SharedSurface.OFF_NOTIFY_SEQ) + 1);
        }

        /**
         * Starts a text drag: the payload goes into the shared clipboard block
         * and the compositor then tracks the pointer until the button is
         * released over another window, which receives EV_DROP.
         */
        public bool begin_drag (string text) {
            if (comp_shm == 0)
                return false;
            var cb = Clipboard.get_default ();
            if (cb == null)
                return false;
            if (!((!) cb).set_text_from (window_id (), text))
                return false;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_FLAGS,
                           Unsafe.peek32 (comp_shm + SharedSurface.OFF_FLAGS)
                           | SharedSurface.FLAG_DRAG_BEGIN);
            return true;
        }

        /**
         * Parks the process until the compositor writes an input event (or
         * `timeout_ms` elapses). Uses SYS_WAIT_ADDR on the ring sequence word,
         * so an idle client sleeps instead of spinning; the compositor wakes it
         * with SYS_WAKE_ADDR in push_ext_event. Passing the value just observed
         * closes the lost-wakeup window: if an event arrived in between, the
         * kernel returns at once because the word changed.
         */
        public void wait_events (int timeout_ms) {
            if (comp_shm == 0) {
                // Nothing to sleep on without a compositor: do not turn the
                // caller's idle path into a busy loop.
                Sys.sleep_ms (timeout_ms);
                return;
            }
            int addr = comp_shm + SharedSurface.OFF_EV_WAKE;
            Sys.wait_addr_at (addr, Unsafe.peek32 (addr), timeout_ms);
        }

        /**
         * The wake word value to remember before draining the input ring. Pass
         * it to wait_events_since(): if the compositor queued an event while
         * the ring was being read, the word already differs and the wait
         * returns at once instead of sleeping through it.
         */
        public int event_wake () {
            if (comp_shm == 0)
                return 0;
            return Unsafe.peek32 (comp_shm + SharedSurface.OFF_EV_WAKE);
        }

        public void wait_events_since (int seen_wake, int timeout_ms) {
            if (comp_shm == 0) {
                Sys.sleep_ms (timeout_ms);
                return;
            }
            Sys.wait_addr_at (comp_shm + SharedSurface.OFF_EV_WAKE, seen_wake, timeout_ms);
        }

        /**
         * Opens a frame: with two planes, waits until the compositor finished
         * the frame before the last one published and switches to the other
         * plane, so painting never races the compositor's blit. Returns true
         * when `surface` changed and the caller must rebuild its Cairo context.
         *
         * A partial repaint only redraws its damage, so the new plane has to
         * start as a copy of the last complete frame; otherwise the untouched
         * area would show the frame from two flips ago. The caller copies with
         * carry_rect(), one damage rectangle at a time, so a keystroke does not
         * memcpy the whole surface.
         */
        public bool begin_frame (bool full_repaint = true) {
            if (comp_shm == 0 || frame_open)
                return false;
            frame_open = true;
            if (planes < 2)
                return false;
            int seq = Unsafe.peek32 (comp_shm + SharedSurface.OFF_SEQ);
            if (seq > 0) {
                // Wait until the compositor has drawn the last published frame
                // before publishing the next one. The header carries only one
                // frame's damage, so letting two frames be in flight would drop
                // the older frame's rectangles; it is also what frees the plane.
                // Bounded, so a paused or fully occluded compositor costs
                // latency and never a freeze.
                int ack_addr = comp_shm + SharedSurface.OFF_FB_ACK;
                int guard = 0;
                while (Unsafe.peek32 (ack_addr) < seq) {
                    if (guard++ >= 50)
                        break;
                    Sys.wait_addr_at (ack_addr, Unsafe.peek32 (ack_addr), 16);
                }
            }
            // Frame N is drawn into plane (N - 1) & 1, i.e. the plane of the
            // frame that is `seq` after the last published one. Frame 1 is the
            // first draw, and it lands in plane 0 as the block header says.
            int want = seq & 1;
            if (want == plane)
                return false;
            prev_px = full_repaint ? 0 : surface.buf_addr;
            plane = want;
            int px = shm_px + plane * width * height * 4;
            surface = new ImageSurface.wrap (px, width, height);
            return true;
        }

        /**
         * Copies one rectangle of the previous plane into the current one after
         * a flip. Only used by partial repaints; the rect is clamped to the
         * surface so a caller's rounding cannot walk outside the plane.
         */
        public void carry_rect (int cx, int cy, int cw, int ch) {
            if (prev_px == 0 || comp_shm == 0 || planes < 2)
                return;
            if (cx < 0) {
                cw += cx;
                cx = 0;
            }
            if (cy < 0) {
                ch += cy;
                cy = 0;
            }
            if (cx + cw > width)
                cw = width - cx;
            if (cy + ch > height)
                ch = height - cy;
            if (cw <= 0 || ch <= 0)
                return;
            int dst = surface.buf_addr;
            for (int row = 0; row < ch; row++)
                __gdk_copy_dwords (dst + (cy + row) * width * 4 + cx * 4,
                                   prev_px + (cy + row) * width * 4 + cx * 4, cw);
        }

        // Ends the frame begun by begin_frame (present already did the flip).
        private void end_frame () {
            frame_open = false;
            prev_px = 0;
        }

        public int current_plane () { return plane; }
        public int plane_count () { return planes; }

        /**
         * True once after the compositor replaced this window's surface (a
         * maximize, a restore or a negotiated resize). The caller must rebuild
         * its Cairo context from `surface` and repaint the whole window.
         */
        public bool take_reconfigure () {
            bool r = reconfigured;
            reconfigured = false;
            return r;
        }

        /**
         * Maps the surface the compositor handed over in EV_CONFIGURE and
         * switches this window to it. The old view is unmapped, so the frames
         * can be reused without leaving a stale alias behind. Returns false
         * when the new block cannot be mapped, in which case the window keeps
         * drawing into the old one.
         */
        private bool apply_configure (int new_base, int dev_w, int dev_h) {
            if (new_base <= 0 || dev_w <= 0 || dev_h <= 0
                || dev_w > MAX_DIM || dev_h > MAX_DIM)
                return false;
            // Bit 30 of the address word carries the plane count the compositor
            // actually allocated, so the client maps exactly that block.
            int want = ((new_base >> 30) & 3);
            new_base = new_base & 0x3FFFFFFF;
            if (want < 1 || want > 2) {
                int m = SharedSurface.max_planes (dev_w, dev_h);
                want = (m > 0) ? m : 1;
            }
            int bytes = SharedSurface.bytes_for_planes (dev_w, dev_h, want);
            if (bytes <= 0)
                return false;
            int mapped = Sys.map_shared (new_base, bytes);
            if (mapped <= 0 && Sys.map_user_at (new_base, bytes) == 0)
                mapped = new_base;
            if (mapped <= 0)
                return false;
            if (Unsafe.peek32 (mapped + SharedSurface.OFF_MAGIC) != SharedSurface.MAGIC) {
                Sys.unmap_shared (mapped, bytes);
                return false;
            }
            int old_shm = comp_shm;
            int old_bytes = shm_bytes;
            int hs = Unsafe.peek32 (mapped + SharedSurface.OFF_SCALE);
            scale = (hs >= 1 && hs <= 4) ? hs : 1;
            width = dev_w;
            height = dev_h;
            int p = Unsafe.peek32 (mapped + SharedSurface.OFF_PLANES);
            planes = (p >= 2) ? 2 : 1;
            plane = 0;
            comp_shm = mapped;
            shm_bytes = bytes;
            shm_px = mapped + SharedSurface.pixel_offset ();
            comp_shm_seq = 0;
            prev_px = 0;
            frame_open = false;
            ev_q_len = 0;
            ev_q_pos = 0;
            surface = new ImageSurface.wrap (shm_px, dev_w, dev_h);
            // The old block belongs to the compositor; only this process's
            // view of it is dropped, and only after the new one is usable.
            if (old_shm > 0 && old_bytes > 0)
                Sys.unmap_shared (old_shm, old_bytes);
            reconfigured = true;
            return true;
        }

        /** Window title shown by the compositor's title bar. */
        public void set_title (string t) {
            if (comp_shm == 0)
                return;
            int len = t.length;
            if (len > SharedSurface.TITLE_BYTES)
                len = SharedSurface.TITLE_BYTES;
            for (int i = 0; i < len; i++)
                Unsafe.poke8 (comp_shm + SharedSurface.OFF_TITLE + i, (int) t[i]);
            // NUL terminator so the compositor can stop at it.
            Unsafe.poke8 (comp_shm + SharedSurface.OFF_TITLE + len, 0);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_TITLE_LEN, len);
            Unsafe.mfence ();
            last_title_seq = last_title_seq + 1;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_TITLE_SEQ, last_title_seq);
        }

        /** Advertised size limits; 0 means "no limit". */
        public void set_size_limits (int min_w, int min_h, int max_w, int max_h) {
            if (comp_shm == 0)
                return;
            // The compositor lays out in logical pixels, the toolkit measures in
            // device pixels.
            int s = scale;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_MIN_W, min_w / s);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_MIN_H, min_h / s);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_MAX_W, max_w / s);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_MAX_H, max_h / s);
        }

        /** Asks the compositor for a new surface size (pixels, window-local). */
        public void request_resize (int w, int h) {
            if (comp_shm == 0)
                return;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_REQ_W, clamp_dim (w) / scale);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_REQ_H, clamp_dim (h) / scale);
            Unsafe.mfence ();
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_FLAGS,
                           Unsafe.peek32 (comp_shm + SharedSurface.OFF_FLAGS)
                           | SharedSurface.FLAG_RESIZE);
        }

        /** Asks the compositor to close this window. */
        public void request_close () {
            if (comp_shm == 0)
                return;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_FLAGS,
                           Unsafe.peek32 (comp_shm + SharedSurface.OFF_FLAGS)
                           | SharedSurface.FLAG_CLOSE);
        }

        // True when the compositor asked the client to close (EV_CLOSE). The
        // client runs its own close path so `close_request` still fires.
        private bool close_requested = false;
        public bool take_close_request () {
            bool c = close_requested;
            close_requested = false;
            return c;
        }

        // Publishes a damage rectangle. The pixels are already in the shared
        // buffer, so this only records the rect and bumps the sequence number,
        // which the compositor reads as "frame N is complete".
        private void publish_shared (int dx, int dy, int dw, int dh) {
            if (comp_shm == 0)
                return;
            if (dx < 0) {
                dw = dw + dx;
                dx = 0;
            }
            if (dy < 0) {
                dh = dh + dy;
                dy = 0;
            }
            if (dx + dw > width)
                dw = width - dx;
            if (dy + dh > height)
                dh = height - dy;
            if (dw <= 0 || dh <= 0)
                return;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_DX, dx);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_DY, dy);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_DW, dw);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_DH, dh);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_DCOUNT, 1);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_PLANE, plane);
            Unsafe.mfence ();
            comp_shm_seq = comp_shm_seq + 1;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_SEQ, comp_shm_seq);
            end_frame ();
        }

        // Publishes several rectangles at once: distant changes stay separate, so
        // the compositor never repaints the gap between an edited line and a
        // status label in a far corner.
        private void publish_shared_rects (int[] xs, int[] ys, int[] ws, int[] hs, int n) {
            if (comp_shm == 0)
                return;
            int out_n = 0;
            int last_x = 0;
            int last_y = 0;
            int last_w = 0;
            int last_h = 0;
            for (int i = 0; i < n; i++) {
                int x = xs[i];
                int y = ys[i];
                int w = ws[i];
                int h = hs[i];
                if (x < 0) {
                    w = w + x;
                    x = 0;
                }
                if (y < 0) {
                    h = h + y;
                    y = 0;
                }
                if (x + w > width)
                    w = width - x;
                if (y + h > height)
                    h = height - y;
                if (w <= 0 || h <= 0)
                    continue;
                if (out_n < SharedSurface.MAX_RECTS) {
                    int off = comp_shm + SharedSurface.rect_off (out_n);
                    Unsafe.poke32 (off + 0, x);
                    Unsafe.poke32 (off + 4, y);
                    Unsafe.poke32 (off + 8, w);
                    Unsafe.poke32 (off + 12, h);
                    last_x = x;
                    last_y = y;
                    last_w = w;
                    last_h = h;
                    out_n = out_n + 1;
                } else {
                    int x0 = (x < last_x) ? x : last_x;
                    int y0 = (y < last_y) ? y : last_y;
                    int x1 = (x + w > last_x + last_w) ? (x + w) : (last_x + last_w);
                    int y1 = (y + h > last_y + last_h) ? (y + h) : (last_y + last_h);
                    last_x = x0;
                    last_y = y0;
                    last_w = x1 - x0;
                    last_h = y1 - y0;
                    int off = comp_shm + SharedSurface.rect_off (SharedSurface.MAX_RECTS - 1);
                    Unsafe.poke32 (off + 0, last_x);
                    Unsafe.poke32 (off + 4, last_y);
                    Unsafe.poke32 (off + 8, last_w);
                    Unsafe.poke32 (off + 12, last_h);
                }
            }
            if (out_n == 0)
                return;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_DCOUNT, out_n);
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_PLANE, plane);
            Unsafe.mfence ();
            comp_shm_seq = comp_shm_seq + 1;
            Unsafe.poke32 (comp_shm + SharedSurface.OFF_SEQ, comp_shm_seq);
            end_frame ();
        }

        public void present_rects (int[] xs, int[] ys, int[] ws, int[] hs, int n) {
            if (!is_valid ())
                return;
            if (comp_shm != 0) {
                publish_shared_rects (xs, ys, ws, hs, n);
                return;
            }
            for (int i = 0; i < n; i++)
                present_rect (xs[i], ys[i], ws[i], hs[i]);
        }

        public void present () {
            if (!is_valid ())
                return;
            if (comp_shm != 0) {
                publish_shared (0, 0, width, height);
                return;
            }
            Sys.sys (22, surface.buf_addr, width, height);
            end_frame ();
        }

        /**
         * Presents an external 32-bit ARGB buffer (`src_w` x `src_h`).
         * Standalone windows blit directly from `src_addr` (zero copy);
         * composited windows copy into their shared/file surface and publish.
         */
        public void present_argb32 (int src_addr, int src_w, int src_h) {
            if (!is_valid () || src_addr == 0 || src_w <= 0 || src_h <= 0)
                return;
            if (!composited () && width == src_w && height == src_h) {
                Sys.sys (22, src_addr, src_w, src_h);
                return;
            }
            // No Cairo context is involved here: the copy below is the paint.
            // A source smaller than the surface is a partial update.
            begin_frame (src_w == width && src_h == height);
            int dst = surface.buf_addr;
            if (width == src_w && height == src_h) {
                __gdk_copy_dwords (dst, src_addr, src_w * src_h);
            } else {
                int cw = (width < src_w) ? width : src_w;
                int ch = (height < src_h) ? height : src_h;
                for (int y = 0; y < ch; y++)
                    __gdk_copy_dwords (dst + y * width * 4, src_addr + y * src_w * 4, cw);
            }
            present ();
        }

        /**
         * Blits one dirty rectangle instead of the whole surface (SYS_FB_BLIT_RECT).
         * Clips coordinates against [0, width) x [0, height).
         */
        public void present_rect (int x, int y, int w, int h) {
            if (!is_valid ())
                return;
            if (comp_shm != 0) {
                publish_shared (x, y, w, h);
                return;
            }
            if (x < 0) {
                w = w + x;
                x = 0;
            }
            if (y < 0) {
                h = h + y;
                y = 0;
            }
            if (w <= 0 || h <= 0 || x >= width || y >= height)
                return;
            if (x + w > width)
                w = width - x;
            if (y + h > height)
                h = height - y;
            if (w <= 0 || h <= 0)
                return;
            Sys.sys (26, surface.buf_addr, (x << 16) | (y & 0xFFFF), (w << 16) | (h & 0xFFFF));
        }

        // Refreshes the cached pointer state (one SYS_MOUSE_READ).
        private void refresh_pointer () {
            if (closed || mouse_buf <= 0)
                return;
            if (Sys.sys (24, mouse_buf, 0, 0) < 0)
                return;
            cur_x = Unsafe.peek64 (mouse_buf + 0);
            cur_y = Unsafe.peek64 (mouse_buf + 8);
            cur_mask = Unsafe.peek64 (mouse_buf + 16);
            cur_wheel = Unsafe.peek64 (mouse_buf + 48);
        }

        // Cached pointer position/mask, refreshed by poll_event() or read_pointer().
        public int pointer_x () { return cur_x; }
        public int pointer_y () { return cur_y; }
        public int pointer_mask () { return cur_mask; }
        public int pointer_wheel () { return cur_wheel; }

        public void read_pointer () {
            refresh_pointer ();
        }

        private Event pop_comp_event () {
            var ev = new Event ();
            int base_i = (int) ev_q_pos * 4;
            int32 etype = ev_q[base_i + 0];
            int32 p1 = ev_q[base_i + 1];
            int32 p2 = ev_q[base_i + 2];
            int32 p3 = ev_q[base_i + 3];
            ev_q_pos++;
            if (etype == SharedSurface.EV_KEY) {
                // p3 carries the key direction: 1 = press, 0 = release.
                ev.type = (p3 != 0) ? EventType.KEY_PRESS : EventType.KEY_RELEASE;
                ev.keyval = p1;
                ev.state = (uint8) p2;
            } else if (etype == SharedSurface.EV_PRESS) {
                // Positions arrive in logical pixels; the surface and the widget
                // tree are in device pixels, so this is the only place they are
                // scaled.
                p1 = p1 * scale;
                p2 = p2 * scale;
                ev.type = EventType.BUTTON_PRESS;
                ev.x = p1;
                ev.y = p2;
                ev.button = (int8) p3;
                ev.state = (uint8) p3;
                cur_x = (int) p1;
                cur_y = (int) p2;
                cur_mask = (int) p3;
            } else if (etype == SharedSurface.EV_RELEASE) {
                p1 = p1 * scale;
                p2 = p2 * scale;
                ev.type = EventType.BUTTON_RELEASE;
                ev.x = p1;
                ev.y = p2;
                ev.button = (int8) p3;
                ev.state = 0;
                cur_x = (int) p1;
                cur_y = (int) p2;
                cur_mask = 0;
            } else if (etype == SharedSurface.EV_MOTION) {
                p1 = p1 * scale;
                p2 = p2 * scale;
                ev.type = EventType.MOTION_NOTIFY;
                ev.x = p1;
                ev.y = p2;
                ev.state = (uint8) cur_mask;
                cur_x = (int) p1;
                cur_y = (int) p2;
            } else if (etype == SharedSurface.EV_SCROLL) {
                p1 = p1 * scale;
                p2 = p2 * scale;
                int packed = (int) p3;
                int dx = (packed >> 16) & 0xFFFF;
                int dy = packed & 0xFFFF;
                if (dx >= 32768) dx -= 65536;
                if (dy >= 32768) dy -= 65536;
                ev.type = EventType.SCROLL;
                ev.x = p1;
                ev.y = p2;
                ev.scroll_dx = (int16) dx;
                ev.scroll_dy = (int16) dy;
                ev.button = (int8) ((dy < 0) ? 4 : 5);
                ev.state = (uint8) cur_mask;
            } else if (etype == SharedSurface.EV_ENTER) {
                p1 = p1 * scale;
                p2 = p2 * scale;
                ev.type = EventType.ENTER_NOTIFY;
                ev.x = p1;
                ev.y = p2;
                ev.state = (uint8) cur_mask;
            } else if (etype == SharedSurface.EV_LEAVE) {
                p1 = p1 * scale;
                p2 = p2 * scale;
                ev.type = EventType.LEAVE_NOTIFY;
                ev.x = p1;
                ev.y = p2;
                ev.state = (uint8) cur_mask;
            } else if (etype == SharedSurface.EV_FOCUS_IN) {
                ev.type = EventType.FOCUS_IN;
            } else if (etype == SharedSurface.EV_FOCUS_OUT) {
                ev.type = EventType.FOCUS_OUT;
            } else if (etype == SharedSurface.EV_CLOSE) {
                ev.type = EventType.DELETE_EVENT;
                close_requested = true;
            } else if (etype == SharedSurface.EV_DROP) {
                p1 = p1 * scale;
                p2 = p2 * scale;
                ev.type = EventType.DROP;
                ev.x = p1;
                ev.y = p2;
                ev.state = (uint8) cur_mask;
            }
            return ev;
        }

        private Event poll_comp_event () {
            if (ev_q_pos < ev_q_len)
                return pop_comp_event ();
            if (comp_shm == 0)
                return new Event ();
            return poll_shared_event ();
        }

        // Shared input ring: read everything the compositor wrote since the last
        // acknowledgement, then ack it so those slots can be reused.
        private Event poll_shared_event () {
            int shm = comp_shm;
            int written = Unsafe.peek32 (shm + SharedSurface.OFF_EV_SEQ);
            int ack = Unsafe.peek32 (shm + SharedSurface.OFF_EV_ACK);
            if (written <= ack) {
                if (written < ack) {
                    Unsafe.mfence ();
                    Unsafe.poke32 (shm + SharedSurface.OFF_EV_ACK, written);
                }
                return new Event ();
            }
            // Overrun: the compositor reused slots, so jump to the oldest event
            // that is still intact instead of mixing stale payloads.
            if (written - ack > SharedSurface.EV_SLOTS)
                ack = written - SharedSurface.EV_SLOTS;
            if (ev_q == null || ev_q.length < SharedSurface.EV_SLOTS * 4)
                ev_q = new int32[SharedSurface.EV_SLOTS * 4];
            ev_q_len = 0;
            ev_q_pos = 0;
            int mask = SharedSurface.EV_SLOTS - 1;
            // A reconfigure replaces the ring itself, so it is applied after the
            // slots before it were copied and it never becomes a client event.
            int cfg_shm = 0;
            int cfg_w = 0;
            int cfg_h = 0;
            for (int s = ack + 1; s <= written && ev_q_len < SharedSurface.EV_SLOTS; s++) {
                int off = shm + SharedSurface.ev_slot (s & mask);
                int etype = Unsafe.peek32 (off + 0);
                if (etype == SharedSurface.EV_CONFIGURE) {
                    cfg_shm = Unsafe.peek32 (off + 4);
                    cfg_w = Unsafe.peek32 (off + 8);
                    cfg_h = Unsafe.peek32 (off + 12);
                    continue;
                }
                int dst = (int) ev_q_len * 4;
                ev_q[dst + 0] = etype;
                ev_q[dst + 1] = Unsafe.peek32 (off + 4);
                ev_q[dst + 2] = Unsafe.peek32 (off + 8);
                ev_q[dst + 3] = Unsafe.peek32 (off + 12);
                ev_q_len++;
            }
            Unsafe.mfence ();
            Unsafe.poke32 (shm + SharedSurface.OFF_EV_ACK, written);
            if (cfg_shm > 0) {
                // A failed remap keeps the old surface: the window still draws,
                // just clipped to what the compositor can show.
                if (apply_configure (cfg_shm, cfg_w, cfg_h))
                    return new Event ();
            }
            if (ev_q_pos < ev_q_len)
                return pop_comp_event ();
            return new Event ();
        }

        public Event poll_event () {
            var ev = new Event ();
            if (closed)
                return ev;
            if (composited ())
                return poll_comp_event ();
            int key = Sys.read_key ();
            // Releases arrive negated past -0x100 (see SYS_READ_KEY).
            if (key <= -0x100) {
                ev.type = EventType.KEY_RELEASE;
                ev.keyval = -key - 0x100;
                ev.state = cur_mask;
                return ev;
            }
            if (key > 0) {
                ev.type = EventType.KEY_PRESS;
                ev.keyval = key;
                ev.state = cur_mask;
                return ev;
            }
            refresh_pointer ();
            int mx = cur_x;
            int my = cur_y;
            int mb = cur_mask;
            if (mb != 0 && last_mb == 0) {
                last_mb = mb;
                last_mx = mx;
                last_my = my;
                ev.type = EventType.BUTTON_PRESS;
                ev.x = mx;
                ev.y = my;
                ev.button = mb;
                ev.state = mb;
                return ev;
            }
            if (mb == 0 && last_mb != 0) {
                int rel_btn = last_mb;
                last_mb = 0;
                last_mx = mx;
                last_my = my;
                ev.type = EventType.BUTTON_RELEASE;
                ev.x = mx;
                ev.y = my;
                ev.button = rel_btn;
                ev.state = 0;
                return ev;
            }
            last_mb = mb;
            if (cur_wheel != last_wheel) {
                int dw = cur_wheel - last_wheel;
                last_wheel = cur_wheel;
                ev.type = EventType.SCROLL;
                ev.x = mx;
                ev.y = my;
                ev.scroll_dx = 0;
                ev.scroll_dy = dw;
                ev.button = (dw < 0) ? 4 : 5;
                ev.state = mb;
                return ev;
            }
            if (mx != last_mx || my != last_my) {
                last_mx = mx;
                last_my = my;
                ev.type = EventType.MOTION_NOTIFY;
                ev.x = mx;
                ev.y = my;
                ev.state = mb;
                return ev;
            }
            return ev;
        }

        public void close () {
            if (closed)
                return;
            closed = true;
            if (comp_shm == 0)
                Sys.sys (23, 0, 0, 0);
            // The shared block belongs to the compositor: drop the reference but
            // never release frames the client does not own.
            comp_shm = 0;
            if (mouse_buf > 0) {
                Sys.free_page (mouse_buf);
                mouse_buf = 0;
            }
            if (surface != null) {
                surface.destroy ();
            }
        }
    }
}
