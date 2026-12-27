/* The sidebar's grouping by issuer, and the brand logos beside it. */

public class IssuerGroup : Object {
    public string issuer { get; construct; }
    public Gee.List<OneTimePad> pads { get; default = new Gee.ArrayList<OneTimePad> (); }

    public IssuerGroup (string issuer) {
        Object (issuer: issuer);
    }

    /** The library's passcodes of one type, by issuer, in the library's order. */
    public static Gee.List<IssuerGroup> of (OneTimePadLibrary library, OneTimePadType type, string hidden = "") {
        var groups = new Gee.ArrayList<IssuerGroup> ();
        var by_issuer = new Gee.HashMap<string, IssuerGroup> ();

        foreach (var pad in library.get_set ()) {
            if (pad.pad_type != type || pad.identity == hidden) {
                continue;
            }

            if (!by_issuer.has_key (pad.issuer)) {
                by_issuer[pad.issuer] = new IssuerGroup (pad.issuer);
                groups.add (by_issuer[pad.issuer]);
            }

            by_issuer[pad.issuer].pads.add (pad);
        }

        return groups;
    }
}

public class BrandIcons : Object {
    private KeyFile mapping = new KeyFile ();

    construct {
        try {
            mapping.load_from_data_dirs ("io.github.jhaygood86.mauborgne/brand_mapping.ini", null, KeyFileFlags.NONE);
        } catch (Error e) {
            debug ("No brand icons: %s", e.message);
        }
    }

    /** The themed icon name for a known brand, or null. */
    public string? icon_name (Gdk.Display display, string issuer) {
        try {
            var name = mapping.get_string ("Brand Icons", issuer) + "-symbolic";

            return Gtk.IconTheme.get_for_display (display).has_icon (name) ? name : null;
        } catch (Error e) {
            return null;
        }
    }
}
