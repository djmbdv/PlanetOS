// TrueType (libschrift) glyph cache and text helper for Gtk (Sans + Mono),
// backed by Pango.FontRegistry.
using Cairo;
using Pango;

namespace Gtk {

    // Device pixels per logical pixel for every size the toolkit hands to the
    // text layer. GtkWindow sets it from Gdk.Window.scale; because widget
    // allocations already come from the device-sized surface, scaling the font
    // sizes here is what makes a HiDPI client actually render at 2x.
    public const int MAX_UI_SCALE = 4;
    public static int ui_scale = 1;

    public static int ui_px (int logical) {
        return logical * ui_scale;
    }

    public class TextHelper : Object {
        public static bool load_ttf (string path) {
            return FontRegistry.load_ttf (path);
        }

        public static bool load_mono_ttf (string path) {
            return FontRegistry.load_mono_ttf (path);
        }

        private static double scaled (double size_px) {
            if (ui_scale <= 1)
                return size_px;
            return size_px * ui_scale;
        }

        public static void measure_text (string text, double size_px, out int out_w, out int out_h) {
            FontRegistry.measure_slot (FontRegistry.slot_for_family ("sans"), text, scaled (size_px), out out_w, out out_h);
        }

        public static (int, int) measure_text_size (string text, double size_px) {
            int w = 0;
            int h = 0;
            FontRegistry.measure_slot (FontRegistry.slot_for_family ("sans"), text, size_px, out w, out h);
            return (w, h);
        }

        public static void draw_text (Context cr, string text, int x, int y, double size_px) {
            FontRegistry.draw_slot (FontRegistry.slot_for_family ("sans"), cr, text, x, y, scaled (size_px));
        }

        public static void measure_mono (string text, double size_px, out int out_w, out int out_h) {
            FontRegistry.measure_slot (FontRegistry.slot_for_family ("mono"), text, scaled (size_px), out out_w, out out_h);
        }

        public static (int, int) measure_mono_size (string text, double size_px) {
            int w = 0;
            int h = 0;
            FontRegistry.measure_slot (FontRegistry.slot_for_family ("mono"), text, size_px, out w, out h);
            return (w, h);
        }

        public static void draw_mono (Context cr, string text, int x, int y, double size_px) {
            FontRegistry.draw_slot (FontRegistry.slot_for_family ("mono"), cr, text, x, y, scaled (size_px));
        }

        // Advance width of one character in the mono font. The editor needs the
        // caret column on every repaint; measuring the prefix would walk every
        // glyph of the line again.
        public static int mono_advance (double size_px) {
            return FontRegistry.mono_advance (scaled (size_px));
        }
    }
}
