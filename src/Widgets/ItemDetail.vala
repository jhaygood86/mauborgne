/** What is shown of a passkey or a password, and what stands in its place when there is none to show. */
public class Mauborgne.ItemDetail : Gtk.Box {

    private const uint CLIPBOARD_SECONDS = 60;
    private const string MASK = "••••••••••••";

    public signal void delete_requested (Object entry);
    public signal void edit_requested (PasswordEntry entry);
    public signal void copied (string what);
    public signal void failed (string message);

    public ConfirmIdentity? identity { get; set; }

    public Object? entry { get; private set; }

    private Gtk.Box column;

    construct {
        orientation = Gtk.Orientation.VERTICAL;
        column = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
            valign = Gtk.Align.CENTER,
            margin_top = 24,
            margin_bottom = 24,
            margin_start = 24,
            margin_end = 24
        };
        append (new Gtk.ScrolledWindow () {
            child = new Gtk.Box (Gtk.Orientation.VERTICAL, 0),
            vexpand = true,
            hexpand = true,
            hscrollbar_policy = Gtk.PolicyType.NEVER
        });
        var scrolled = (Gtk.ScrolledWindow) get_first_child ();
        column.width_request = 280;
        column.halign = Gtk.Align.CENTER;
        column.vexpand = true;
        scrolled.child = column;
    }

    private void clear () {
        entry = null;

        while (column.get_first_child () != null) {
            column.remove (column.get_first_child ());
        }
    }

    private Gtk.Label text (string value, string? css = null) {
        var label = new Gtk.Label (value) {
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            max_width_chars = 40,
            justify = Gtk.Justification.CENTER
        };

        if (css != null) {
            label.add_css_class (css);
        }

        column.append (label);

        return label;
    }

    /** A title, an explanation and perhaps the way forward. */
    public Gtk.Button? show_placeholder (string title, string description, string? action = null) {
        clear ();
        text (title, "title-2");
        text (description);

        if (action == null) {
            return null;
        }

        var button = new Gtk.Button.with_label (action) {
            halign = Gtk.Align.CENTER,
            margin_top = 12
        };
        column.append (button);

        return button;
    }

    public void show_password (PasswordEntry password) {
        clear ();
        entry = password;
        text (password.title, "title-2");
        text (_("Password"), "dim-label");

        var rows = card ();
        row (rows, _("User Name"), password.username).append (
            tool ("edit-copy-symbolic", _("Copy User Name"), () => copy (password.username, false)));

        Gtk.Label value;
        var buttons = row (rows, _("Password"), MASK, out value);
        var secret = value;
        var shown = false;
        buttons.append (tool ("view-reveal-symbolic", _("Show Password"), () => {
            if (shown) {
                shown = false;
                secret.label = MASK;
                return;
            }

            confirmed.begin ((obj, res) => {
                if (confirmed.end (res)) {
                    shown = true;
                    secret.label = password.password;
                }
            });
        }));
        buttons.append (tool ("edit-copy-symbolic", _("Copy Password"), () => copy_password (password)));
        website (rows, password.site);

        var edit = new Gtk.Button.with_label (_("Edit…"));
        edit.clicked.connect (() => edit_requested (password));
        actions (password, _("Delete Password…"), edit);
    }

    public void show_passkey (PasskeyEntry passkey) {
        clear ();
        entry = passkey;
        text (passkey.rp_id, "title-2");
        text (_("Passkey"), "dim-label");

        var rows = card ();
        website (rows, passkey.rp_id);
        row (rows, _("Account"), passkey.username);
        row (rows, _("Name"), passkey.display_name);
        text (_("Apps and browsers can sign in with this."), "dim-label");
        actions (passkey, _("Delete Passkey…"), null);
    }

    public void copy_password (PasswordEntry password) {
        confirmed.begin ((obj, res) => {
            if (confirmed.end (res)) {
                copy (password.password, true);
            }
        });
    }

    private async bool confirmed () {
        if (identity == null) {
            return false;
        }

        try {
            return yield identity.confirm ();
        } catch (Error e) {
            failed (e.message);
            return false;
        }
    }

    /* A password is marked secret for clipboard histories, and taken back after a minute if still there */
    private void copy (string value, bool secret) {
        var clipboard = get_clipboard ();
        var held = Value (typeof (string));
        held.set_string (value);
        var provider = new Gdk.ContentProvider.for_value (held);

        if (secret) {
            provider = new Gdk.ContentProvider.union ({
                provider,
                new Gdk.ContentProvider.for_bytes ("x-kde-passwordManagerHint", new Bytes ("secret".data))
            });
        }

        clipboard.set_content (provider);
        copied (secret ? _("Password copied") : _("User name copied"));

        if (secret) {
            Timeout.add_seconds (CLIPBOARD_SECONDS, () => {
                if (clipboard.get_content () == provider) {
                    clipboard.set_content (null);
                }

                return Source.REMOVE;
            });
        }
    }

    private Gtk.ListBox card () {
        var rows = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            margin_top = 12
        };
        rows.add_css_class ("boxed-list");
        column.append (rows);

        return rows;
    }

    private Gtk.Box row (Gtk.ListBox rows, string caption, string value, out Gtk.Label shown = null) {
        var labels = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true
        };
        var heading = new Gtk.Label (caption) {
            xalign = 0
        };
        heading.add_css_class ("caption");
        heading.add_css_class ("dim-label");
        labels.append (heading);
        shown = new Gtk.Label (value) {
            xalign = 0,
            selectable = false,
            ellipsize = Pango.EllipsizeMode.END,
            max_width_chars = 32
        };
        labels.append (shown);

        var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            valign = Gtk.Align.CENTER
        };
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            margin_top = 8,
            margin_bottom = 8,
            margin_start = 12,
            margin_end = 8
        };
        box.append (labels);
        box.append (buttons);
        rows.append (new Gtk.ListBoxRow () {
            child = box,
            activatable = false
        });

        return buttons;
    }

    private delegate void Clicked ();

    private static Gtk.Button tool (string icon, string tooltip, owned Clicked clicked) {
        var button = new Gtk.Button.from_icon_name (icon) {
            tooltip_text = tooltip
        };
        button.add_css_class ("flat");
        button.clicked.connect (() => clicked ());

        return button;
    }

    private void website (Gtk.ListBox rows, string host) {
        row (rows, _("Website"), host).append (tool ("adw-external-link-symbolic", _("Open Website"), () => {
            new Gtk.UriLauncher ("https://" + host).launch.begin (get_root () as Gtk.Window, null);
        }));
    }

    private void actions (Object shown, string delete_label, Gtk.Button? first) {
        var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            halign = Gtk.Align.CENTER,
            margin_top = 12
        };

        if (first != null) {
            buttons.append (first);
        }

        var delete_button = new Gtk.Button.with_label (delete_label);
        delete_button.add_css_class ("destructive-action");
        delete_button.clicked.connect (() => delete_requested (shown));
        buttons.append (delete_button);
        column.append (buttons);
    }
}
