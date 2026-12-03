// Top-level GtkWindow and event loop over Gdk.Window.poll_event().
using Planet;
using Cairo;
using Gdk;
using GLib;
using Gio;

namespace Gtk {

    private bool gtk_running = false;

    public void init (string[]? args = null) {
        gtk_running = true;
    }

    public void main_quit () {
        gtk_running = false;
    }

    public bool load_ttf (string path) {
        return TextHelper.load_ttf (path);
    }

    /**
     * How the next frame gets painted.
     *
     * A relayout can move a widget into pixels that no damage rectangle names:
     * a label that grows with its text only damages the box it had, so the new
     * characters would be clipped away by a partial repaint and stay missing
     * until something else happened to redraw that area. A relayout therefore
     * always costs a full repaint.
     */
    public enum RepaintMode {
        NONE,
        DAMAGE,
        FULL
    }

    public static RepaintMode decide_repaint (bool relayout, bool dirty, int damage_count) {
        if (relayout)
            return RepaintMode.FULL;
        if (damage_count > 0)
            return RepaintMode.DAMAGE;
        if (dirty)
            return RepaintMode.FULL;
        return RepaintMode.NONE;
    }

    public class GtkWindow : Widget {
        public string title = "PlanetOS";
        public Widget? child = null;
        public Widget? titlebar = null;
        public bool resizable = true;
        public bool decorated = true;
        // Advertised to the compositor; 0 means "no limit".
        public int min_width = 0;
        public int min_height = 0;
        public int max_width = 0;
        public int max_height = 0;
        public weak GtkApplication? app_owner = null;
        private string app_id = "";
        private int default_w = 640;
        private int default_h = 420;
        // True once the application chose a decoration policy, so the automatic
        // "the compositor draws the frame" rule does not override it.
        private bool decorated_set = false;
        private Window? gdk_win = null;
        private Context? cr = null;
        private int cur_mx = -1;
        private int cur_my = -1;
        // Whether the paint in progress covers the whole surface. Partial
        // repaints copy the previous plane first (see Gdk.Window.begin_frame).
        private bool frame_full = true;
        private bool prev_full = true;
        private int[] prev_xs = new int[0];
        private int[] prev_ys = new int[0];
        private int[] prev_ws = new int[0];
        private int[] prev_hs = new int[0];
        private int prev_n = 0;

        public signal bool close_request ();
        // Emitted when the surface size changes, so an application can
        // redistribute its panes instead of leaving them at a fixed position.
        public signal void size_allocate (int w, int h);
        // A text drag payload was released over this window; the text is
        // already in the shared clipboard block, so the handler only decides
        // what to do with it.
        public signal void drop_received (int x, int y);

        public GtkWindow (int w = 640, int h = 420) {
            default_w = (w < 64) ? 64 : w;
            default_h = (h < 64) ? 64 : h;
            width = default_w;
            height = default_h;
        }

        ~GtkWindow () {
            destroy ();
        }

        public void set_title (string? t) {
            string nt = (t != null) ? t : "";
            if (nt == title)
                return;
            title = nt;
            if (gdk_win != null)
                gdk_win.set_title (title);
            damage_box (0, 0, width, ui_px (38));
        }

        public string get_title () {
            return title;
        }

        public void set_default_size (int w, int h) {
            default_w = (w < 64) ? 64 : w;
            default_h = (h < 64) ? 64 : h;
            width = default_w;
            height = default_h;
        }

        public void get_default_size (out int w, out int h) {
            w = default_w;
            h = default_h;
        }

        /**
         * Cursor shown while the pointer is over this window
         * (Gdk.Cursor.SHAPE_*). The compositor switches shapes at the window
         * boundary, so moving inside a text editor costs no events.
         */
        public void set_cursor (int shape) {
            if (gdk_win != null)
                gdk_win.set_cursor (shape);
        }

        public void set_cursor_from_name (string name) {
            var c = Cursor.from_name (name);
            set_cursor ((c != null) ? ((!) c).shape : Cursor.SHAPE_ARROW);
        }

        /** Shows a desktop toast through the compositor. Never blocks. */
        public void send_notification (string text) {
            if (gdk_win != null)
                gdk_win.send_notification (text);
        }

