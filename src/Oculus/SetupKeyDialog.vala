public class SetupKeyDialog : Mauborgne.Dialog {
    public signal void save_requested (OneTimePad pad);

    private Gtk.Entry issuer_name_entry;
    private Gtk.Entry account_name_entry;
    private Gtk.PasswordEntry setup_key_entry;
    private Gtk.Entry note_entry;

    construct {
        title = _("Add Passcode From Setup Key");
        default_width = 400;

        issuer_name_entry = new Gtk.Entry () {
            activates_default = true
        };
        account_name_entry = new Gtk.Entry () {
            activates_default = true
        };
        setup_key_entry = new Gtk.PasswordEntry () {
            show_peek_icon = true,
            activates_default = true
        };
        note_entry = new Gtk.Entry () {
            activates_default = true
        };

        var column = add_column ();
        add_field (column, _("Issuer Name"), issuer_name_entry);
        add_field (column, _("Account Name"), account_name_entry);
        add_field (column, _("Setup Key"), setup_key_entry);
        add_field (column, _("Note"), note_entry);

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var save_button = add_button (_("Save"), Gtk.ResponseType.ACCEPT);
        save_button.add_css_class (Granite.CssClass.SUGGESTED);
        default_widget = save_button;

        response.connect ((id) => {
            if (id == Gtk.ResponseType.ACCEPT) {
                var secret_key = setup_key_entry.text.replace (" ", "");

                try {
                    save_requested (new OneTimePad.from_secret_key (issuer_name_entry.text, account_name_entry.text,
                                                                    secret_key, note_entry.text));
                } catch (Error e) {
                    warning ("Could not add the passcode: %s", e.message);
                }
            }

            close ();
        });
    }
}
