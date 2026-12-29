int main (string[] args) {
    // Keep the tests away from the real pads: the library reads and writes
    // the user data dir, which glib caches on first use.
    var tmp_dir = DirUtils.make_tmp ("mauborgne-test-XXXXXX");
    var data_dir = Path.build_filename (tmp_dir, "data");
    DirUtils.create_with_parents (data_dir, 0700);
    Environment.set_variable ("XDG_DATA_HOME", data_dir, true);

    Test.init (ref args);

    // A headless builder (xvfb, no session bus) makes GTK and IBus warn that they cannot reach D-Bus.
    // That says nothing about the code under test, so those warnings are not failures; all others are.
    Test.log_set_fatal_handler ((domain, level, message) => {
        return !TestSupport.is_missing_bus_warning (domain, message);
    });

    // GTK's off-screen display sometimes reports a frame's timings twice. That is its own affair, but GTK logs it
    // as a structured warning, which the handler above never sees and which would end the run.
    Log.set_writer_func ((level, fields) => {
        foreach (var field in fields) {
            if (field.key == "MESSAGE" && ((string) field.value).contains ("gdk_frame_timings_submitted")) {
                return LogWriterOutput.HANDLED;
            }
        }

        return Log.writer_default (level, fields);
    });

    // A private session bus, with a mock keyring on it. Never the user's.
    var bus = new TestDBus (TestDBusFlags.NONE);
    // up () hides the runtime dir, where the Broadway display's socket is
    var runtime_dir = Environment.get_variable ("XDG_RUNTIME_DIR");
    bus.up ();
    // it stands in for the system bus too: polkit and app services are mocks on it
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", bus.get_bus_address (), true);

    if (runtime_dir != null) {
        Environment.set_variable ("XDG_RUNTIME_DIR", runtime_dir, true);
    }
    MockSecrets.start (bus.get_bus_address ());

    TestSupport.write_library_fixtures ();

    OtpTests.register ();
    AegisTests.register ();
    QrTests.register ();
    LibraryTests.register ();
    CloudTests.register ();
    CloudServiceTests.register ();
    ItemTests.register ();
    VaultTests.register ();
    OpaqueTests.register ();
    UiTests.register ();
    WindowTests.register ();
    CredentialTests.register ();
    CredentialBusTests.register ();
#if ORBYLIS
    OrbylisAccountTests.register ();
#endif

    var result = Test.run ();
    // stop, and keep the object: its disposal waits for every user of the bus to let go of it
    bus.stop ();
    bus.ref ();

    return result;
}