        /**
         * Publishes the GApplication id. The compositor and the dock group
         * windows by it, which is what a launcher needs to match a window to
         * its `.desktop` entry.
         */
        public void set_application_id (string id) {
            app_id = id;
            if (gdk_win != null)
                gdk_win.set_application_id (id);
        }

        public string get_application_id () {
            return app_id;
        }

        public void set_resizable (bool r) { resizable = r; }
        public bool get_resizable () { return resizable; }
        public void set_decorated (bool d) {
            decorated_set = true;
            if (decorated != d) {
                decorated = d;
                damage_self ();
            }
        }
        public bool get_decorated () { return decorated; }

        public void set_titlebar (Widget? tb) {
            if (titlebar != null)
                titlebar.unparent ();
            titlebar = tb;
            if (titlebar != null)
                titlebar.set_parent (this);
            damage_box (0, 0, width, 38);
        }

        public Widget? get_titlebar () {
            return titlebar;
        }

        public void add (Widget w) {
            set_child (w);
        }

        public void set_child (Widget? w) {
            if (child != null)
                child.unparent ();
            child = w;
            if (child != null)
                child.set_parent (this);
        }

        public Widget? get_child () {
            return child;
        }

        public void present () {
            show_all ();
        }

        // ---- transient and modal windows ----------------------------------

        private weak GtkWindow? trans_parent = null;
        private bool modal_flag = false;

        /**
         * Makes this window a modal dialog owned by `parent`. The compositor
         * keeps it above the parent, routes all input to it until it closes and
         * refuses to focus anything outside the chain, so a dialog behaves like
         * a real GTK modal without a second protocol round trip per click.
         */
        public void set_transient_for (GtkWindow? parent, bool modal = true) {
            trans_parent = parent;
            modal_flag = modal;
            publish_transiency ();
        }

        public void set_modal (bool modal) {
            modal_flag = modal;
            publish_transiency ();
        }

        public bool is_modal () {
            return modal_flag;
        }

        private void publish_transiency () {
            if (gdk_win == null)
                return;
            int pid = 0;
            if (trans_parent != null && trans_parent.gdk_win != null)
                pid = trans_parent.gdk_win.window_id ();
            gdk_win.set_transient_for (pid, modal_flag);
        }

        public void close () {
            if (close_request ())
                return;
            destroy ();
            if (app_owner != null) {
                var app = app_owner;
                app.remove_window (this);
                if (app.get_windows ().length == 0)
                    main_quit ();
            } else {
                main_quit ();
            }
        }

        // The focused widget of this window, if focus is inside it.
        private Widget? focused_leaf () {
            var f = Widget.focused_widget ();
            if (f == null)
                return null;
            var leaf = (!) f;
            if (leaf == this || leaf.has_ancestor (this))
                return leaf;
            return null;
        }

        private bool clipboard_key (int key) {
            var leaf = focused_leaf ();
            if (leaf == null)
                return false;
            var cb = Clipboard.get_default ();
            if (key == 'c' || key == 3) {
                string? t = leaf.get_selected_text ();
                if (t == null || ((!) t).length == 0)
                    return true;
                if (cb != null)
                    ((!) cb).set_text_from (application_window_id (), (!) t);
                return true;
            }
            if (key == 'x' || key == 24) {
                string? t = leaf.get_selected_text ();
                if (t == null || ((!) t).length == 0)
                    return true;
                if (cb != null)
                    ((!) cb).set_text_from (application_window_id (), (!) t);
                leaf.delete_selection ();
                return true;
            }
            if (key == 'v' || key == 22) {
                if (cb == null)
                    return true;
                string? t = ((!) cb).get_text ();
                if (t != null && ((!) t).length > 0)
                    leaf.insert_text ((!) t);
                return true;
            }
            return false;
        }

        private int application_window_id () {
            if (gdk_win == null)
                return 0;
            return gdk_win.window_id ();
        }

        private bool focus_next (bool backward) {
            var flist = new GenericArray<Widget> ();
            if (titlebar != null)
                titlebar.collect_focusables (flist);
            if (child != null)
                child.collect_focusables (flist);
            if (flist.length == 0)
                return false;
            int cur = -1;
            for (int i = 0; i < flist.length; i++) {
                if (flist[i].has_focus ()) {
                    cur = i;
                    break;
                }
            }
            int next = 0;
            if (cur >= 0)
                next = backward ? ((cur + flist.length - 1) % flist.length) : ((cur + 1) % flist.length);
            else if (backward)
                next = flist.length - 1;
            flist[next].grab_focus ();
            return true;
        }

