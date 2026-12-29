public class OneTimePadView : PadViewBase {

    private Gtk.Stack stack;
    private Adw.WindowTitle header_title;
    private Adw.HeaderBar codeview_header;
    private Adw.ToastOverlay toasts;
    private Gtk.Stack views;
    private Gtk.Widget? switcher = null;
    private bool switcher_in_header = true;
    // one slot each side of the switcher, as wide in every view, so that it holds still between them
    private Gtk.Stack start_tools;
    private Gtk.Stack end_tools;
    private string issuer = "";
    private string? other_view = null;

    construct {
        Gtk.Button edit_button;
        Gtk.Button delete_button;

        header_title = new Adw.WindowTitle ("", "");

        codeview_header = new Adw.HeaderBar () {
            title_widget = header_title
        };

        var welcome_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            halign = Gtk.Align.CENTER
        };
        welcome_list.add_css_class ("boxed-list");

        //add_welcome_row (welcome_list, "screenshot", _("Add Passcode From Screenshot"),
        //    _("Add a passcode using a screenshot of a QR code"));

        add_welcome_row (welcome_list, "aegis", _("Import From Aegis Vault…"),
            _("Add a passcode using an export of an Aegis encrypted JSON vault file"));

        add_welcome_row (welcome_list, "image-x-generic", _("Add Passcode From QR Code Image…"),
            _("Add a passcode using an image file that contains a QR Code"));

        add_welcome_row (welcome_list, "dialog-password", _("Add Passcode From Setup Key…"),
            _("Add a passcode using a setup key"));

        welcome_list.row_activated.connect ((row) => welcome_screen_activated (row.get_index ()));

        var welcome_screen = new Adw.StatusPage () {
            title = _("Add a Passcode"),
            description = _("Add a passcode from a provider"),
            icon_name = "io.github.jhaygood86.mauborgne",
            child = welcome_list,
            vexpand = true
        };

        stack = new Gtk.Stack ();
        stack.add_named (welcome_screen, "welcome");
        stack.add_named (code_view, "code");
        stack.vexpand = true;

        // the passcodes, or what the window puts beside them
        views = new Gtk.Stack ();
        views.add_named (stack, "passcodes");

        toasts = new Adw.ToastOverlay () {
            child = views,
            vexpand = true
        };

        append (codeview_header);
        append (toasts);

        var copy_button = new Gtk.Button.from_icon_name ("edit-copy-symbolic") {
            tooltip_text = _("Copy"),
        };

        copy_button.clicked.connect (copy);



        var export_menu = new Menu ();
        export_menu.append (_("Export as QR Code…"), "export.qr");
        export_menu.append (_("Export This Passcode to Aegis…"), "export.aegis");
        export_menu.append (_("Export All Passcodes to Aegis…"), "export.all");

        var export_button = new Gtk.MenuButton () {
            icon_name = "document-send-symbolic",
            tooltip_text = _("Export"),
            menu_model = export_menu
        };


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

        delete_button = new Gtk.Button.from_icon_name ("user-trash-symbolic") {
            tooltip_text = _("Delete"),
        };

        delete_button.clicked.connect (remove_pad);



        edit_button = new Gtk.Button.from_icon_name ("document-edit-symbolic") {
            tooltip_text = _("Edit"),
        };

        edit_button.clicked.connect (edit);

        start_tools = new Gtk.Stack ();
        start_tools.add_named (copy_button, "passcodes");
        start_tools.add_named (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0), "items");
        codeview_header.pack_start (start_tools);

        var tools = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            halign = Gtk.Align.END
        };
        tools.append (edit_button);
        tools.append (delete_button);
        tools.append (export_button);
        end_tools = new Gtk.Stack ();
        end_tools.add_named (tools, "passcodes");
        end_tools.add_named (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0), "items");
        codeview_header.pack_end (end_tools);

        bind_property ("has-pad", delete_button, "sensitive", BindingFlags.SYNC_CREATE);
        bind_property ("has-pad", copy_button, "sensitive", BindingFlags.SYNC_CREATE);
        bind_property ("has-pad", edit_button, "sensitive", BindingFlags.SYNC_CREATE);
    }

    /** Puts the view switcher in the header bar; the other views' content goes beside the passcodes'. */
    internal void add_views (Gtk.Widget switcher, Gtk.Widget items) {
        this.switcher = switcher;
        views.add_named (items, "items");
        place_switcher (switcher_in_header);
    }

    /** A narrow window has no room for the switcher up here: the issuer's name takes its place again. */
    internal void place_switcher (bool in_header) {
        switcher_in_header = in_header;
        codeview_header.title_widget = in_header && switcher != null ? switcher : (Gtk.Widget) header_title;
    }

    /** The passcodes, or another view under its own name. */
    internal void show_passcodes (bool passcodes, string name) {
        other_view = passcodes ? null : name;
        header_title.title = other_view ?? issuer;
        var shown = passcodes ? "passcodes" : "items";
        views.visible_child_name = shown;
        start_tools.visible_child_name = shown;
        end_tools.visible_child_name = shown;
    }

    internal void notify_user (string message) {
        toasts.add_toast (new Adw.Toast (message));
    }

    internal void copy () {
        if (pad == null) {
            return;
        }

        copy_code_to_clipboard ();
        toasts.add_toast (new Adw.Toast (_("Code copied")));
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

        var toast = new Adw.Toast (_("Passcode deleted")) {
            button_label = _("Undo"),
            timeout = Mauborgne.PendingDelete.SECONDS
        };
        toast.button_clicked.connect (() => undo_delete_requested ());
        toasts.add_toast (toast);
    }

    private void add_welcome_row (Gtk.ListBox list, string icon_name, string title, string subtitle) {
        var row = new Adw.ActionRow () {
            title = title,
            subtitle = subtitle,
            activatable = true
        };
        row.add_prefix (new Gtk.Image.from_icon_name (icon_name));
        row.add_suffix (new Gtk.Image.from_icon_name ("go-next-symbolic"));

        list.append (row);
    }

    private void welcome_screen_activated (int index) {
        //if (index == 0) {
        //    add_code_from_screenshot_clicked ();
        //}

        if (index == 0) {
            add_code_from_aegis_clicked ();
        }

        if (index == 1) {
            add_code_from_qr_code_image_clicked ();
        }

        if (index == 2) {
            add_code_from_setup_key_clicked ();
        }
    }

    protected override void show_welcome () {
        show_issuer ("");
        stack.visible_child_name = "welcome";
    }

    protected override void show_code () {
        stack.visible_child_name = "code";
    }

    protected override void show_issuer (string name) {
        issuer = name;
        header_title.title = other_view ?? issuer;
    }
}
