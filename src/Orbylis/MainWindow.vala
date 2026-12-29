/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2021 Justin Haygood <jhaygood86@gmail.com>
 */

/** An account in the sidebar. An issuer's only account stands for both, named after the issuer. */
public class Mauborgne.PadItem : Marble.SourceList.Item {
    public OneTimePad pad { get; private set; }
    private string? issuer;

    public PadItem (OneTimePad pad, string? issuer = null, string name = "") {
        base (issuer != null ? name : pad.account_name_display);
        this.pad = pad;
        this.issuer = issuer;
    }

    public override Menu? get_context_menu () {
        return issuer != null ? IssuerItem.rename_menu (issuer) : null;
    }
}

/** An issuer, renamed by right click. */
public class Mauborgne.IssuerItem : Marble.SourceList.ExpandableItem {
    public string issuer { get; private set; }

    public IssuerItem (string issuer, string name) {
        base (name);
        this.issuer = issuer;
    }

    public override Menu? get_context_menu () {
        return rename_menu (issuer);
    }

    internal static Menu rename_menu (string issuer) {
        var menu = new Menu ();
        menu.append (_("Rename…"), "win.rename-issuer::" + issuer);

        return menu;
    }
}

public class Mauborgne.MainWindow : Gtk.ApplicationWindow {
    private const string BRAND_GREEN = "#17301D";

    private OneTimePadLibrary otp_library;
    private OneTimePadView onetimepad_view;
    public CloudBackupFlow cloud_flow { get; private set; }
    private BrandIcons brand_icons;
    private Settings settings;
    private Marble.SourceList source_list;
    private Gtk.Box sidebar;
    private Gtk.Stack lists;
    private Gtk.Stack switcher_pages;
    private Gtk.SearchEntry search_entry;
    private Gtk.MenuButton add_button;
    private Gtk.Button edit_item_button;
    private Gtk.Button delete_item_button;
    public ItemsController items { get; private set; }
    private Mauborgne.PendingDelete pending = new Mauborgne.PendingDelete ();

    private ulong theme_id = 0;

    public MainWindow (Gtk.Application application) {
        Object (
            application: application,
            icon_name: "io.github.jhaygood86.mauborgne",
            title: _("Mauborgne")
        );
    }

