namespace TestSupport {

    public const string SHA1_SECRET = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";
    public const string FIXTURE_ISSUER = "FixtureIssuer";
    public const string FIXTURE_ACCOUNT = "fixture@example.com";

    /** Runs the main loop until the async operation calls done (). */
    public class Waiter : Object {
        private MainLoop loop = new MainLoop ();
        private bool finished = false;

        public void done () {
            finished = true;
            loop.quit ();
        }

        public void wait () {
            if (!finished) {
                // fail rather than hang if something never completes
                var timeout = Timeout.add_seconds (30, () => {
                    Test.fail ();
                    loop.quit ();
                    return false;
                });

                loop.run ();
                Source.remove (timeout);
            }
        }
    }

    public OneTimePad pad_from_uri (string uri) {
        try {
            return new OneTimePad.from_uri (uri);
        } catch (Error e) {
            Test.message ("could not parse %s: %s", uri, e.message);
            Test.fail ();
            assert_not_reached ();
        }
    }

    public OneTimePad make_pad (OneTimePadType type = OneTimePadType.TOTP,
                                string issuer = "Example",
                                string account = "alice@example.com") {
        var key_file = new KeyFile ();
        key_file.set_integer ("PadSettings", "PadType", type);
        key_file.set_string ("PadSettings", "Issuer", issuer);
        key_file.set_string ("PadSettings", "AccountName", account);
        key_file.set_integer ("PadSettings", "Algorithm", OneTimePadAlgorithm.SHA1);
        key_file.set_integer ("PadSettings", "Digits", 6);
        key_file.set_int64 ("PadSettings", "Counter", 0);
        key_file.set_integer ("PadSettings", "Period", 30);

        try {
            return new OneTimePad.from_keyfile (key_file);
        } catch (Error e) {
            Test.fail ();
            assert_not_reached ();
        }
    }

    /** The mock Secret Service on the private test bus is always there. */
    public bool secret_service_enabled () {
        return true;
    }

    /** Warnings about the session bus and input methods that headless environments always print. */
    public bool is_missing_bus_warning (string? domain, string message) {
        if (domain == "IBUS") {
            return true;
        }

        // Granite asks the settings portal for the colour scheme; the private test bus has none
        return message.contains ("session bus") || message.contains ("ibus")
            || message.contains ("org.freedesktop.portal.Desktop was not provided");
    }

    /** True if a session bus can be reached; WebKit needs one for its sandbox. */
    public bool session_bus_available () {
        try {
            Bus.get_sync (BusType.SESSION, null);
            return true;
        } catch (Error e) {
            return false;
        }
    }

    public bool display_available () {
        // a second init_check says yes even when the first found no display
        return Gtk.init_check () && Gdk.Display.get_default () != null;
    }

    /** Pads and issuer names that OneTimePadLibrary should find at start-up. */
    public void write_library_fixtures () {
        var data_dir = Environment.get_user_data_dir ();

        var pad = make_pad (OneTimePadType.TOTP, FIXTURE_ISSUER, FIXTURE_ACCOUNT);
        pad.note = "fixture note";
        pad.account_name_display = "Fixture Account";

        var issuers = new KeyFile ();
        issuers.set_string ("Issuer Names", FIXTURE_ISSUER, "Fixture Display");

        var deleted = new KeyFile ();
        deleted.set_int64 ("Deleted", Uri.escape_string ("Fixture Gone:old@example.com", null, true), 1799999999000);

        try {
            deleted.save_to_file (Path.build_filename (data_dir, "deleted.txt"));
            pad.to_keyfile ().save_to_file (Path.build_filename (data_dir, pad.get_file_name ()));
            issuers.save_to_file (Path.build_filename (data_dir, "issuers.txt"));

            // files that cannot be read as a passcode, which must not hide the ones that can
            FileUtils.set_contents (Path.build_filename (data_dir, "0-empty.txt"), "");
            FileUtils.set_contents (Path.build_filename (data_dir, "broken.txt"), "not a key file");
            FileUtils.set_contents (Path.build_filename (data_dir, "partial.txt"), "[PadSettings]\nPadType=0\n");
        } catch (Error e) {
            error ("could not write fixtures: %s", e.message);
        }
    }
}
