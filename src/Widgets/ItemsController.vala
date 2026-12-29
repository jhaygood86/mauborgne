/** A login as typed into the Add or Edit dialog. */
public class Mauborgne.PasswordFields : Object {
    public string site { get; set; default = ""; }
    public string username { get; set; default = ""; }
    public string password { get; set; default = ""; }
}

/** The dialogs each edition shows in its own way. */
public interface Mauborgne.ItemDialogs : Object {
    /** The fields to save, or null if the person cancelled. */
    public abstract async PasswordFields? edit_password (Gtk.Window parent, PasswordFields? current);

    public abstract async bool confirm_delete (Gtk.Window parent, string heading, string body);

    public abstract void message (Gtk.Window parent, string heading, string body);
}

/** The Passkeys and Passwords views and the search over everything, for either edition's window. */
public class Mauborgne.ItemsController : Object {

    public const string PASSCODES = "passcodes";
    public const string PASSKEYS = "passkeys";
    public const string PASSWORDS = "passwords";

    public ItemList list { get; private set; }
    public ItemDetail detail { get; private set; }

    /** The view the window is on. */
    public string view { get; private set; default = PASSCODES; }
    public string query { get; private set; default = ""; }

    /** A search found this, which belongs to another view. */
    public signal void view_wanted (string view);
    public signal void passcode_chosen (OneTimePad pad);

    private unowned Gtk.Window window;
    private ItemStore items;
    private CredentialStore store;
    private ItemDialogs dialogs;
    private Gee.List<Object> passwords = new Gee.ArrayList<Object> ();
    private Gee.List<Object> passkeys = new Gee.ArrayList<Object> ();
    private Gee.List<Object> passcodes = new Gee.ArrayList<Object> ();
    private string? selected = null;
    private string? problem = null;
    private bool locked = false;
    private ulong[] store_ids = {};
    private ulong vault_id = 0;

    public ItemsController (Gtk.Window window, ItemStore items, ItemDialogs dialogs, Trust trust) {
        this.window = window;
        this.items = items;
        this.dialogs = dialogs;
        store = new CredentialStore (items);
        list = new ItemList ();
        detail = new ItemDetail ();
        detail.identity = new ConfirmIdentity (trust);

        list.chosen.connect (choose);
        detail.edit_requested.connect ((entry) => edit.begin (entry));
        detail.delete_requested.connect ((entry) => remove.begin (entry));
        detail.failed.connect ((message) => dialogs.message (this.window, _("Could Not Confirm It Is You"), message));

        store_ids += items.changed.connect (reload);
        store_ids += items.synced.connect (reload);
        vault_id = Vault.get_default ().opened.connect (reload);
        reload ();
    }

    /** The store and the vault outlive the window. */
    public void close () {
        foreach (var id in store_ids) {
            items.disconnect (id);
        }

        store_ids = {};

        if (vault_id != 0) {
            Vault.get_default ().disconnect (vault_id);
            vault_id = 0;
        }
    }

    public void show_view (string name) {
        if (view == name) {
            return;
        }

        view = name;
        refresh ();
    }

    /** Looks through passcodes, passkeys and passwords at once. */
    public void search (string text, Gee.Collection<OneTimePad> pads) {
        query = text.strip ();
        passcodes.clear ();
        passcodes.add_all (pads);
        refresh ();
    }

    /** The selected password, where the view shows one. */
    public PasswordEntry? password {
        get {
            return detail.entry as PasswordEntry;
        }
    }

    public void reload () {
        passwords.clear ();
        passkeys.clear ();
        problem = null;
        locked = Vault.get_default ().locked;

        if (!locked) {
            try {
                passwords.add_all (store.passwords ());
                passkeys.add_all (store.passkeys ());
            } catch (Error e) {
                // never shown as if nothing were saved
                warning ("Could not read the saved items: %s", e.message);
                passwords.clear ();
                passkeys.clear ();
                problem = e.message;
            }
        }

        refresh ();
    }

    private void refresh () {
        var groups = new Gee.ArrayList<Gee.List<Object>> ();
        var unavailable = locked ? _("Locked") : problem != null ? _("Cannot be read") : null;

        if (query != "") {
            groups.add (ItemList.matching (passcodes, query));
            groups.add (ItemList.matching (passkeys, query));
            groups.add (ItemList.matching (passwords, query));
            list.fill ({ _("Passcodes"), _("Passkeys"), _("Passwords") }, groups, selected, _("No results"));
        } else if (view == PASSKEYS) {
            groups.add (ItemList.matching (passkeys, ""));
            list.fill ({}, groups, selected, unavailable ?? _("No passkeys yet"));
        } else {
            groups.add (ItemList.matching (passwords, ""));
            list.fill ({}, groups, selected, unavailable ?? _("No passwords yet"));
        }

        show_detail ();
    }

    private Object? find (string? id) {
        foreach (var entry in view == PASSKEYS ? passkeys : passwords) {
            if (ItemList.id_of (entry) == id) {
                return entry;
            }
        }

        return null;
    }