    construct {
        // Peach State green on the header bars, the sidebar's colour, as Orbylis apps show theirs (and as the listing declares)
        new Marble.Brand (BRAND_GREEN, BRAND_GREEN).apply (this);

        var theme = DesktopTheme.get_default ();
        theme_id = theme.notify["name"].connect (follow_theme);
        follow_theme ();

        settings = new GLib.Settings ("io.github.jhaygood86.mauborgne");

        default_width = settings.get_int ("window-width");
        default_height = settings.get_int ("window-height");

        otp_library = OneTimePadLibrary.get_default ();
        otp_library.changed.connect (bind_pads_to_source_list);
        brand_icons = new BrandIcons ();
        cloud_flow = new CloudBackupFlow (this, otp_library, settings);
        pending.changed.connect (bind_pads_to_source_list);

        var brand = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        brand.append (new Gtk.Image.from_icon_name ("io.github.jhaygood86.mauborgne") {
            pixel_size = 24
        });
        var wordmark = new Gtk.Label (_("Mauborgne"));
        wordmark.add_css_class ("pst-wordmark");
        brand.append (wordmark);

        var layout = Gtk.Settings.get_default ().gtk_decoration_layout ?? "close:";
        var colon = layout.index_of_char (':');

        var sidebar_header = new Gtk.HeaderBar () {
            title_widget = brand,
            show_title_buttons = true,
            decoration_layout = (colon < 0 ? layout : layout.substring (0, colon)) + ":"
        };
        sidebar_header.add_css_class ("flat");

        source_list = new Marble.SourceList () {
            vexpand = true,
            select_on_secondary_click = false
        };
        source_list.item_selected.connect ((item) => {
            var pad_item = item as Mauborgne.PadItem;

            if (pad_item != null) {
                show_pad (pad_item.pad);
            }
        });

        var add_menu = new Menu ();
        add_menu.append (_("Add Passcode From QR Code Image…"), "win.add-qr-file");
        add_menu.append (_("Import From Aegis Vault…"), "win.add-aegis");
        add_menu.append (_("Add Passcode From Setup Key…"), "win.add-setup-key");

        add_button = new Gtk.MenuButton () {
            child = add_label (_("Add Passcode…")),
            menu_model = add_menu,
            direction = Gtk.ArrowType.UP
        };
        // the sidebar's main action, in the brand's peach
        add_button.add_css_class (Granite.CssClass.SUGGESTED);

        var cloud_button = new Gtk.Button.from_icon_name ("weather-overcast-symbolic") {
            tooltip_text = _("Cloud Backup…")
        };
        // flat one by one: a flat bar would take the bevel off the Add button too
        cloud_button.add_css_class ("flat");
        cloud_button.clicked.connect (() => cloud_flow.show.begin ());

        var action_bar = new Gtk.ActionBar ();
        action_bar.pack_start (add_button);
        action_bar.pack_end (cloud_button);

        var apps_button = new Gtk.Button.from_icon_name ("application-x-addon-symbolic") {
            tooltip_text = _("Connected Apps…")
        };
        apps_button.add_css_class ("flat");
        apps_button.clicked.connect (() => {
            new ConnectedAppsDialog (new AccessList (), new AppServicesTrust ()).present (this);
        });
        action_bar.pack_end (apps_button);

        var sync_label = new Gtk.Label (cloud_flow.sync.status.state == SyncState.OFF ? "" : cloud_flow.sync.status.text) {
            xalign = 0,
            margin_start = 12,
            margin_bottom = 3,
            ellipsize = Pango.EllipsizeMode.END
        };
        sync_label.add_css_class ("pst-sync-status");
        cloud_flow.sync.status_changed.connect ((status) => {
            sync_label.label = status.state == SyncState.OFF ? "" : status.text;
        });

        sidebar = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        sidebar.append (sidebar_header);
        items = new ItemsController (this, EncryptedItemStore.get_default (), new OrbylisItemDialogs (),
                                     new AppServicesTrust ());
        lists = new Gtk.Stack () {
            vexpand = true
        };
        lists.add_named (source_list, "passcodes");
        lists.add_named (items.list, "items");
        sidebar.append (lists);
        sidebar.append (sync_label);
        sidebar.append (action_bar);
        sidebar.add_css_class ("pst-sidebar");
        sidebar.add_css_class ("sidebar");

        onetimepad_view = new OneTimePadView ();
        onetimepad_view.add_code_from_aegis_clicked.connect (() => activate_action ("add-aegis", null));
        onetimepad_view.add_code_from_qr_code_image_clicked.connect (() => activate_action ("add-qr-file", null));
        onetimepad_view.add_code_from_setup_key_clicked.connect (() => activate_action ("add-setup-key", null));
        onetimepad_view.code_retrieved.connect (() => otp_library.save.begin (onetimepad_view.pad));
        onetimepad_view.export_pad_as_aegis.connect ((pad) => otp_library.export.begin (pad, this));
        onetimepad_view.export_all_pads_as_aegis.connect (() => otp_library.export_all.begin (this));
        onetimepad_view.delete_requested.connect ((pad) => {
            settings.set_string ("selected-passcode", "");
            title = _("Mauborgne");
            pending.start (pad);
        });
        onetimepad_view.undo_delete_requested.connect (() => {
            var pad = pending.pad;

            if (pad != null) {
                settings.set_string ("selected-passcode", pad.identity);
                pending.undo ();
            }
        });
        onetimepad_view.save_requested.connect ((pad) => {
            otp_library.save.begin (pad, (obj, res) => {
                otp_library.save.end (res);
                bind_pads_to_source_list ();
            });
        });

        add_views ();

        var paned = new Gtk.Paned (Gtk.Orientation.HORIZONTAL) {
            start_child = sidebar,
            end_child = onetimepad_view,
            resize_start_child = false,
            shrink_start_child = false,
            shrink_end_child = false
        };
        paned.position = settings.get_int ("pad-list-width");
        paned.notify["position"].connect (() => settings.set_int ("pad-list-width", paned.position));

        child = paned;
        // each pane brings its own header
        titlebar = new Gtk.Grid () {
            visible = false
        };

        // after the view exists: actions and the restored selection use it
        add_actions ();
        bind_pads_to_source_list ();

        // sync once the window is up, without making it wait for the network
        Idle.add (() => {
            // opening the window is the person asking, so a locked vault may ask for them
            Vault.get_default ().unlock.begin ((obj, res) => {
                Vault.get_default ().unlock.end (res);
                cloud_flow.sync.start ();
            });
            return Source.REMOVE;
        });

        close_request.connect (() => {
            settings.set_int ("window-width", get_width ());
            settings.set_int ("window-height", get_height ());
            // closing is the end of the chance to undo
            pending.commit.begin ();
            // the theme outlives the window
            items.close ();
            DesktopTheme.get_default ().disconnect (theme_id);
            theme_id = 0;

            return false;
        });
    }

