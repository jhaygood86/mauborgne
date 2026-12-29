/** Add or Edit a password, in a libadwaita dialog. */
private class Mauborgne.PasswordEditDialog : Adw.Dialog {

    public signal void save_requested (PasswordFields fields);

    public PasswordEditDialog (PasswordFields? current) {
        title = current == null ? _("Add Password") : _("Edit Password");
        content_width = 400;

        var website = new Adw.EntryRow () {
            title = _("Website"),
            text = current != null ? current.site : "",
            input_purpose = Gtk.InputPurpose.URL,
            activates_default = true
        };
        var username = new Adw.EntryRow () {
            title = _("User Name"),
            text = current != null ? current.username : "",
            activates_default = true
        };
        var password = new Adw.PasswordEntryRow () {
            title = _("Password"),
            text = current != null ? current.password : "",
            activates_default = true
        };

        var group = new Adw.PreferencesGroup () {
            margin_top = 12,
            margin_bottom = 24,
            margin_start = 12,
            margin_end = 12
        };
        group.add (website);
        group.add (username);
        group.add (password);

        var cancel = new Gtk.Button.with_label (_("Cancel"));
        var save = new Gtk.Button.with_label (_("Save"));
        save.add_css_class ("suggested-action");
        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false
        };
        header.pack_start (cancel);
        header.pack_end (save);

        var view = new Adw.ToolbarView () {
            content = group
        };
        view.add_top_bar (header);
        child = view;
        default_widget = save;

        Callback check = () => {
            save.sensitive = RelyingParty.host_of (website.text) != null && password.text != "";
        };
        website.changed.connect (() => check ());
        password.changed.connect (() => check ());
        check ();

        cancel.clicked.connect (() => close ());
        save.clicked.connect (() => {
            var fields = new PasswordFields () {
                site = RelyingParty.host_of (website.text),
                username = username.text,
                password = password.text
            };
            save_requested (fields);
            close ();
        });
    }

    private delegate void Callback ();
}

public class Mauborgne.AdwItemDialogs : Object, ItemDialogs {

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
        var dialog = new Adw.AlertDialog (heading, body) {
            default_response = "cancel",
            close_response = "cancel"
        };
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("delete", _("Delete"));
        dialog.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);

        var response = yield dialog.choose (parent, null);

        return response == "delete";
    }

    public void message (Gtk.Window parent, string heading, string body) {
        var dialog = new Adw.AlertDialog (heading, body);
        dialog.add_response ("close", _("Close"));
        dialog.present (parent);
    }
}
