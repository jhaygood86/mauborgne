/* The main window, the application and getting passcodes in and out, in both builds. */
namespace WindowTests {

    private const string URI = "otpauth://totp/Imported:from-a-picture?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Imported";

    public void register () {
        Test.add_func ("/ui/window_main", test_main_window);
        Test.add_func ("/ui/window_application", test_application);
        Test.add_func ("/ui/window_export", test_export);
        Test.add_func ("/ui/window_issuers", test_issuers);
        Test.add_func ("/ui/window_import", test_import);
        Test.add_func ("/ui/window_app_icons", test_app_icons);
        Test.add_func ("/ui/window_cloud_gate", test_cloud_gate);
        Test.add_func ("/ui/window_cloud_gate_closed", test_cloud_gate_window);
#if ORBYLIS
        Test.add_func ("/ui/window_stylesheet", test_stylesheet);
#endif
        Test.add_func ("/ui/window_approvals", test_approvals);
        Test.add_func ("/ui/window_connected_apps", test_connected_apps);
        Test.add_func ("/ui/window_setup_key", test_setup_key);
        Test.add_func ("/ui/window_items", test_items_views);
        Test.add_func ("/ui/window_item_dialogs", test_item_dialogs);
        Test.add_func ("/ui/window_undo_delete", test_undo_delete);
        Test.add_func ("/ui/window_dark_style", test_dark_style);
    }

    private bool ready () {
        if (!TestSupport.display_available ()) {
            if (Environment.get_variable ("MAUBORGNE_REQUIRE_DISPLAY") != null) {
                Test.fail ();
            } else {
                Test.skip ("no display available");
            }

            return false;
        }

#if ORBYLIS
        Granite.init ();
#else
        Adw.init ();
#endif

        return true;
    }

    /** Lets the main loop run, for work that finishes on it. */
    private void spin (uint milliseconds = 200) {
        var waiter = new TestSupport.Waiter ();
        Timeout.add (milliseconds, () => {
            waiter.done ();
            return Source.REMOVE;
        });
        waiter.wait ();
    }

    private void walk (Gtk.Widget widget, Gee.List<Gtk.Widget> all) {
        all.add (widget);

        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            walk (child, all);
        }
    }

    private void close_dialogs (Gtk.Window window) {
#if ORBYLIS
        var toplevels = Gtk.Window.get_toplevels ();

        for (int i = (int) toplevels.get_n_items () - 1; i >= 0; i--) {
            var other = (Gtk.Window) toplevels.get_item (i);

            if (other.transient_for == window) {
                other.close ();
            }
        }
#else
        var host = window as Adw.ApplicationWindow;

        while (host != null && host.visible_dialog != null) {
            host.visible_dialog.force_close ();
            spin (50);
        }
#endif
        spin (50);
    }

    private OneTimePad add_pad (OneTimePadType type, string issuer, string account) {
        var pad = TestSupport.make_pad (type, issuer, account);
        pad.secret = TestSupport.SHA1_SECRET;

        var waiter = new TestSupport.Waiter ();
        OneTimePadLibrary.get_default ().add.begin (pad, (obj, res) => waiter.done ());
        waiter.wait ();

        return pad;
    }

    private void remove_pad (OneTimePad pad) {
        var waiter = new TestSupport.Waiter ();
        OneTimePadLibrary.get_default ().remove.begin (pad, (obj, res) => waiter.done ());
        waiter.wait ();
    }

#if ORBYLIS
    private void select_every_pad (Marble.SourceList list, Marble.SourceList.ExpandableItem parent) {
        foreach (var item in parent.children) {
            if (item is Mauborgne.PadItem) {
                list.selected = item;
                spin (50);
            }

            var issuer = item as Mauborgne.IssuerItem;

            if (issuer != null) {
                assert_nonnull (issuer.get_context_menu ());
            }

            var group = item as Marble.SourceList.ExpandableItem;

            if (group != null) {
                select_every_pad (list, group);
            }
        }
    }