    /** Tokyo keeps its own header bars; under Stained Glass they and the sidebar are glass. */
    private void follow_theme () {
        var name = DesktopTheme.get_default ().name;

        if (name == DesktopTheme.TOKYO) {
            remove_css_class ("orbylis-brand");
        } else {
            add_css_class ("orbylis-brand");
        }

        if (name == DesktopTheme.STAINED_GLASS) {
            add_css_class ("glass");
        } else {
            remove_css_class ("glass");
        }
    }

    private static Gtk.Widget add_label (string text) {
        var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        content.append (new Gtk.Image.from_icon_name ("list-add-symbolic"));
        content.append (new Gtk.Label (text));

        return content;
    }

    /* The switcher in the header bar, the search, and what each view can do */
    private void add_views () {
        // the switcher only needs names to switch between: the content is the window's to show
        switcher_pages = new Gtk.Stack ();
        switcher_pages.add_titled (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), ItemsController.PASSCODES, _("Passcodes"));
        switcher_pages.add_titled (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), ItemsController.PASSKEYS, _("Passkeys"));
        switcher_pages.add_titled (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), ItemsController.PASSWORDS, _("Passwords"));
        var switcher = new Gtk.StackSwitcher () {
            stack = switcher_pages
        };
        // the header bar tabs of Orbylis's own settings windows: equal widths, the selected one in the accent colour
        ((Gtk.BoxLayout) switcher.layout_manager).homogeneous = true;
        Marble.StackSwitcher.style (switcher);

        search_entry = new Gtk.SearchEntry () {
            placeholder_text = _("Search Accounts"),
            width_chars = 14,
            max_width_chars = 14,
            valign = Gtk.Align.CENTER
        };
        search_entry.search_changed.connect (() => search (search_entry.text));
        search_entry.stop_search.connect (() => search_entry.text = "");

        edit_item_button = new Gtk.Button.from_icon_name ("document-edit") {
            tooltip_text = _("Edit Password")
        };
        edit_item_button.clicked.connect (() => {
            if (items.password != null) {
                items.edit.begin (items.password);
            }
        });
        delete_item_button = new Gtk.Button.from_icon_name ("edit-delete") {
            tooltip_text = _("Delete")
        };
        delete_item_button.clicked.connect (() => {
            if (items.detail.entry != null) {
                items.remove.begin (items.detail.entry);
            }
        });

        var item_tools = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            halign = Gtk.Align.END
        };
        item_tools.append (edit_item_button);
        item_tools.append (delete_item_button);
        onetimepad_view.add_views (switcher, items.detail, item_tools, search_entry);
        items.detail.copied.connect ((what) => onetimepad_view.notify_user (what));
        items.detail.notify["entry"].connect (update_views);
        items.view_wanted.connect ((view) => switcher_pages.visible_child_name = view);
        items.passcode_chosen.connect (select_pad);
        switcher_pages.notify["visible-child-name"].connect (update_views);
        update_views ();
    }

    /** Goes to "passcodes", "passkeys" or "passwords". */
    public void show_view (string view) {
        switcher_pages.visible_child_name = view;
    }

    /** As typed into the search entry, without its delay. */
    public void search (string text) {
        var pads = new Gee.ArrayList<OneTimePad> ();

        foreach (var pad in otp_library.get_set ()) {
            if (pad != pending.pad) {
                pads.add (pad);
            }
        }

        items.search (text, pads);
        update_views ();
    }

    private void update_views () {
        var view = switcher_pages.visible_child_name;
        var passcodes = view == ItemsController.PASSCODES;

        items.show_view (view);
        lists.visible_child_name = passcodes && items.query == "" ? "passcodes" : "items";
        onetimepad_view.show_passcodes (passcodes);
        edit_item_button.visible = view == ItemsController.PASSWORDS;
        edit_item_button.sensitive = items.password != null;
        delete_item_button.visible = !passcodes;
        delete_item_button.sensitive = items.detail.entry != null;

        add_button.visible = view != ItemsController.PASSKEYS;
        var menu = new Menu ();

        if (passcodes) {
            menu.append (_("Add Passcode From QR Code Image…"), "win.add-qr-file");
            menu.append (_("Import From Aegis Vault…"), "win.add-aegis");
            menu.append (_("Add Passcode From Setup Key…"), "win.add-setup-key");
        } else {
            menu.append (_("Add Password…"), "win.add-password");
            menu.append (_("Import Passwords From CSV…"), "win.import-passwords");
        }

        add_button.child = add_label (passcodes ? _("Add Passcode…") : _("Add Password…"));
        add_button.menu_model = menu;
    }

    private void select_pad (OneTimePad pad) {
        show_pad (pad);

        // the row in the list, for when the search is over
        select_in (source_list.root, pad);
    }

    private void select_in (Marble.SourceList.ExpandableItem parent, OneTimePad pad) {
        foreach (var item in parent.children) {
            var row = item as PadItem;

            if (row != null && row.pad == pad) {
                source_list.selected = row;
                return;
            }

            var group = item as Marble.SourceList.ExpandableItem;

            if (group != null) {
                select_in (group, pad);
            }
        }
    }

    private void add_actions () {
        var add_password = new SimpleAction ("add-password", null);
        add_password.activate.connect (() => items.add.begin ());
        add_action (add_password);

        var import_passwords = new SimpleAction ("import-passwords", null);
        import_passwords.activate.connect (() => items.import_file.begin ());
        add_action (import_passwords);

        var find = new SimpleAction ("search", null);
        find.activate.connect (() => search_entry.grab_focus ());
        add_action (find);

        var qr = new SimpleAction ("add-qr-file", null);
        qr.activate.connect (() => Mauborgne.PadImport.choose_qr_code_file.begin (this));
        add_action (qr);

        var aegis = new SimpleAction ("add-aegis", null);
        aegis.activate.connect (() => Mauborgne.PadImport.choose_aegis_file.begin (this));
        add_action (aegis);

        var setup_key = new SimpleAction ("add-setup-key", null);
        setup_key.activate.connect (() => {
            var dialog = new SetupKeyDialog ();
            dialog.save_requested.connect ((otp) => otp_library.add.begin (otp));
            dialog.present (this);
        });
        add_action (setup_key);

        var rename = new SimpleAction ("rename-issuer", VariantType.STRING);
        rename.activate.connect ((parameter) => rename_issuer (parameter.get_string ()));
        add_action (rename);

        var copy = new SimpleAction ("copy-code", null);
        // Ctrl+C and F2 act on what the view shows
        copy.activate.connect (() => {
            if (items.view == ItemsController.PASSCODES) {
                onetimepad_view.copy ();
            } else if (items.password != null) {
                items.detail.copy_password (items.password);
            }
        });
        add_action (copy);

        var edit = new SimpleAction ("edit-passcode", null);
        edit.activate.connect (() => {
            if (items.view == ItemsController.PASSCODES) {
                onetimepad_view.edit ();
            } else if (items.password != null) {
                items.edit.begin (items.password);
            }
        });
        add_action (edit);

        var toggle = new SimpleAction ("toggle-sidebar", null);
        toggle.activate.connect (() => {
            sidebar.visible = !sidebar.visible;
            onetimepad_view.set_all_window_buttons (!sidebar.visible);
        });
        add_action (toggle);

        var app = application as Gtk.Application;

        if (app != null) {
            app.set_accels_for_action ("win.copy-code", { "<Control>c" });
            app.set_accels_for_action ("win.search", { "<Control>f" });
            app.set_accels_for_action ("win.edit-passcode", { "F2" });
            app.set_accels_for_action ("win.toggle-sidebar", { "F9" });
        }
    }

    private void bind_pads_to_source_list () {
        source_list.root.clear ();

        add_section (_("Time-based Passcodes"), OneTimePadType.TOTP);
        add_section (_("Counter-based Passcodes"), OneTimePadType.HOTP);
    }

    /** Shows a passcode, names the window after it and remembers it for next time. */
    private void show_pad (OneTimePad pad) {
        if (onetimepad_view.pad != pad) {
            onetimepad_view.pad = pad;
        }

        title = "%s — %s".printf (otp_library.get_issuer_display_name (pad.issuer), pad.account_name_display);
        settings.set_string ("selected-passcode", pad.identity);
    }

    private void add_section (string title, OneTimePadType pad_type) {
        var section = new Marble.SourceList.ExpandableItem (title) {
            selectable = false,
            collapsible = false
        };
        source_list.root.add (section);

        var groups = IssuerGroup.of (otp_library, pad_type, pending.hidden);
        // by what each row says
        groups.sort ((a, b) => shown_name (a).casefold ().collate (shown_name (b).casefold ()));

        foreach (var group in groups) {
            var issuer_name = group.issuer;
            var display_name = otp_library.get_issuer_display_name (issuer_name);
            var brand_icon = brand_icons.icon_name (get_display (), issuer_name);
            Icon icon = brand_icon != null
                ? (Icon) new ThemedIcon (brand_icon)
                : Mauborgne.IssuerAvatar.icon (shown_name (group));

            if (group.pads.size == 1) {
                var pad = group.pads[0];
                var only = new Mauborgne.PadItem (pad, issuer_name, shown_name (group)) {
                    editable = true,
                    icon = icon,
                    tooltip = pad.account_name_display
                };
                only.edited.connect ((name) => otp_library.set_issuer_display_name (issuer_name, name));
                add_pad_item (section, only);
                continue;
            }

            var issuer = new Mauborgne.IssuerItem (issuer_name, display_name) {
                selectable = false,
                editable = true,
                // a heading over its accounts, not a second level of expanders
                collapsible = false,
                icon = icon
            };
            issuer.edited.connect ((name) => otp_library.set_issuer_display_name (issuer_name, name));
            section.add (issuer);
            group.pads.sort ((a, b) => a.account_name_display.casefold ().collate (b.account_name_display.casefold ()));

            foreach (var pad in group.pads) {
                add_pad_item (issuer, new Mauborgne.PadItem (pad));
            }

            issuer.expand_all ();
        }

        section.expand_all ();
    }

    /** The issuer's name, or the account's where there is no issuer. */
    private string shown_name (IssuerGroup group) {
        var name = otp_library.get_issuer_display_name (group.issuer);

        return name != "" ? name : group.pads[0].account_name_display;
    }

    /** Adds an account's row, and selects it if it was the one showing last. */
    private void add_pad_item (Marble.SourceList.ExpandableItem parent, Mauborgne.PadItem item) {
        parent.add (item);

        if (item.pad.identity == settings.get_string ("selected-passcode")) {
            source_list.selected = item;
            show_pad (item.pad);
        }
    }

    private void rename_issuer (string issuer) {
        var dialog = new Mauborgne.RenameDialog (otp_library.get_issuer_display_name (issuer));
        dialog.renamed.connect ((name) => otp_library.set_issuer_display_name (issuer, name));
        dialog.present (this);
    }
}
