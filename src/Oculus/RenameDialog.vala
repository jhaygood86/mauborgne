public class Mauborgne.RenameDialog : Mauborgne.Dialog {

    public signal void renamed (string name);

    public string current { get; construct; }

    private Gtk.Entry entry;

    public RenameDialog (string current) {
        Object (current: current);
    }

    construct {
        title = _("Rename Issuer");

        entry = new Gtk.Entry () {
            text = current,
            activates_default = true
        };
        add_field (add_column (), _("Rename Issuer"), entry);

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var rename = add_button (_("Rename"), Gtk.ResponseType.ACCEPT);
        rename.add_css_class (Granite.CssClass.SUGGESTED);
        default_widget = rename;

        response.connect ((id) => {
            if (id == Gtk.ResponseType.ACCEPT) {
                renamed (entry.text);
            }

            close ();
        });
    }
}