        public void destroy () {
            if (child != null) {
                child.unparent ();
                child = null;
            }
            if (titlebar != null) {
                titlebar.unparent ();
                titlebar = null;
            }
            if (gdk_win != null) {
                gdk_win.close ();
                gdk_win = null;
            }
            cr = null;
        }

        private int last_size_w = -1;
        private int last_size_h = -1;

        private void allocate_children () {
            if (width != last_size_w || height != last_size_h) {
                last_size_w = width;
                last_size_h = height;
                if (width > 0 && height > 0)
                    size_allocate (width, height);
            }
            // The window chrome scales with the display so a 2x client does not
            // get a 1x title bar padded into a 2x surface.
            int pad = ui_px (20);
            int bar_h = ui_px (decorated ? 38 : 0);
            int top_y = decorated ? (bar_h + ui_px (18)) : ui_px (12);
            if (titlebar != null)
                titlebar.allocate (0, 0, width, bar_h);
            if (child != null) {
                int cw = (width > pad * 2) ? (width - pad * 2) : 0;
                int ch = (height > top_y + pad) ? (height - top_y - pad) : 0;
                child.allocate (pad, top_y, cw, ch);
            }
        }

        public bool show_all () {
            if (gdk_win == null) {
                gdk_win = Display.open_window (width, height);
                if (gdk_win == null) {
                    print ("gtk: failed to open window (framebuffer busy or out of memory)\n");
                    gtk_running = false;
                    return false;
                }
                width = gdk_win.width;
                height = gdk_win.height;
                // Device size is the layout size; the text layer scales by the
                // same factor so the UI is genuinely 2x, not a 1x UI in a 2x box.
                set_ui_scale (gdk_win.scale);
                // The compositor draws its own title bar, so a client that draws
                // another one would show two headers and, worse, lay its content
                // out inside a rectangle the WM already reserved: that is the
                // "everything is 56 px too low and too narrow" look. A window on
                // the bare framebuffer keeps its header, there is no WM there.
                if (!decorated_set)
                    decorated = !gdk_win.composited ();
                cr = gdk_win.create_cairo_context ();
                gdk_win.set_title (title);
                gdk_win.set_size_limits (min_width, min_height, max_width, max_height);
                publish_transiency ();
                if (app_id.length == 0)
                    app_id = Sys.getenv ("PLANET_APP_ID");
                if (app_id.length > 0)
                    gdk_win.set_application_id (app_id);
            }
            allocate_children ();
            redraw ();
            return true;
        }

        public override void gather_damage () {
            hoist_child_damage (titlebar);
            hoist_child_damage (child);
        }

        public void redraw () {
            if (cr == null || gdk_win == null || !gdk_win.is_valid ())
                return;
            frame_full = true;
            // Open the frame before painting: a plane flip invalidates `cr`, so
            // it must happen before any clip is set on the old one.
            if (gdk_win.begin_frame (frame_full))
                cr = gdk_win.create_cairo_context ();
            paint ();
            gdk_win.present ();
            prev_full = true;
            prev_n = 0;
            // A full repaint already covers anything a widget queued while it
            // changed, so drop that damage instead of repainting it again.
            gather_damage ();
            clear_damage ();
        }

