/*
 * Renders the main window with a few made-up pads to a PNG, for the README and the website.
 *
 *   mauborgne-screenshot <output.png> [width height]
 *
 * It only ever shows sample pads: it points the app at a throw-away data directory and an in-memory
 * settings store, and refuses to run if the library holds anything but the sample pads. The sample
 * secrets go to a mock keyring on a private bus, never to yours. Run it inside the SDK.
 */
namespace Screenshot {

    private const string SECRET = "JBSWY3DPEHPK3PXP";

    private struct Demo {
        public string issuer;
        public string account;
        public OneTimePadType type;
    }

    private const int SETTLE_MS = 4000;

    private Demo[] demos () {
        return {
            { "GitHub", "ada@example.com", OneTimePadType.TOTP },
            { "Google", "ada@example.com", OneTimePadType.TOTP },
            { "Amazon Web Services", "ada-admin", OneTimePadType.TOTP },
            { "Dropbox", "ada@example.com", OneTimePadType.TOTP },
            { "Roblox", "ada_builds", OneTimePadType.TOTP },
            { "Carta", "ada@example.com", OneTimePadType.TOTP },
            { "Hardware Token", "office-vpn", OneTimePadType.HOTP }
        };
    }

    /** Selects the sample pad to show, so its code is on screen. */
#if ORBYLIS
    private bool select_pad (Gtk.Widget widget, string issuer) {
        if (widget is Marble.SourceList) {
            var list = (Marble.SourceList) widget;

            return select_item (list, list.root, issuer);
        }

        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (select_pad (child, issuer)) {
                return true;
            }
        }

        return false;
    }

    private bool select_item (Marble.SourceList list, Marble.SourceList.ExpandableItem parent, string issuer) {
        foreach (var item in parent.children) {
            var pad_item = item as Mauborgne.PadItem;

            if (pad_item != null && pad_item.pad.issuer == issuer) {
                list.selected = item;
                return true;
            }

            var group = item as Marble.SourceList.ExpandableItem;

            if (group != null && select_item (list, group, issuer)) {
                return true;
            }
        }

        return false;
    }
#else
    private bool select_pad (Gtk.Widget widget, string issuer) {
        var row = widget as Gtk.ListBoxRow;

        if (row != null) {
            var pad = row.get_data<OneTimePad> ("pad");

            if (pad != null && pad.issuer == issuer) {
                ((Gtk.ListBox) row.parent).select_row (row);
                return true;
            }
        }

        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (select_pad (child, issuer)) {
                return true;
            }
        }

        return false;
    }
