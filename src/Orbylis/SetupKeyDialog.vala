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

        var hint = new Gtk.Label (_("Letters A–Z and digits 2–7, as your provider shows it")) {
            wrap = true,
            max_width_chars = 40,
            xalign = 0
        };
        hint.add_css_class (Granite.CssClass.DIM);
        hint.add_css_class (Granite.CssClass.SMALL);
        column.append (hint);
        add_field (column, _("Note"), note_entry);

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var save_button = add_button (_("Save"), Gtk.ResponseType.ACCEPT);
        save_button.add_css_class (Granite.CssClass.SUGGESTED);
        default_widget = save_button;

        // Save waits for something that can work
        Gtk.Widget save = save_button;
        save.sensitive = false;
        account_name_entry.changed.connect (() => update (save));
        issuer_name_entry.changed.connect (() => update (save));
        setup_key_entry.changed.connect (() => update (save));

        response.connect ((id) => {
            if (id == Gtk.ResponseType.ACCEPT) {
                var secret_key = Mauborgne.SetupKey.normalize (setup_key_entry.text);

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

    private void update (Gtk.Widget save) {
        save.sensitive = (issuer_name_entry.text.strip () != "" || account_name_entry.text.strip () != "")
            && Mauborgne.SetupKey.is_valid (setup_key_entry.text);
    }
}