    private void show_detail () {
        if (view == PASSCODES) {
            return;
        }

        if (locked) {
            var unlock_button = detail.show_placeholder (_("Locked"), _("Unlock to see your passkeys and passwords."),
                                                  _("Unlock…"));
            unlock_button.clicked.connect (() => {
                Vault.get_default ().unlock.begin ((obj, res) => {
                    Vault.get_default ().unlock.end (res);
                    reload ();
                });
            });
            return;
        }

        if (problem != null) {
            detail.show_placeholder (_("Cannot Be Read"), _("What is saved here could not be opened: %s").printf (problem));
            return;
        }

        var entry = find (selected);

        if (entry is PasswordEntry) {
            detail.show_password ((PasswordEntry) entry);
        } else if (entry is PasskeyEntry) {
            detail.show_passkey ((PasskeyEntry) entry);
        } else if (view == PASSKEYS) {
            if (passkeys.size == 0) {
                detail.show_placeholder (_("No Passkeys Yet"),
                                         _("Passkeys you create in apps and browsers, or sync from your other devices, show here."));
            } else {
                detail.show_placeholder (_("Passkeys"), _("Select a passkey to see it."));
            }
        } else if (passwords.size == 0) {
            var add_button = detail.show_placeholder (
                _("No Passwords Yet"), _("Add one, import a file from your browser, or save them from apps."),
                _("Import Passwords From CSV…"));
            add_button.clicked.connect (() => import_file.begin ());
        } else {
            detail.show_placeholder (_("Passwords"), _("Select a password to see it."));
        }
    }

    private void choose (Object entry) {
        var pad = entry as OneTimePad;

        if (pad != null) {
            view_wanted (PASSCODES);
            passcode_chosen (pad);
            return;
        }

        selected = ItemList.id_of (entry);
        var wanted = (entry is PasskeyEntry) ? PASSKEYS : PASSWORDS;

        if (view != wanted) {
            view_wanted (wanted);
        }

        show_detail ();
    }

    private void report (Error e) {
        dialogs.message (window, _("That Did Not Work"), e.message);
    }

    /* Changing what is saved needs the vault open */
    private async bool unlocked () {
        if (Vault.get_default ().locked) {
            yield Vault.get_default ().unlock ();
            reload ();
        }

        return !Vault.get_default ().locked;
    }

    public async void add () {
        if (!yield unlocked ()) {
            return;
        }

        var fields = yield dialogs.edit_password (window, null);

        if (fields == null) {
            return;
        }

        try {
            if (store.find (fields.site, fields.username) != null) {
                dialogs.message (window, _("Already Saved"),
                                 _("There is already a password for this website and user name. Edit that one instead."));
                return;
            }

            var key = store.save_password (fields.site, fields.username, fields.password);
            selected = "password\n%s\n0".printf (key);
            refresh ();
        } catch (Error e) {
            report (e);
        }
    }

    public async void edit (PasswordEntry entry) {
        try {
            // the dialog holds the password
            if (!yield detail.identity.confirm ()) {
                return;
            }

            var fields = yield dialogs.edit_password (window, (PasswordFields) Object.new (
                typeof (PasswordFields), site: entry.site, username: entry.username, password: entry.password));

            if (fields != null) {
                store.update_password (entry, fields.site, fields.username, fields.password);
            }
        } catch (Error e) {
            report (e);
        }
    }

    public async void remove (Object entry) {
        var password = entry is PasswordEntry;
        var who = ItemList.subtitle_of (entry) != ""
            ? _("%s on %s").printf (ItemList.subtitle_of (entry), ItemList.title_of (entry))
            : ItemList.title_of (entry);
        var body = who + "\n\n" + _("It's removed from this computer, your Cloud Backup and your other Mauborgne devices. If it's your only way to sign in there, you could lose access to the account.");

        var heading = password ? _("Delete This Password?") : _("Delete This Passkey?");
        var confirmed = yield dialogs.confirm_delete (window, heading, body);

        if (!confirmed) {
            return;
        }

        if (!yield unlocked ()) {
            return;
        }

        try {
            selected = null;

            if (password) {
                store.remove_password ((PasswordEntry) entry);
            } else {
                store.remove_passkey ((PasskeyEntry) entry);
            }
        } catch (Error e) {
            report (e);
        }
    }

    public async void import_file () {
        if (!yield unlocked ()) {
            return;
        }

        var filter = new Gtk.FileFilter () {
            name = _("Password files (CSV)")
        };
        filter.add_suffix ("csv");
        var filters = new ListStore (typeof (Gtk.FileFilter));
        filters.append (filter);

        var chooser = new Gtk.FileDialog () {
            title = _("Import Passwords"),
            filters = filters
        };

        try {
            var file = yield chooser.open (window, null);
            import_from (file);
        } catch (Gtk.DialogError e) {
            // closed without choosing
        } catch (Error e) {
            report (e);
        }
    }

    public void import_from (File file) throws Error {
        uint8[] contents;
        file.load_contents (null, out contents, null);

        var csv = PasswordCsv.parse ((string) contents);
        var summary = store.import (csv.logins);
        var lines = ngettext ("%d password added.", "%d passwords added.", summary.added).printf (summary.added);

        if (summary.unchanged > 0) {
            lines += "\n" + _("Already saved: %d.").printf (summary.unchanged);
        }

        if (summary.different > 0) {
            lines += "\n" + _("Saved with a different password and left as they were: %d.").printf (summary.different);
        }

        if (csv.skipped > 0) {
            lines += "\n" + _("Without a website or password, so skipped: %d.").printf (csv.skipped);
        }

        lines += "\n\n" + _("The file holds your passwords unprotected. Delete it once you are done.");
        dialogs.message (window, _("Passwords Imported"), lines);
    }
}
