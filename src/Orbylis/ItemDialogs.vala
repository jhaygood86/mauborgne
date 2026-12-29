/** Add or Edit a password, in a Granite dialog. */
private class Mauborgne.PasswordEditDialog : Mauborgne.Dialog {

    public signal void save_requested (PasswordFields fields);

    public PasswordEditDialog (PasswordFields? current) {
        title = current == null ? _("Add Password") : _("Edit Password");
        default_width = 400;

        var website = new Gtk.Entry () {
            text = current != null ? current.site : "",
            placeholder_text = "example.com",
            activates_default = true
        };
        var username = new Gtk.Entry () {
            text = current != null ? current.username : "",
            activates_default = true
        };
        var password = new Gtk.PasswordEntry () {
            text = current != null ? current.password : "",
            show_peek_icon = true,
            activates_default = true
        };

        var column = add_column ();
        add_field (column, _("Website"), website);
        add_field (column, _("User Name"), username);
        add_field (column, _("Password"), password);

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var save = add_button (_("Save"), Gtk.ResponseType.ACCEPT);
        save.add_css_class (Granite.CssClass.SUGGESTED);
        default_widget = save;

        Callback check = () => {
            save.sensitive = RelyingParty.host_of (website.text) != null && password.text != "";
        };
        website.changed.connect (() => check ());
        password.changed.connect (() => check ());
        check ();

        response.connect ((id) => {
            if (id == Gtk.ResponseType.ACCEPT) {
                var fields = new PasswordFields () {
                    site = RelyingParty.host_of (website.text),
                    username = username.text,
                    password = password.text
                };
                save_requested (fields);
            }

            close ();
        });
    }

    private delegate void Callback ();
}

public class Mauborgne.OrbylisItemDialogs : Object, ItemDialogs {

    public async PasswordFields? edit_password (Gtk.Window parent, PasswordFields? current) {
        var dialog = new PasswordEditDialog (current);
        PasswordFields? saved = null;
        dialog.save_requested.connect ((fields) => saved = fields);
        dialog.closed.connect (() => Idle.add (edit_password.callback));
        dialog.present (parent);
        yield;

        return saved;
    }

    public async bool confirm_delete (Gtk.Window parent, string heading, string body) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (heading, body, "edit-delete",
                                                                          Gtk.ButtonsType.CANCEL);
        dialog.transient_for = parent;
        dialog.modal = true;
        var delete_button = dialog.add_button (_("Delete"), Gtk.ResponseType.ACCEPT);
        delete_button.add_css_class (Granite.CssClass.DESTRUCTIVE);

        var accepted = false;
        dialog.response.connect ((id) => {
            accepted = id == Gtk.ResponseType.ACCEPT;
            dialog.destroy ();
            Idle.add (confirm_delete.callback);
        });
        dialog.present ();
        yield;

        return accepted;
    }

    public void message (Gtk.Window parent, string heading, string body) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (heading, body, "dialog-information",
                                                                          Gtk.ButtonsType.CLOSE);
        dialog.transient_for = parent;
        dialog.modal = true;
        dialog.response.connect (() => dialog.destroy ());
        dialog.present ();
    }
}