        // Repaints and publishes every pending rectangle (at most four, the
        // protocol ceiling). Distant changes stay separate instead of collapsing
        // into one bounding box that would repaint everything in between.
        private void redraw_damage () {
            if (cr == null || gdk_win == null || !gdk_win.is_valid ())
                return;
            gather_damage ();
            int n = damage_rect_count ();
            if (n <= 0)
                return;
            int[] xs = new int[n];
            int[] ys = new int[n];
            int[] ws = new int[n];
            int[] hs = new int[n];
            for (int i = 0; i < n; i++)
                damage_rect_at (i, out xs[i], out ys[i], out ws[i], out hs[i]);
            clear_damage ();
            frame_full = false;
            // Flip before clipping: the rebuilt context must be the one the
            // clips are applied to. Carry the previous frame's changes from
            // the prior plane so the new plane stays complete outside xs/ys.
            if (gdk_win.begin_frame (frame_full))
                cr = gdk_win.create_cairo_context ();
            if (prev_full) {
                gdk_win.carry_rect (0, 0, gdk_win.width, gdk_win.height);
            } else {
                for (int i = 0; i < prev_n; i++)
                    gdk_win.carry_rect (prev_xs[i], prev_ys[i], prev_ws[i], prev_hs[i]);
            }
            for (int i = 0; i < n; i++) {
                cr.save ();
                cr.rectangle ((double) xs[i], (double) ys[i], (double) ws[i], (double) hs[i]);
                cr.clip ();
                paint ();
                cr.restore ();
            }
            prev_full = false;
            prev_xs = xs;
            prev_ys = ys;
            prev_ws = ws;
            prev_hs = hs;
            prev_n = n;
            gdk_win.present_rects (xs, ys, ws, hs, n);
        }

        /**
         * Repaints one damaged rectangle. The painter is the same, clipped, and
         * the compositor is told only that rectangle changed, so a keystroke
         * costs one editor line instead of the whole window.
         */
        public void redraw_area (int dx, int dy, int dw, int dh) {
            if (cr == null || gdk_win == null || !gdk_win.is_valid () || dw <= 0 || dh <= 0)
                return;
            frame_full = false;
            if (gdk_win.begin_frame (frame_full))
                cr = gdk_win.create_cairo_context ();
            if (prev_full) {
                gdk_win.carry_rect (0, 0, gdk_win.width, gdk_win.height);
            } else {
                for (int i = 0; i < prev_n; i++)
                    gdk_win.carry_rect (prev_xs[i], prev_ys[i], prev_ws[i], prev_hs[i]);
            }
            cr.save ();
            cr.rectangle ((double) dx, (double) dy, (double) dw, (double) dh);
            cr.clip ();
            paint ();
            cr.restore ();
            prev_full = false;
            prev_xs = new int[] { dx };
            prev_ys = new int[] { dy };
            prev_ws = new int[] { dw };
            prev_hs = new int[] { dh };
            prev_n = 1;
            gdk_win.present_rect (dx, dy, dw, dh);
        }

        private void paint () {
            if (cr == null || gdk_win == null)
                return;
            // Opens the frame (double-buffered clients switch plane here, which
            // invalidates the Cairo context drawn from the previous one).
            if (gdk_win.begin_frame (frame_full))
                cr = gdk_win.create_cairo_context ();
            // Slate Atmosphere (#182028) window surface
            Theme.use (cr, Slot.PANEL);
            cr.paint ();

            if (decorated) {
                if (titlebar != null) {
                    titlebar.render (cr);
                } else {
                    // Minimalist headerbar (Elevated Surface #212B36 -> Slate Atmosphere #182028)
                    int bar_h = ui_px (38);
                    cr.fill_gradient_v (0.0, 0.0, (double) width, (double) bar_h, 0.175, 0.175, 0.182, 0.130, 0.130, 0.135);
                    // Stratosphere Line (#26323F)
                    Theme.use (cr, Slot.LINE);
                    cr.rectangle (0.0, (double) bar_h, (double) width, (double) ui_px (1));
                    cr.fill ();
                    // Lunar White (#F0F4F8)
                    Theme.use (cr, Slot.TEXT);
                    TextHelper.draw_text (cr, title, ui_px (14), ui_px (10), 16.0);
                }
            }

            if (child != null)
                child.render (cr);

            if (!gdk_win.composited () && cur_mx >= 0 && cur_my >= 0) {
                Theme.use (cr, Slot.TEXT);
                cr.rectangle ((double) cur_mx, (double) cur_my, (double) CURSOR_W, (double) CURSOR_H);
                cr.fill ();
                Theme.use (cr, Slot.BASE);
                cr.set_line_width (1.0);
                cr.rectangle ((double) cur_mx, (double) cur_my, (double) CURSOR_W, (double) CURSOR_H);
                cr.stroke ();
            }
        }

        // Size the software cursor is painted at, plus its 1 px outline.
        private const int CURSOR_W = 8;
        private const int CURSOR_H = 12;

