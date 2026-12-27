/**
 * A Granite dialog that opens and closes the way the shared flows expect: present it over a widget,
 * hear closed once, and force_close it when the work behind it is done.
 */
public class Mauborgne.Dialog : Granite.Dialog {

    public signal void closed ();

    /** False while something that must not be interrupted is running. */
    public bool can_close { get; set; default = true; }

    private bool forced = false;
    private bool finished = false;

    construct {
        modal = true;

        close_request.connect (() => {
            if (!can_close && !forced) {
                return true;
            }

            if (!finished) {
                finished = true;
                closed ();
            }

            return false;
        });
    }

    public new void present (Gtk.Widget? parent) {
        var window = parent as Gtk.Window;

        if (window == null && parent != null) {
            window = parent.get_root () as Gtk.Window;
        }

        transient_for = window;
        base.present ();
    }

    public void force_close () {
        forced = true;
        close ();
    }

    /** The column a dialog's content goes in. */
    protected Gtk.Box add_column () {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
            margin_start = 12,
            margin_end = 12,
            margin_bottom = 12
        };
        get_content_area ().append (box);

        return box;
    }

    /** A labelled field, as in a Granite form. */
    protected static void add_field (Gtk.Box column, string label, Gtk.Widget field) {
        var group = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
        group.append (new Granite.HeaderLabel (label));
        group.append (field);
        column.append (group);
    }
}
