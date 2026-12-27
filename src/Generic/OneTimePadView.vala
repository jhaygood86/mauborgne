public class OneTimePadView : PadViewBase {

    private Gtk.Stack stack;
    private Adw.WindowTitle header_title;
    private Adw.HeaderBar codeview_header;

    construct {
        Gtk.Button edit_button;
        Gtk.Button delete_button;

        header_title = new Adw.WindowTitle ("Mauborgne", "");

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

        add_welcome_row (welcome_list, "aegis", _("Add Passcode From Aegis JSON"),
            _("Add a passcode using an export of an Aegis encrypted JSON vault file"));

        add_welcome_row (welcome_list, "image-x-generic", _("Add Passcode From QR Code Image File"),
            _("Add a passcode using an image file that contains a QR Code"));

        add_welcome_row (welcome_list, "dialog-password", _("Add Passcode From Setup Key"),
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

        append (codeview_header);
        append (stack);

        var copy_button = new Gtk.Button.from_icon_name ("edit-copy-symbolic") {
            tooltip_text = _("Copy"),
        };

        copy_button.clicked.connect(() => {
            copy_code_to_clipboard ();
        });

        codeview_header.pack_start(copy_button);

        // A dialog rather than a popover: the popover stayed visible on screen after closing under WSLg
        var export_button = new Gtk.Button.from_icon_name ("document-send-symbolic") {
            tooltip_text = _("Export")
        };

        export_button.clicked.connect(() => {
            var dialog = new Adw.AlertDialog (_("Export"), null) {
                close_response = "cancel"
            };
            dialog.add_response ("cancel", _("Cancel"));
            dialog.add_response ("qr", _("Export as QR Code"));
            dialog.add_response ("aegis", _("Export this passcode as Aegis Vault JSON"));
            dialog.add_response ("aegis-all", _("Export all passcodes as Aegis Vault JSON"));

            dialog.set_response_enabled ("qr", has_pad);
            dialog.set_response_enabled ("aegis", has_pad);

            dialog.response.connect ((response) => {
                switch (response) {
                    case "qr":
                        new ExportWindow (pad).present (this);
                        break;
                    case "aegis":
                        export_pad_as_aegis (pad);
                        break;
                    case "aegis-all":
                        export_all_pads_as_aegis ();
                        break;
                }
            });

            dialog.present (this);
        });

        codeview_header.pack_end(export_button);

        delete_button = new Gtk.Button.from_icon_name ("user-trash-symbolic") {
            tooltip_text = _("Delete"),
        };

        delete_button.clicked.connect(() => {
            delete_requested (pad);
            pad = null;
        });

        codeview_header.pack_end(delete_button);

        edit_button = new Gtk.Button.from_icon_name ("document-edit-symbolic") {
            tooltip_text = _("Edit"),
        };

        edit_button.clicked.connect(() => {
            var edit_dialog = new EditDialog (pad);

            edit_dialog.save_requested.connect ((pad) => {
                save_requested (pad);
                refresh ();
            });

            edit_dialog.present (this);
        });

        codeview_header.pack_end(edit_button);

        bind_property ("has-pad", delete_button, "sensitive", BindingFlags.SYNC_CREATE);
        bind_property ("has-pad", copy_button, "sensitive", BindingFlags.SYNC_CREATE);
        bind_property ("has-pad", edit_button, "sensitive", BindingFlags.SYNC_CREATE);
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
        header_title.subtitle = "";
        stack.visible_child_name = "welcome";
    }

    protected override void show_code () {
        stack.visible_child_name = "code";
    }

    protected override void show_issuer (string name) {
        header_title.subtitle = name;
    }
}