#endif

    private void test_main_window () {
        if (!ready ()) {
            return;
        }

        var totp = add_pad (OneTimePadType.TOTP, "GitHub", "window-totp");
        var hotp = add_pad (OneTimePadType.HOTP, "Window Issuer", "window-hotp");

        var app = new Gtk.Application ("io.github.jhaygood86.mauborgne.WindowTest", ApplicationFlags.NON_UNIQUE);

        try {
            app.register (null);
        } catch (Error e) {
            Test.fail ();
        }

        var window = new Mauborgne.MainWindow (app);
        window.present ();
        spin ();

        var all = new Gee.ArrayList<Gtk.Widget> ();
        walk (window, all);

#if ORBYLIS
        foreach (var widget in all) {
            var list = widget as Marble.SourceList;

            if (list != null) {
                select_every_pad (list, list.root);
            }
        }

        window.activate_action ("copy-code", null);
        window.activate_action ("edit-passcode", null);
        close_dialogs (window);
        window.activate_action ("add-setup-key", null);
        close_dialogs (window);
        window.activate_action ("rename-issuer", new Variant.string ("GitHub"));
        close_dialogs (window);
        window.activate_action ("toggle-sidebar", null);
        window.activate_action ("toggle-sidebar", null);
#else
        foreach (var widget in all) {
            var row = widget as Gtk.ListBoxRow;

            if (row != null && row.get_data<OneTimePad> ("pad") != null) {
                ((Gtk.ListBox) row.parent).select_row (row);
                spin (50);
            }
        }

        foreach (var widget in all) {
            var button = widget as Gtk.Button;

            // rename an issuer; Cloud Backup would reach for the network
            if (button != null && button.tooltip_text == "Rename") {
                button.clicked ();
                spin (50);
                close_dialogs (window);
            }
        }

        foreach (var name in new string[] { "copy-code", "edit-passcode", "add-setup-key", "keyboard-shortcuts", "about" }) {
            window.activate_action (name, null);
            spin (50);
            close_dialogs (window);
        }
#endif

        window.close ();
        spin ();
        window.destroy ();
        remove_pad (totp);
        remove_pad (hotp);
    }

    /** Answers the Add and Edit dialog without showing it. */
    private class Scripted : Object, Mauborgne.ItemDialogs {
        public Mauborgne.PasswordFields? fields = null;
        public bool delete_confirmed = false;
        public string messages = "";

        public async Mauborgne.PasswordFields? edit_password (Gtk.Window parent, Mauborgne.PasswordFields? current) {
            return fields;
        }

        public async bool confirm_delete (Gtk.Window parent, string heading, string body) {
            return delete_confirmed;
        }

        public void message (Gtk.Window parent, string heading, string body) {
            messages += body;
        }
    }

    private class Confirms : Object, Trust {
        public bool can_remember {
            get { return true; }
        }

        public async Caller identify (DBusConnection session, string sender) throws Error {
            return new Caller ("", "");
        }

        public async bool verify () throws Error {
            return true;
        }
    }

    private Gtk.Button? button_labelled (Gtk.Widget root, string label) {
        var all = new Gee.ArrayList<Gtk.Widget> ();
        walk (root, all);

        foreach (var widget in all) {
            var button = widget as Gtk.Button;

            // a stock button carries its mnemonic in its label
            if (button != null && ((button.label != null && button.label.replace ("_", "") == label)
                                   || button.tooltip_text == label)) {
                return button;
            }
        }

        return null;
    }

    /** The dialog that is up over the window, in either edition's way of showing one. */
    private Gtk.Widget? shown_dialog (Gtk.Window window) {
#if ORBYLIS
        var toplevels = Gtk.Window.get_toplevels ();

        for (uint i = 0; i < toplevels.get_n_items (); i++) {
            var other = (Gtk.Window) toplevels.get_item (i);

            if (other.transient_for == window && other.visible) {
                return other;
            }
        }

        return null;
#else
        return ((Adw.Window) window).visible_dialog;
#endif
    }

    /* Each edition's own dialogs: saving hands back what was typed, closing hands back nothing */
    private void test_item_dialogs () {
        if (!ready ()) {
            return;
        }

#if ORBYLIS
        var window = new Gtk.Window ();
        Mauborgne.ItemDialogs dialogs = new Mauborgne.OrbylisItemDialogs ();
#else
        var window = new Adw.Window ();
        Mauborgne.ItemDialogs dialogs = new Mauborgne.AdwItemDialogs ();
#endif
        window.present ();

        var current = (Mauborgne.PasswordFields) Object.new (
            typeof (Mauborgne.PasswordFields), site: "site.example", username: "sam", password: "first");
        Mauborgne.PasswordFields? saved = null;
        dialogs.edit_password.begin (window, current, (obj, res) => saved = dialogs.edit_password.end (res));
        spin ();
        var save = button_labelled (shown_dialog (window), "Save");
        assert_true (save.sensitive);
        save.clicked ();
        spin ();
        assert_cmpstr (saved.site, CompareOperator.EQ, "site.example");
        assert_cmpstr (saved.password, CompareOperator.EQ, "first");

        dialogs.edit_password.begin (window, null, (obj, res) => saved = dialogs.edit_password.end (res));
        spin ();
        // nothing to save yet
        assert_false (button_labelled (shown_dialog (window), "Save").sensitive);
        button_labelled (shown_dialog (window), "Cancel").clicked ();
        spin ();
        assert_null (saved);

        foreach (var answer in new string[] { "Delete", "Cancel" }) {
            var confirmed = false;
            dialogs.confirm_delete.begin (window, "Delete This?", "It goes.",
                                          (obj, res) => confirmed = dialogs.confirm_delete.end (res));
            spin ();
            button_labelled (shown_dialog (window), answer).clicked ();
            spin ();
            assert_true (confirmed == (answer == "Delete"));
        }

        dialogs.message (window, "Done", "All of it.");
        spin ();
        button_labelled (shown_dialog (window), "Close").clicked ();
        spin ();
        window.destroy ();
    }

    private void test_items_views () {
        if (!ready ()) {
            return;
        }

        var items = new MemoryItemStore ();
        var scripted = new Scripted ();
        var window = new Gtk.Window ();
        var controller = new Mauborgne.ItemsController (window, items, scripted, new Confirms ());
        window.child = controller.detail;
        window.present ();

        try {
            controller.show_view (Mauborgne.ItemsController.PASSWORDS);
            assert_nonnull (button_labelled (controller.detail, "Import Passwords From CSV…"));

            scripted.fields = (Mauborgne.PasswordFields) Object.new (
                typeof (Mauborgne.PasswordFields), site: "site.example", username: "sam", password: "first");
            controller.add.begin ();
            spin ();
            assert_cmpstr (controller.password.username, CompareOperator.EQ, "sam");

            // the same again is refused, not overwritten
            controller.add.begin ();
            spin ();
            assert_true (scripted.messages.contains ("already a password"));

            button_labelled (controller.detail, "Show Password").clicked ();
            button_labelled (controller.detail, "Copy Password").clicked ();
            button_labelled (controller.detail, "Copy User Name").clicked ();
            spin ();

            scripted.fields.password = "second";
            controller.edit.begin (controller.password);
            spin ();
            assert_cmpstr (controller.password.password, CompareOperator.EQ, "second");

            controller.search ("sam", new Gee.ArrayList<OneTimePad> ());
            assert_cmpstr (controller.query, CompareOperator.EQ, "sam");
            controller.search ("", new Gee.ArrayList<OneTimePad> ());

            controller.remove.begin (controller.password);
            spin ();
            assert_cmpint (items.load ().items.size, CompareOperator.EQ, 1);
            scripted.delete_confirmed = true;
            controller.remove.begin (controller.password);
            spin ();
            assert_cmpint (items.load ().items.size, CompareOperator.EQ, 0);
            assert_null (controller.password);

            controller.show_view (Mauborgne.ItemsController.PASSKEYS);

            var csv = File.new_for_path (Path.build_filename (Environment.get_tmp_dir (), "passwords.csv"));
            csv.replace_contents ("url,username,password\nhttps://site.example,sam,pw\n".data, null, false,
                                  FileCreateFlags.NONE, null);
            controller.import_from (csv);
            assert_true (scripted.messages.contains ("1 password added."));
            csv.delete ();
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }

        controller.close ();
        window.destroy ();
    }

    private void test_application () {
        if (!ready ()) {
            return;
        }

        var app = new MauborgneApp ();
        // the UI tests already hold the real id on this bus
        app.application_id = "io.github.jhaygood86.mauborgne.AppTest";
        app.flags = ApplicationFlags.NON_UNIQUE;

        var shown = false;
        app.activate.connect_after (() => {
            shown = app.active_window is Mauborgne.MainWindow;

            // a second activation presents the same window
            if (app.get_windows ().length () == 1) {
                Timeout.add (100, () => {
                    app.quit ();
                    return Source.REMOVE;
                });
            }
        });

        app.run ({ "mauborgne" });
        assert_true (shown);

        // destroying a window takes it off the list
        while (app.get_windows ().length () > 0) {
            app.get_windows ().data.destroy ();
        }
    }

    private void test_export () {
        if (!ready ()) {
            return;
        }

        var pad = add_pad (OneTimePadType.TOTP, "Exported", "account");
        var parent = new Gtk.Window ();
        parent.present ();

        var dialog = new ExportWindow (pad);
        dialog.present (parent);
        spin (500);

        var all = new Gee.ArrayList<Gtk.Widget> ();
        walk (dialog, all);
        var pictures = 0;

        foreach (var widget in all) {
            if (widget is Gtk.Picture) {
                pictures++;
            }
        }

        assert_cmpint (pictures, CompareOperator.EQ, 1);

        dialog.force_close ();
        parent.destroy ();
        remove_pad (pad);
    }

    private void test_issuers () {
        if (!ready ()) {
            return;
        }

        var first = add_pad (OneTimePadType.TOTP, "Grouped", "one");
        var second = add_pad (OneTimePadType.TOTP, "Grouped", "two");

        var found = false;

        foreach (var group in IssuerGroup.of (OneTimePadLibrary.get_default (), OneTimePadType.TOTP)) {
            if (group.issuer == "Grouped") {
                assert_cmpint (group.pads.size, CompareOperator.EQ, 2);
                found = true;
            }
        }

        assert_true (found);

        var icons = new BrandIcons ();
        assert_null (icons.icon_name (Gdk.Display.get_default (), "Nobody In Particular"));

        remove_pad (first);
        remove_pad (second);
    }

    private void test_import () {
        if (!ready ()) {
            return;
        }

        try {
            var dir = DirUtils.make_tmp ("mauborgne-import-XXXXXX");
            var picture = Path.build_filename (dir, "code.png");

            var length = QrCodegen.get_buffer_length_for_version (QrCodegen.VERSION_MAX);
            var temp = new uint8[length];
            var code = new uint8[length];
            assert_true (QrCodegen.encode_text (URI, temp, code, QrCodegen.ECC.HIGH,
                QrCodegen.VERSION_MIN, QrCodegen.VERSION_MAX, QrCodegen.Mask.AUTO, true));

            var image = QrHelpers.get_pixbuf_from_qr_code (code, QrCodegen.get_size (code));
            var padded = new Gdk.Pixbuf (Gdk.Colorspace.RGB, true, 8, image.width + 80, image.height + 80);
            padded.fill ((uint32) 0xffffffffu);
            image.copy_area (0, 0, image.width, image.height, padded, 40, 40);
            // saved by GTK: the gdk-pixbuf savers are sandboxed out of process too
            Gdk.Texture.for_pixbuf (padded).save_to_png (picture);

            assert_cmpstr (Mauborgne.PadImport.read_qr_code (File.new_for_path (picture)), CompareOperator.EQ, URI);

            var waiter = new TestSupport.Waiter ();
            Mauborgne.PadImport.from_qr_code_file.begin (File.new_for_path (picture), null, (obj, res) => waiter.done ());
            waiter.wait ();

            var library = OneTimePadLibrary.get_default ();
            var imported = library.get_pad ("Imported", "from-a-picture");
            assert_nonnull (imported);
            remove_pad (imported);

            // a plain (unencrypted) Aegis vault needs no password
            var content = """{"version":1,"entries":[{"type":"totp","uuid":"1","name":"from-aegis","issuer":"Aegis","note":"",
                "info":{"secret":"GEZDGNBVGY3TQOJQ","algo":"SHA1","digits":6,"period":30}}]}""";
            var vault = Path.build_filename (dir, "vault.json");
            FileUtils.set_contents (vault, """{"version":1,"header":{"slots":null,"params":null},"db":"%s"}"""
                .printf (Base64.encode (content.data)));

            var parent = new Gtk.Window ();
            var done = new TestSupport.Waiter ();
            Mauborgne.PadImport.from_aegis_file.begin (parent, File.new_for_path (vault), (obj, res) => done.done ());
            done.wait ();

            var from_aegis = library.get_pad ("Aegis", "from-aegis");
            assert_nonnull (from_aegis);
            remove_pad (from_aegis);
            parent.destroy ();

            // a file that is no picture adds nothing and does not bring the app down
            var junk = Path.build_filename (dir, "junk.png");
            FileUtils.set_contents (junk, "not a picture");
            var before = library.get_set ().size;
            Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*Could not add a passcode from the image*");
            var last = new TestSupport.Waiter ();
            Mauborgne.PadImport.from_qr_code_file.begin (File.new_for_path (junk), null, (obj, res) => last.done ());
            last.wait ();
            Test.assert_expected_messages ();
            assert_cmpint (library.get_set ().size, CompareOperator.EQ, before);

            var over = new Gtk.Window ();
            over.present ();
            Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*Could not add a passcode from the image*");
            Mauborgne.PadImport.from_qr_code_file.begin (File.new_for_path (junk), over);
            spin (500);
            Test.assert_expected_messages ();
            close_dialogs (over);

            var broken = Path.build_filename (dir, "broken.json");
            FileUtils.set_contents (broken, "{");
            Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*Could not read the Aegis vault*");
            Mauborgne.PadImport.from_aegis_file.begin (over, File.new_for_path (broken));
            spin (500);
            Test.assert_expected_messages ();
            close_dialogs (over);
            over.destroy ();
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_setup_key () {
        assert_true (Mauborgne.SetupKey.is_valid ("gezd gnbv-gy3t qojq"));
        assert_true (Mauborgne.SetupKey.is_valid ("GEZDGNBVGY3TQOJQ======"));
        assert_false (Mauborgne.SetupKey.is_valid ("ABC"));
        assert_false (Mauborgne.SetupKey.is_valid ("not base32 at all 0189"));
        assert_false (Mauborgne.SetupKey.is_valid (""));
        assert_cmpstr (Mauborgne.SetupKey.normalize (" ab cd-ef "), CompareOperator.EQ, "ABCDEF");
    }

    private void test_undo_delete () {
        if (!ready ()) {
            return;
        }

        var library = OneTimePadLibrary.get_default ();
        var first = add_pad (OneTimePadType.TOTP, "Undone", "first");
        var second = add_pad (OneTimePadType.TOTP, "Undone", "second");
        var pending = new Mauborgne.PendingDelete ();

        // taken back: nothing is removed
        pending.start (first);
        assert_cmpstr (pending.hidden, CompareOperator.EQ, first.identity);

        foreach (var group in IssuerGroup.of (library, OneTimePadType.TOTP, pending.hidden)) {
            if (group.issuer == "Undone") {
                assert_cmpint (group.pads.size, CompareOperator.EQ, 1);
            }
        }

        pending.undo ();
        assert_cmpstr (pending.hidden, CompareOperator.EQ, "");
        assert_nonnull (library.get_pad ("Undone", "first"));

        // a second deletion makes the first one final, and time does the same for the second
        pending.start (first);
        pending.start (second);
        spin (500);
        assert_null (library.get_pad ("Undone", "first"));
        assert_nonnull (library.get_pad ("Undone", "second"));
        spin ((Mauborgne.PendingDelete.SECONDS + 1) * 1000);
        assert_null (library.get_pad ("Undone", "second"));
        assert_null (pending.pad);
    }

    private void test_dark_style () {
        if (!ready ()) {
            return;
        }

        var display = Gdk.Display.get_default ();

        // every theme's sheets too: a parse error is a warning, which fails the test
        foreach (var name in new string[] { "application-dark.css", "application-orbylis.css",
                                            "application-orbylis-watson.css", "application-orbylis-watson-dark.css",
                                            "application-orbylis-glass.css", "application-orbylis-tokyo.css",
                                            "application-orbylis-tokyo-dark.css" }) {
            var style = new Mauborgne.DarkStyle (display, "/io/github/jhaygood86/mauborgne/" + name,
                                                 Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            style.dark = true;
            style.dark = true;
            assert_true (style.dark);
            style.dark = false;
            assert_false (style.dark);
        }
    }

    private PromptRequest request_of (PromptKind kind, bool can_remember) {
        var request = new PromptRequest (kind);
        request.requester = "Client";
        request.identified = can_remember;
        request.can_remember = can_remember;
        request.site = "example.com";
        request.origin = kind >= PromptKind.PASSKEY_SIGN_IN ? "https://example.com" : "";
        request.username = "sam";
        request.accounts = kind == PromptKind.PASSWORD || kind == PromptKind.PASSKEY_SIGN_IN ? new string[] { "sam", "" } : new string[0];
        request.old_password = kind == PromptKind.UPDATE ? "old" : "";
        request.new_password = kind == PromptKind.SAVE || kind == PromptKind.UPDATE ? "new" : "";
        request.rights = kind == PromptKind.KEEP_IN_SYNC ? new string[] { Right.PASSWORDS_READ, Right.PASSKEYS } : new string[0];

        request.requester_id = can_remember ? "org.example.Client" : "";
        return request;
    }

    private async void ask (Prompter prompter, PromptRequest request, Gee.List<PromptReply> replies) {
        replies.add (yield prompter.ask (request));
    }

#if ORBYLIS
    private void test_stylesheet () {
        assert_cmpstr (MauborgneApp.stylesheet_for (null), CompareOperator.EQ, "io.elementary.stylesheet.blueberry");

        var mint = Gdk.RGBA ();
        assert_true (mint.parse ("#28bca3"));
        assert_cmpstr (MauborgneApp.stylesheet_for (mint), CompareOperator.EQ, "io.elementary.stylesheet.mint");
        assert_cmpstr (MauborgneApp.stylesheet_for (mint, Mauborgne.DesktopTheme.TOKYO), CompareOperator.EQ,
                       "io.elementary.stylesheet.mint-tokyo");
        assert_cmpstr (MauborgneApp.stylesheet_for (mint, Mauborgne.DesktopTheme.STAINED_GLASS), CompareOperator.EQ,
                       "io.elementary.stylesheet.mint-glass");
    }
#endif

    private void test_cloud_gate () {
        if (!ready ()) {
            return;
        }

        var app = new Gtk.Application ("io.github.jhaygood86.mauborgne", ApplicationFlags.NON_UNIQUE);

        var settings = new Settings ("io.github.jhaygood86.mauborgne");
        var gate = new AppCloudGate (app, new MemoryItemStore ());

        assert_cmpstr (gate.status (), CompareOperator.EQ, "off");
        assert_false (gate.handled_by ("org.example.Client"));
        gate.mark_handled ("org.example.Client");
        gate.mark_handled ("org.example.Client");
        assert_true (gate.handled_by ("org.example.Client"));
        assert_cmpint (settings.get_strv ("cloud-offer-handled-apps").length, CompareOperator.EQ, 1);
        settings.reset ("cloud-offer-handled-apps");

        assert_true (gate.can_offer ());
        gate.decline ();
        assert_false (gate.can_offer ());
        settings.reset ("cloud-offer-declined");
        settings.set_string ("cloud-last-backup-id", "seen");
        assert_false (gate.can_offer ());
        settings.reset ("cloud-last-backup-id");

        // sync off: nothing to do
        var waiter = new TestSupport.Waiter ();
        gate.refresh.begin ((obj, res) => waiter.done ());
        waiter.wait ();
        gate.push ();

        // sync on without a stored password: it pauses, with no window and no network
        settings.set_boolean ("cloud-sync-enabled", true);
        new KeyringSyncPasswordStore ().clear ();
        waiter = new TestSupport.Waiter ();
        gate.refresh.begin ((obj, res) => waiter.done ());
        waiter.wait ();
        gate.push ();
        spin ();
        settings.reset ("cloud-sync-enabled");

        foreach (var kind in new PromptKind[] { PromptKind.CLOUD_LOOKUP, PromptKind.CLOUD_SAVE, PromptKind.CLOUD_SYNC }) {
            var request = new PromptRequest (kind);
            request.requester = "Example Browser";
            request.identified = true;
            assert_cmpstr (request.title (), CompareOperator.EQ, "Set up Cloud Backup?");
            assert_true (request.explanation ().contains ("Example Browser"));
            assert_cmpint (PromptButton.for_request (request).length, CompareOperator.EQ, 2);
        }
    }

    private void test_cloud_gate_window () {
        if (!ready ()) {
            return;
        }

        var app = new Gtk.Application ("io.github.jhaygood86.mauborgne.GateTest", ApplicationFlags.NON_UNIQUE);
        // the window is already up; the gate only asks for it
        app.activate.connect (() => {});

        try {
            app.register (null);
        } catch (Error e) {
            Test.fail ();
        }

        var window = new Mauborgne.MainWindow (app);
        window.present ();
        spin ();

        var gate = new AppCloudGate (app, new MemoryItemStore ());
        var returned = false;
        gate.set_up.begin ((obj, res) => {
            gate.set_up.end (res);
            returned = true;
        });
        spin ();

        // closed with a dialog of the flow still up: the call that asked is answered all the same
        window.close ();
        spin ();
        assert_true (returned);
    }

    private void test_app_icons () {
        if (!ready ()) {
            return;
        }

        string folder;

        try {
            folder = DirUtils.make_tmp ("icons-XXXXXX");
            var apps = Path.build_filename (folder, "hicolor/scalable/apps");
            DirUtils.create_with_parents (apps, 0700);
            foreach (var name in new string[] { "org.example.Client", "example-tool", Mauborgne.AppIcon.FALLBACK }) {
                FileUtils.set_contents (Path.build_filename (apps, name + ".svg"),
                                        "<svg xmlns='http://www.w3.org/2000/svg' width='1' height='1'/>");
            }
        } catch (Error e) {
            assert_not_reached ();
        }

        var theme = new Gtk.IconTheme ();
        theme.search_path = { folder };

        assert_cmpstr (Mauborgne.AppIcon.name_for (theme, "org.example.Client"), CompareOperator.EQ, "org.example.Client");
        assert_cmpstr (Mauborgne.AppIcon.name_for (theme, "/usr/bin/example-tool"), CompareOperator.EQ, "example-tool");
        assert_cmpstr (Mauborgne.AppIcon.name_for (theme, "org.example.Unknown"), CompareOperator.EQ,
                       Mauborgne.AppIcon.FALLBACK);
        assert_cmpint (Mauborgne.AppIcon.image ("org.example.Unknown", 64).pixel_size, CompareOperator.EQ, 64);
    }

    private void test_approvals () {
        if (!ready ()) {
            return;
        }

        foreach (var kind in new PromptKind[] { PromptKind.PASSWORD, PromptKind.KEEP_IN_SYNC, PromptKind.SAVE,
                                                PromptKind.UPDATE, PromptKind.PASSKEY_SIGN_IN, PromptKind.PASSKEY_CREATE }) {
            foreach (var remember in new bool[] { false, true }) {
                var request = request_of (kind, remember);
                assert_cmpstr (request.title (), CompareOperator.NE, "");
                var buttons = PromptButton.for_request (request);
                // refusing comes first, and there is exactly one suggested answer
                assert_cmpint (buttons[0].choice, CompareOperator.EQ, Choice.DENY);
                var suggested = 0;
                var always = false;

                foreach (var button in buttons) {
                    suggested += button.suggested ? 1 : 0;
                    always = always || button.choice == Choice.ALWAYS;
                }

                assert_cmpint (suggested, CompareOperator.EQ, 1);
                // never offered where nothing can be remembered, except as the one answer to keeping in sync
                assert_true (remember || kind == PromptKind.KEEP_IN_SYNC || !always);

                var content = new Mauborgne.ApprovalContent (request);
                var reply = content.reply (Choice.ALLOW);
                assert_cmpint (reply.account, CompareOperator.EQ, 0);
                assert_cmpint (reply.rights.length, CompareOperator.EQ, request.rights.length);
                assert_true (request.explanation () != "" || remember);
            }
        }

        var app = new Gtk.Application ("io.github.jhaygood86.mauborgne.PromptTest", ApplicationFlags.NON_UNIQUE);

        try {
            app.register (null);
        } catch (Error e) {
            Test.fail ();
        }

        var prompter = new Mauborgne.DialogPrompter (app);
        var replies = new Gee.ArrayList<PromptReply> ();

        // the asking app going away closes the question, which refuses
        var withdrawn = request_of (PromptKind.SAVE, true);
        ask.begin (prompter, withdrawn, replies);
        spin (300);
        withdrawn.withdrawn.cancel ();
        spin (500);
        assert_cmpint (replies.size, CompareOperator.EQ, 1);
        assert_cmpint (replies[0].choice, CompareOperator.EQ, Choice.DENY);

        var dialog = new Mauborgne.ApprovalDialog (request_of (PromptKind.PASSWORD, true));
#if ORBYLIS
        PromptReply? given = null;
        dialog.answered.connect ((reply) => given = reply);
        dialog.present (null);
        spin (100);
        dialog.response ((int) Choice.ALWAYS);
        spin (100);
        assert_cmpint (given.choice, CompareOperator.EQ, Choice.ALWAYS);
#else
        assert_cmpint (dialog.reply (((int) Choice.ALWAYS).to_string ()).choice, CompareOperator.EQ, Choice.ALWAYS);
        assert_cmpstr (dialog.default_response, CompareOperator.EQ, ((int) Choice.DENY).to_string ());
#endif
    }

    private void test_connected_apps () {
        if (!ready ()) {
            return;
        }

        try {
            var access = new AccessList (DirUtils.make_tmp ("mauborgne-apps-XXXXXX"));
            access.grant ("org.example.App", "Example", { Right.PASSKEYS, Right.PASSWORDS_SAVE, Right.PASSWORDS_READ });

            for (int i = 0; i < 25; i++) {
                access.record ("Example", "lookup", i % 2 == 0 ? "example.com" : "", i % 3 == 0);
            }

#if ORBYLIS
            var trusts = new Trust[] { new AppServicesTrust () };
#else
            var trusts = new Trust[] { new PolkitTrust (), new AppServicesTrust () };
#endif

            foreach (var trust in trusts) {
                var window = new Gtk.Window ();
                window.present ();
                var dialog = new Mauborgne.ConnectedAppsDialog (access, trust);
                dialog.present (window);
                spin (500);

                var all = new Gee.ArrayList<Gtk.Widget> ();
                walk (dialog, all);
                var removed = false;

                foreach (var widget in all) {
                    var button = widget as Gtk.Button;

                    if (!removed && button != null && button.label == "Remove") {
                        button.clicked ();
                        removed = true;
                    }
                }

                assert_true (removed == trust.can_remember || access.grants ().size == 0);
                dialog.force_close ();
                window.destroy ();
                spin (100);
            }

            assert_cmpint (access.grants ().size, CompareOperator.EQ, 0);
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }
}
