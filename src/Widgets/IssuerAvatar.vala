/**
 * A circular initials avatar for an issuer. The colour is picked from the
 * brand palette by hashing the issuer name, the same way as the Windows and
 * Android apps, so an issuer looks the same on every platform.
 */
namespace Mauborgne.IssuerAvatar {

    // number of avatar-N colours in application.css
    private const int PALETTE_SIZE = 8;

    public string initials (string? issuer) {
        if (issuer == null || issuer.strip () == "") {
            return "?";
        }

        var trimmed = issuer.strip ();
        var parts = new Gee.ArrayList<string> ();
        var current = new StringBuilder ();

        unichar c;
        int index = 0;

        while (trimmed.get_next_char (ref index, out c)) {
            if (c == ' ' || c == '-' || c == '_' || c == '.') {
                if (current.len > 0) {
                    parts.add (current.str);
                    current.truncate (0);
                }
            } else {
                current.append_unichar (c);
            }
        }

        if (current.len > 0) {
            parts.add (current.str);
        }

        if (parts.size >= 2) {
            return first_char (parts[0]).up () + first_char (parts[1]).up ();
        }

        // single word: its first two characters
        var word = trimmed;
        var count = word.char_count ();

        if (count >= 2) {
            return word.substring (0, word.index_of_nth_char (2)).up ();
        }

        return word.up ();
    }

    private string first_char (string text) {
        return text.substring (0, text.index_of_nth_char (1));
    }

    /** Stable index into the palette for this issuer. */
    public int color_index (string? issuer) {
        uint32 hash = 0;

        if (issuer != null) {
            unichar c;
            int index = 0;

            while (issuer.get_next_char (ref index, out c)) {
                hash = (hash * 31 + (uint32) c) & 0x7FFFFFFF;
            }
        }

        return (int) (hash % PALETTE_SIZE);
    }

#if ORBYLIS
    /* light enough for dark letters, and to stand out on the dark sidebar */
    private const string[] ICON_COLORS = {
        "#8CC794", "#FFAD7D", "#DCF0DD", "#5A9F63", "#FF9C66", "#C9D3B5", "#FFD3B8", "#A8D5AE"
    };

    /** The same avatar as an icon, for a list that only takes icons: one letter, to be legible at 16 pixels. */
    public Icon icon (string? issuer) {
        var letter = initials (issuer);
        letter = letter.substring (0, letter.index_of_nth_char (1));
        var svg = ("<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32' viewBox='0 0 16 16'>"
                   + "<circle cx='8' cy='8' r='8' fill='%s'/>"
                   + "<text x='8' y='11.6' font-family='sans-serif' font-size='10' font-weight='bold' "
                   + "text-anchor='middle' fill='#17301D'>%s</text></svg>")
            .printf (ICON_COLORS[color_index (issuer)], Markup.escape_text (letter));

        return new BytesIcon (new Bytes (svg.data));
    }
#endif

    public Gtk.Widget create (string? issuer) {
        var label = new Gtk.Label (initials (issuer)) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            width_chars = 2
        };
        label.add_css_class ("pst-avatar");
        label.add_css_class ("pst-avatar-%d".printf (color_index (issuer)));

        return label;
    }
}