        /**
         * Moves the pointer position and invalidates the pixels the software
         * cursor occupies. Without the damage the pointer would stay frozen on
         * a window that draws it itself (no compositor), because nothing else
         * changes when it moves over a static widget.
         */
        private void set_pointer_position (int nx, int ny) {
            if (nx == cur_mx && ny == cur_my)
                return;
            if (gdk_win != null && !gdk_win.composited ()) {
                if (cur_mx >= 0 && cur_my >= 0)
                    damage_box (cur_mx - 1, cur_my - 1, CURSOR_W + 3, CURSOR_H + 3);
                damage_box (nx - 1, ny - 1, CURSOR_W + 3, CURSOR_H + 3);
            }
            cur_mx = nx;
            cur_my = ny;
        }

        public void run (bool once = false) {
            gtk_running = true;
            if (!show_all ())
                return;
            if (once) {
                if (gdk_win != null) {
                    gdk_win.close ();
                    gdk_win = null;
                }
                return;
            }
            var main_ctx = MainContext.default_ ();
            while (gtk_running && gdk_win != null) {
                // Sample the wake word before draining the ring: an event queued
                // during the drain changes it, so the idle wait below cannot
                // sleep through input that has not been read yet.
                int wake_seen = gdk_win.event_wake ();
                bool dirty = false;
                bool had_motion = false;
                int mot_x = 0;
                int mot_y = 0;
                while (main_ctx.pending ()) {
                    if (!main_ctx.iteration (false))
                        break;
                    dirty = true;
                }
                while (true) {
                    var ev = gdk_win.poll_event ();
                    if (ev.type == EventType.NONE)
                        break;
                    if (ev.type == EventType.MOTION_NOTIFY) {
                        mot_x = ev.x;
                        mot_y = ev.y;
                        had_motion = true;
                        continue;
                    }
                    if (had_motion) {
                        set_pointer_position (mot_x, mot_y);
                        if (titlebar != null && titlebar.on_pointer_motion (mot_x, mot_y))
                            dirty = true;
                        if (child != null && child.on_pointer_motion (mot_x, mot_y))
                            dirty = true;
                        had_motion = false;
                    }
                    if (ev.type == EventType.DELETE_EVENT) {
                        close ();
                        break;
                    }
                    if (ev.type == EventType.DROP) {
                        set_pointer_position (ev.x, ev.y);
                        drop_received (ev.x, ev.y);
                        dirty = true;
                        continue;
                    }
                    if (ev.type == EventType.KEY_PRESS) {
                        // Ctrl+C/X/V over the focused editor. The clipboard is
                        // the shared block, so this is a memcpy either way.
                        if ((ev.state & 4) != 0 && clipboard_key (ev.keyval)) {
                            dirty = true;
                            continue;
                        }
                        if (ev.keyval == 27) {
                            close ();
                            break;
                        }
                        if (ev.keyval == 9 || ev.keyval == 0xFF09) {
                            if (focus_next ((ev.state & 1) != 0))
                                dirty = true;
                            continue;
                        }
                        if (child != null && child.handle_key (ev.keyval))
                            dirty = true;
                    } else if (ev.type == EventType.BUTTON_PRESS) {
                        set_pointer_position (ev.x, ev.y);
                        if (titlebar != null) {
                            if (titlebar.on_pointer_motion (ev.x, ev.y))
                                dirty = true;
                            if (titlebar.on_pointer_press (ev.x, ev.y, ev.button))
                                dirty = true;
                        }
                        if (child != null) {
                            if (child.on_pointer_motion (ev.x, ev.y))
                                dirty = true;
                            if (child.on_pointer_press (ev.x, ev.y, ev.button))
                                dirty = true;
                        }
                    } else if (ev.type == EventType.SCROLL) {
                        set_pointer_position (ev.x, ev.y);
                        if (child != null) {
                            if (child.on_scroll (ev.x, ev.y, ev.scroll_dx, ev.scroll_dy))
                                dirty = true;
                            else if (child.on_pointer_press (ev.x, ev.y, ev.button))
                                dirty = true;
                        }
                    } else if (ev.type == EventType.BUTTON_RELEASE) {
                        set_pointer_position (ev.x, ev.y);
                        if (titlebar != null) {
                            if (titlebar.on_pointer_motion (ev.x, ev.y))
                                dirty = true;
                            if (titlebar.on_pointer_release (ev.x, ev.y, ev.button))
                                dirty = true;
                        }
                        if (child != null) {
                            if (child.on_pointer_motion (ev.x, ev.y))
                                dirty = true;
                            if (child.on_pointer_release (ev.x, ev.y, ev.button))
                                dirty = true;
                        }
                    }
                }
                if (had_motion && gtk_running) {
                    set_pointer_position (mot_x, mot_y);
                    if (titlebar != null && titlebar.on_pointer_motion (mot_x, mot_y))
                        dirty = true;
                    if (child != null && child.on_pointer_motion (mot_x, mot_y))
                        dirty = true;
                }
                if (!gtk_running)
                    break;
                // The compositor replaced the surface (maximize, restore, a
                // negotiated resize): the pixels, the scale and the Cairo
                // context all belong to the old block, so rebuild them and
                // repaint everything instead of drawing into a stale plane.
                if (gdk_win.take_reconfigure ()) {
                    width = gdk_win.width;
                    height = gdk_win.height;
                    set_ui_scale (gdk_win.scale);
                    cr = gdk_win.create_cairo_context ();
                    allocate_children ();
                    redraw ();
                    continue;
                }
                bool relayout = false;
                if (gdk_win.width != width || gdk_win.height != height) {
                    width = gdk_win.width;
                    height = gdk_win.height;
                    allocate_children ();
                    dirty = true;
                    relayout = true;
                }
                if (take_layout_dirty ()) {
                    allocate_children ();
                    dirty = true;
                    relayout = true;
                }
                gather_damage ();
                switch (decide_repaint (relayout, dirty, damage_rect_count ())) {
                case RepaintMode.DAMAGE:
                    redraw_damage ();
                    break;
                case RepaintMode.FULL:
                    // A full repaint already covers whatever the widgets queued
                    // while they changed, so the pending rectangles are dropped
                    // instead of being painted a second time.
                    clear_damage ();
                    redraw ();
                    break;
                default:
                    // Nothing to do: sleep on the input ring instead of burning
                    // the CPU polling. The compositor wakes this process from
                    // push_ext_event; the timeout bounds timer-driven work.
                    gdk_win.wait_events_since (wake_seen, 16);
                    break;
                }
            }
            if (gdk_win != null) {
                gdk_win.close ();
                gdk_win = null;
            }
        }
    }

