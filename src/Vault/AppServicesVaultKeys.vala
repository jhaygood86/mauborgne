[CCode (cname = "pidfd_open", cheader_filename = "sys/pidfd.h")]
private extern int pidfd_open (int pid, uint flags);

[CCode (cname = "prctl", cheader_filename = "sys/prctl.h")]
private extern int prctl (int option, ulong arg2, ulong arg3, ulong arg4, ulong arg5);

/** The vault key from oculus-app-services, which writes it straight into this process's memory. */
public class AppServicesVaultKeys : Object, VaultKeys {

    private const string NAME = "com.oculusdesktop.AppFeatures";
    private const string PATH = "/com/oculusdesktop/AppFeatures";
    private const int PR_SET_DUMPABLE = 4;
    private const int SILENT_TIMEOUT_MS = 10000;

    private DBusConnection? bus;

    public AppServicesVaultKeys (DBusConnection? bus = null) {
        this.bus = bus;
    }

    /** Closes this process's memory to the person's other programs, which the key is not given out without. */
    public static void hide_memory () {
        prctl (PR_SET_DUMPABLE, 0, 0, 0, 0);
    }

    /* at the very start of main (), and waited for: once something is drawn the process no longer passes the checks */
    public string get_silently (void* key) {
        try {
            var connection = bus ?? Bus.get_sync (BusType.SYSTEM);
            var fds = own_process ();
            var reply = connection.call_with_unix_fd_list_sync (NAME, PATH, NAME, "GetVaultKey", arguments (key, false),
                                                                new VariantType ("(s)"), DBusCallFlags.NONE,
                                                                SILENT_TIMEOUT_MS, fds);

            return reply.get_child_value (0).get_string ();
        } catch (Error e) {
            return failed (e);
        }
    }

    public async string get_asking (void* key) {
        try {
            var connection = bus ?? yield Bus.get (BusType.SYSTEM);
            var fds = own_process ();
            var reply = yield connection.call_with_unix_fd_list (NAME, PATH, NAME, "GetVaultKey", arguments (key, true),
                                                                 new VariantType ("(s)"), DBusCallFlags.NONE, int.MAX,
                                                                 fds);

            return reply.get_child_value (0).get_string ();
        } catch (Error e) {
            return failed (e);
        }
    }

    private static UnixFDList own_process () throws Error {
        var fd = pidfd_open (Posix.getpid (), 0);

        if (fd < 0) {
            throw new IOError.FAILED ("No handle for this process");
        }

        var fds = new UnixFDList ();
        fds.append (fd);
        Posix.close (fd);

        return fds;
    }

    private static Variant arguments (void* key, bool may_prompt) {
        return new Variant ("(htb)", 0, (uint64) (ulong) key, may_prompt);
    }

    private static string failed (Error e) {
        var remote = DBusError.get_remote_error (e) ?? "";
        debug ("No vault key: %s", e.message);

        return remote.has_suffix (".NotAllowed") ? "not-allowed" : "unavailable";
    }
}
