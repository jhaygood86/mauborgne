public class OneTimePadView : PadViewBase {

    private Gtk.Stack stack;
    private Gtk.Label header_issuer;
    private Gtk.HeaderBar header;
    private Gtk.Overlay overlay;
    private Granite.Toast copied_toast;
    private Granite.Toast deleted_toast;
    private Gtk.Stack views;
    private Granite.Toast notice_toast;
    // one slot each side of the switcher, as wide in every view, so that it holds still between them
    private Gtk.Stack start_tools;
    private Gtk.Stack end_tools;

    construct {
        header_issuer = new Gtk.Label (null) {
            ellipsize = Pango.EllipsizeMode.END
        };
        header_issuer.add_css_class (Granite.CssClass.DIM);

        header = new Gtk.HeaderBar () {
            title_widget = header_issuer,
            // the window buttons of the end side, wherever the system puts them
            show_title_buttons = true
        };
        header.decoration_layout = end_buttons ();

        var welcome = new Granite.Placeholder (_("Add a Passcode")) {
            description = _("Add a passcode from a provider"),
            icon = new ThemedIcon ("io.github.jhaygood86.mauborgne")
        };
        welcome.append_button (new ThemedIcon ("document-import"), _("Import From Aegis Vault…"),
            _("Add a passcode using an export of an Aegis encrypted JSON vault file")).clicked.connect (
            () => add_code_from_aegis_clicked ());
        welcome.append_button (new ThemedIcon ("image-x-generic"), _("Add Passcode From QR Code Image…"),
            _("Add a passcode using an image file that contains a QR Code")).clicked.connect (
            () => add_code_from_qr_code_image_clicked ());
        welcome.append_button (new ThemedIcon ("dialog-password"), _("Add Passcode From Setup Key…"),
            _("Add a passcode using a setup key")).clicked.connect (() => add_code_from_setup_key_clicked ());

        stack = new Gtk.Stack () {
            vexpand = true
        };
        // taller than a small window
        stack.add_named (new Gtk.ScrolledWindow () {
            child = welcome,
            hscrollbar_policy = Gtk.PolicyType.NEVER
        }, "welcome");
        stack.add_named (code_view, "code");

        copied_toast = new Granite.Toast (_("Code copied"));

        // the passcodes, or what the window puts beside them
        views = new Gtk.Stack ();
        views.add_named (stack, "passcodes");

        overlay = new Gtk.Overlay () {
            child = views
        };
        // solid under Stained Glass, where the header above it is see-through
        overlay.add_css_class ("pst-page");
        overlay.add_overlay (copied_toast);

        deleted_toast = new Granite.Toast (_("Passcode deleted"));
        deleted_toast.set_default_action (_("Undo"));
        deleted_toast.default_action.connect (() => undo_delete_requested ());
        overlay.add_overlay (deleted_toast);

        notice_toast = new Granite.Toast ("");
        overlay.add_overlay (notice_toast);

        append (header);
        append (overlay);

        var copy_button = tool_button ("edit-copy", _("Copy"), { "<Ctrl>c" });
        copy_button.clicked.connect (copy);

        var export_button = new Gtk.MenuButton () {
            icon_name = "document-export",
            tooltip_text = _("Export"),
            menu_model = export_menu ()
        };

        var delete_button = tool_button ("edit-delete", _("Delete"), {});
        delete_button.clicked.connect (remove_pad);

        var edit_button = tool_button ("document-edit", _("Edit"), { "F2" });
        edit_button.clicked.connect (edit);

        start_tools = new Gtk.Stack ();
        start_tools.add_named (copy_button, "passcodes");
        start_tools.add_named (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0), "items");
        header.pack_start (start_tools);

        var tools = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            halign = Gtk.Align.END
        };
        tools.append (edit_button);
        tools.append (delete_button);
        tools.append (export_button);
        end_tools = new Gtk.Stack ();
        end_tools.add_named (tools, "passcodes");
        header.pack_end (end_tools);

        bind_property ("has-pad", copy_button, "sensitive", BindingFlags.SYNC_CREATE);
        bind_property ("has-pad", delete_button, "sensitive", BindingFlags.SYNC_CREATE);
        bind_property ("has-pad", edit_button, "sensitive", BindingFlags.SYNC_CREATE);

        var actions = new SimpleActionGroup ();
        var qr = new SimpleAction ("qr", null);
        qr.activate.connect (() => new ExportWindow (pad).present (this));
        var aegis = new SimpleAction ("aegis", null);
        aegis.activate.connect (() => export_pad_as_aegis (pad));
        var all = new SimpleAction ("all", null);
        all.activate.connect (() => export_all_pads_as_aegis ());
        actions.add_action (qr);
        actions.add_action (aegis);
        actions.add_action (all);
        insert_action_group ("export", actions);

        bind_property ("has-pad", qr, "enabled", BindingFlags.SYNC_CREATE);
        bind_property ("has-pad", aegis, "enabled", BindingFlags.SYNC_CREATE);
    }

    /** Puts the view switcher where the issuer's name was; the other views' content goes beside the passcodes'. */
    internal void add_views (Gtk.Widget switcher, Gtk.Widget items, Gtk.Widget item_tools, Gtk.Widget search) {
        header.title_widget = switcher;
        views.add_named (items, "items");
        end_tools.add_named (item_tools, "items");
        // left of the buttons
        header.pack_end (search);
    }

    internal void show_passcodes (bool passcodes) {
        var shown = passcodes ? "passcodes" : "items";
        views.visible_child_name = shown;
        start_tools.visible_child_name = shown;
        end_tools.visible_child_name = shown;
    }

    internal void notify_user (string message) {
        notice_toast.title = message;
        notice_toast.send_notification ();
    }

    private static string end_buttons () {
        var layout = Gtk.Settings.get_default ().gtk_decoration_layout ?? ":maximize";
        var colon = layout.index_of_char (':');

        return colon < 0 ? ":" : layout.substring (colon);
    }

    private static Gtk.Button tool_button (string icon, string label, string[] accels) {
        var button = new Gtk.Button.from_icon_name (icon) {
            tooltip_markup = Granite.markup_accel_tooltip (accels, label)
        };

        return button;
    }

    private static MenuModel export_menu () {
        var menu = new Menu ();
        menu.append (_("Export as QR Code…"), "export.qr");
        menu.append (_("Export This Passcode to Aegis…"), "export.aegis");
        menu.append (_("Export All Passcodes to Aegis…"), "export.all");

        return menu;
    }

    internal void copy () {
        if (pad == null) {
            return;
        }

        copy_code_to_clipboard ();
        copied_toast.send_notification ();
    }

    internal void edit () {
        if (pad == null) {
            return;
        }

        var dialog = new EditDialog (pad);
        dialog.save_requested.connect ((saved) => {
            save_requested (saved);
            refresh ();
        });
        dialog.present (this);
    }

    /** Nothing is asked: the passcode goes at once and can be brought back for a few seconds. */
    private void remove_pad () {
        var target = pad;

        if (target == null) {
            return;
        }

        // deleting is a change to what is saved, so it needs the vault open
        if (Vault.get_default ().locked) {
            Vault.get_default ().unlock.begin ();
            return;
        }

        pad = null;
        delete_requested (target);
        deleted_toast.send_notification ();
    }

    /** With the sidebar hidden, this header bar carries the window's buttons of both sides. */
    internal void set_all_window_buttons (bool all) {
        header.decoration_layout = all ? Gtk.Settings.get_default ().gtk_decoration_layout : end_buttons ();
    }

    protected override void show_welcome () {
        header_issuer.label = "";
        stack.visible_child_name = "welcome";
    }

    protected override void show_code () {
        stack.visible_child_name = "code";
    }

    protected override void show_issuer (string name) {
        header_issuer.label = name;
    }
}