    public class GtkApplicationWindow : GtkWindow {
        public weak GtkApplication? application = null;

        public GtkApplicationWindow (GtkApplication app, int w = 800, int h = 520) : base (w, h) {
            application = app;
            app.add_window (this);
        }
    }

    public class GtkApplication : Application {
        private GenericArray<GtkWindow> windows;

        public GtkApplication (string app_id = "org.planetos.App") : base (app_id, ApplicationFlags.FLAGS_NONE) {
            windows = new GenericArray<GtkWindow> ();
        }

        public void add_window (GtkWindow w) {
            foreach (var item in windows) {
                if (item == w)
                    return;
            }
            windows.add (w);
            w.app_owner = this;
            // The id is the application's identity across the desktop: the
            // compositor and the dock group windows by it.
            var aid = get_application_id ();
            if (aid != null && ((!) aid).length > 0)
                w.set_application_id ((!) aid);
            hold ();
        }

        public override void send_notification (string? id, Gio.Notification notification) {
            base.send_notification (id, notification);
            var win = get_active_window ();
            if (win != null)
                win.send_notification (notification.to_text ());
        }

        public void remove_window (GtkWindow w) {
            for (int i = 0; i < windows.length; i++) {
                if (windows[i] == w) {
                    w.app_owner = null;
                    windows.remove_index (i);
                    release ();
                    return;
                }
            }
        }

        public GenericArray<GtkWindow> get_windows () {
            return windows;
        }

        public GtkWindow? get_active_window () {
            if (windows.length == 0)
                return null;
            return windows[windows.length - 1];
        }

        public void quit () {
            main_quit ();
        }

        public override int run (string[]? args = null) {
            init (args);
            activate ();
            var win = get_active_window ();
            if (win != null)
                win.run (false);
            return 0;
        }
    }
}
