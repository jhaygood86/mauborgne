/* The brand's dark palette, laid over the light stylesheet while the system asks for dark. */
public class Mauborgne.DarkStyle : Object {

    private Gdk.Display display;
    private Gtk.CssProvider provider = new Gtk.CssProvider ();
    private uint priority;
    private bool added = false;

    public DarkStyle (Gdk.Display display, string resource, uint priority) {
        this.display = display;
        this.priority = priority;
        provider.load_from_resource (resource);
    }

    public bool dark {
        get {
            return added;
        }
        set {
            if (value == added) {
                return;
            }

            added = value;

            // added after the light stylesheet at the same priority, so it wins
            if (added) {
                Gtk.StyleContext.add_provider_for_display (display, provider, priority);
            } else {
                Gtk.StyleContext.remove_provider_for_display (display, provider);
            }
        }
    }
}