#endif

    /** MAUBORGNE_SHOT_VIEW pictures "passwords", "passkeys" or a "search", with made-up logins and passkeys. */
    private void show_items (Mauborgne.MainWindow window, string? view) {
        if (view == null) {
            return;
        }

        try {
            var store = new CredentialStore (EncryptedItemStore.get_default ());
            store.save_password ("github.com", "ada@example.com", "made-up password");
            store.save_password ("amazon.com", "ada-admin", "made-up password");
            store.save_password ("dropbox.com", "ada@example.com", "made-up password");
            store.save_password ("gitlab.com", "ada", "made-up password");

            foreach (var site in new string[] { "github.com", "google.com" }) {
                var request = """{"rp":{"id":"%s","name":"Site"},"challenge":"Y2hhbGxlbmdl",
                    "user":{"id":"aGFuZGxl","name":"ada@example.com","displayName":"Ada Lovelace"},
                    "pubKeyCredParams":[{"type":"public-key","alg":-7}]}""".printf (site);
                var creation = new Passkeys.Creation ("https://" + site, request);
                store.add_passkey (Passkeys.create (creation, null, true).credential, site);
            }

            window.items.reload ();

            if (view == "search") {
                window.search ("git");
                return;
            }

            window.show_view (view);

            if (view == "passkeys") {
                window.items.list.chosen (store.passkeys ()[0]);
            } else {
                window.items.list.chosen (store.lookup ("github.com")[0]);
            }

            window.items.reload ();
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    private void save (Gtk.Window window, string path) {
        var paintable = new Gtk.WidgetPaintable (window);
        var snapshot = new Gtk.Snapshot ();
        paintable.snapshot (snapshot, window.get_width (), window.get_height ());

        var node = snapshot.free_to_node ();
        var texture = window.get_native ().get_renderer ().render_texture (node, null);

        if (!texture.save_to_png (path)) {
            warning ("Could not write %s", path);
        }
    }

    private async void clear_secrets () {
        foreach (var demo in demos ()) {
            var pad = new OneTimePad.from_secret_key (demo.issuer, demo.account, SECRET, "");
            yield pad.clear_secret ();
        }
    }

    int main (string[] args) {
        if (args.length < 2) {
            printerr ("usage: %s <output.png> [width height]\n", args[0]);
            return 2;
        }

        var output = args[1];
        var width = args.length > 3 ? int.parse (args[2]) : 1100;
        var height = args.length > 3 ? int.parse (args[3]) : 680;

        var data_dir = Path.build_filename (DirUtils.make_tmp ("mauborgne-screenshot-XXXXXX"), "data");
        DirUtils.create_with_parents (data_dir, 0700);
        Environment.set_variable ("XDG_DATA_HOME", data_dir, true);
        Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);

        // a private bus with a mock keyring: nothing goes near the real one
        var bus = new TestDBus (TestDBusFlags.NONE);
        var runtime_dir = Environment.get_variable ("XDG_RUNTIME_DIR");
        bus.up ();

        if (runtime_dir != null) {
            Environment.set_variable ("XDG_RUNTIME_DIR", runtime_dir, true);
        }

        Environment.set_variable ("SECRET_BACKEND", "service", true);
        MockSecrets.start (bus.get_bus_address ());

        // pads for the library to find, with their secrets in that keyring
        var library_setup = new MainLoop ();
        var made = 0;

        foreach (var demo in demos ()) {
            var pad = new OneTimePad.from_secret_key (demo.issuer, demo.account, SECRET, "");
            pad.pad_type = demo.type;
            pad.modified_at = 1;

            try {
                pad.to_keyfile ().save_to_file (Path.build_filename (data_dir, pad.get_file_name ()));
            } catch (Error e) {
                error ("%s", e.message);
            }

            pad.save_secret.begin ((obj, res) => {
                pad.save_secret.end (res);

                if (++made == demos ().length) {
                    library_setup.quit ();
                }
            });
        }

        library_setup.run ();

        // Never photograph real data: the library must be reading the throw-away directory and
        // holding nothing but the pads made above.
        var expected = new Gee.HashSet<string> ();

        foreach (var demo in demos ()) {
            expected.add (demo.issuer + ":" + demo.account);
        }

        var library = OneTimePadLibrary.get_default ();
        var real_data = Environment.get_user_data_dir () != data_dir || library.get_set ().size != expected.size;

        foreach (var pad in library.get_set ()) {
            real_data = real_data || !expected.contains (pad.identity);
        }

        if (real_data) {
            printerr ("screenshot: refusing to run, the library holds something other than the sample pads\n");
            clear_secrets.begin ((obj, res) => { clear_secrets.end (res); });
            return 3;
        }

        var exit_code = 1;
        var app = new MauborgneApp ();
        // another instance may be running; this one is separate
        app.flags = ApplicationFlags.NON_UNIQUE;

        app.startup.connect_after (() => {
            // there are no desktop settings off screen: set what each desktop would, before the window is built
            var settings = Gtk.Settings.get_default ();
#if ORBYLIS
            settings.gtk_icon_theme_name = "elementary";
            settings.gtk_font_name = "Inter 9";
            settings.gtk_decoration_layout = "close:maximize";
#else
            settings.gtk_font_name = "Adwaita Sans 11";
            settings.gtk_decoration_layout = ":close";
#endif
        });

        app.activate.connect_after (() => {
            var window = app.active_window;
            printerr ("screenshot: window %s\n", window == null ? "missing" : "up");
            window.set_default_size (width, height);
            // the off-screen display may be smaller than the picture wanted
            window.set_size_request (width, height);

            Timeout.add (SETTLE_MS / 2, () => {
                // MAUBORGNE_SHOT_DARK pictures the dark style; set once the window is up, after the desktop's
                // (absent) preference has been read
                if (Environment.get_variable ("MAUBORGNE_SHOT_DARK") != null) {
#if ORBYLIS
                    // through Granite, which would take back a scheme set on GTK alone
                    Granite.StyleManager.get_default ().color_scheme = Gtk.InterfaceColorScheme.DARK;
#else
                    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_DARK;
#endif
                }

#if ORBYLIS
                // MAUBORGNE_SHOT_THEME pictures a desktop theme, as if the portal had said so
                var theme = Environment.get_variable ("MAUBORGNE_SHOT_THEME");

                if (theme != null) {
                    Mauborgne.DesktopTheme.get_default ().name = theme;
                }
#endif
                select_pad (window, "GitHub");
                show_items ((Mauborgne.MainWindow) window, Environment.get_variable ("MAUBORGNE_SHOT_VIEW"));

                return Source.REMOVE;
            });

            // MAUBORGNE_SHOT=prompt pictures a permission dialog over the window instead
            var prompt = Environment.get_variable ("MAUBORGNE_SHOT") == "prompt";

            if (prompt) {
                Timeout.add (SETTLE_MS / 2 + 200, () => {
                    var request = new PromptRequest (PromptKind.UPDATE);
                    request.requester = "Example Browser";
                    request.identified = false;
                    request.site = "example.com";
                    request.username = "ada@example.com";
                    request.old_password = "old password";
                    request.new_password = "new password";
                    new Mauborgne.ApprovalDialog (request).present (window);

                    return Source.REMOVE;
                });
            }

            // MAUBORGNE_SHOT=add-password pictures that dialog
            if (Environment.get_variable ("MAUBORGNE_SHOT") == "add-password") {
                prompt = true;
                Timeout.add (SETTLE_MS / 2 + 200, () => {
                    window.activate_action ("win.add-password", null);

                    return Source.REMOVE;
                });
            }

            Timeout.add (SETTLE_MS, () => {
                var shown = window;

#if ORBYLIS
                // a Granite dialog is a window of its own
                foreach (var other in app.get_windows ()) {
                    if (prompt && other != window) {
                        shown = other;
                    }
                }

                if (prompt) {
                    var toplevels = Gtk.Window.get_toplevels ();

                    for (uint i = 0; i < toplevels.get_n_items (); i++) {
                        var other = (Gtk.Window) toplevels.get_item (i);

                        if (other != window && other.transient_for == window && other.visible) {
                            shown = (Gtk.Window) toplevels.get_item (i);
                        }
                    }
                }
#endif
                save (shown, output);
                exit_code = 0;

                clear_secrets.begin ((obj, res) => {
                    clear_secrets.end (res);
                    app.quit ();
                });

                return Source.REMOVE;
            });
        });

        var status = app.run ({ args[0] });
        printerr ("screenshot: app finished with %d\n", status);
        bus.stop ();
        bus.ref ();

        return exit_code;
    }
}
