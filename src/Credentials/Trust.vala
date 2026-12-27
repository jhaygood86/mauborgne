/*
 * Who is calling, and whether the person is really there. The Generic build cannot tell apps apart, so
 * it asks polkit to check the person for every request. The Oculus build asks oculus-app-services.
 */
[DBus (name = "io.github.jhaygood86.mauborgne.Credentials1.Error")]
public errordomain CredentialError {
    /** The person said no, or could not be confirmed. */
    DENIED,
    /** The API cannot be offered on this computer as it is set up. */
    UNAVAILABLE,
    INVALID,
    NOT_FOUND,
    /** Too many requests; try later. */
    BUSY,
    NOT_SUPPORTED,
    /** What was to be created is already there. */
    EXISTS,
    /** The saved data is locked, and was not unlocked. */
    LOCKED
}

public class Caller : Object {
    /** The system's passkey service, which asks on behalf of whichever website a browser is showing. */
    public const string PASSKEY_SERVICE = "/usr/libexec/oculus-passkeys";

    /** An app ID or a program path, or "" when it cannot be known. */
    public string id { get; construct; }
    public string name { get; construct; }

    public Caller (string id, string name) {
        Object (id: id, name: name);
    }

    public bool identified {
        get { return id != ""; }
    }

    /** A permission kept for one that asks on behalf of others would cover every site: none is offered. */
    public bool acts_for_others {
        get { return id == PASSKEY_SERVICE; }
    }
}

public interface Trust : Object {
    /** Whether apps can be told apart, so that a permission can be kept for one. */
    public abstract bool can_remember { get; }

    /** Throws UNAVAILABLE when no request can be served, DENIED for a caller that may never be. */
    public abstract async Caller identify (DBusConnection session, string sender) throws Error;

    /** Has the person prove it is them. */
    public abstract async bool verify () throws Error;
}

/** Generic: callers are unknown, and every request is confirmed with polkit. */
public class PolkitTrust : Object, Trust {

    public const string ACTION = "io.github.jhaygood86.mauborgne.credentials";

    private const string NAME = "org.freedesktop.PolicyKit1";
    private const string PATH = "/org/freedesktop/PolicyKit1/Authority";
    private const string IFACE = "org.freedesktop.PolicyKit1.Authority";

    public bool can_remember {
        get { return false; }
    }

    private async DBusConnection system () throws Error {
        try {
            return yield Bus.get (BusType.SYSTEM);
        } catch (Error e) {
            throw new CredentialError.UNAVAILABLE ("The system bus cannot be reached");
        }
    }

    /** Refuses every request until the policy file is installed on the computer. */
    public async Caller identify (DBusConnection session, string sender) throws Error {
        var bus = yield system ();
        var registered = false;

        try {
            var reply = yield bus.call (NAME, PATH, IFACE, "EnumerateActions", new Variant ("(s)", ""),
                                        new VariantType ("(a(ssssssuuua{ss}))"), DBusCallFlags.NONE, -1);
            var actions = reply.get_child_value (0);

            for (size_t i = 0; i < actions.n_children (); i++) {
                registered = registered || actions.get_child_value (i).get_child_value (0).get_string () == ACTION;
            }
        } catch (Error e) {
            throw new CredentialError.UNAVAILABLE ("Polkit cannot be reached");
        }

        if (!registered) {
            throw new CredentialError.UNAVAILABLE ("Mauborgne's polkit policy is not installed on this computer");
        }

        return new Caller ("", _("An app"));
    }

    public async bool verify () throws Error {
        var bus = yield system ();
        var subject = new VariantBuilder (new VariantType ("a{sv}"));
        subject.add ("{sv}", "name", new Variant.string (bus.unique_name));

        // 1: the person may be asked for their password
        var reply = yield bus.call (NAME, PATH, IFACE, "CheckAuthorization",
                                    new Variant ("((sa{sv})sa{ss}us)", "system-bus-name", subject, ACTION,
                                                 new VariantBuilder (new VariantType ("a{ss}")), 1, ""),
                                    new VariantType ("((bba{ss}))"), DBusCallFlags.NONE, int.MAX);

        return reply.get_child_value (0).get_child_value (0).get_boolean ();
    }
}

/**
 * Oculus: oculus-app-services says which installed app (or program of the OS image) a caller is, and
 * confirms the person. Both need capabilities the person approved for Mauborgne.
 */
public class AppServicesTrust : Object, Trust {

    private const string NAME = "com.oculusdesktop.AppFeatures";
    private const string PATH = "/com/oculusdesktop/AppFeatures";

    public bool can_remember {
        get { return true; }
    }

    private async Variant call (string method, Variant? parameters, string reply, UnixFDList? fds = null) throws Error {
        try {
            var bus = yield Bus.get (BusType.SYSTEM);

            return yield bus.call_with_unix_fd_list (NAME, PATH, NAME, method, parameters, new VariantType (reply),
                                                     DBusCallFlags.NONE, int.MAX, fds);
        } catch (Error e) {
            var remote = DBusError.get_remote_error (e) ?? "";

            // NotAllowed is the capability switched off, not the person saying no: that is an answer of VerifyUser
            throw new CredentialError.UNAVAILABLE (
                remote.has_suffix (".NotAllowed")
                    ? "Allow Mauborgne to identify other apps and to confirm it is you, on its page in Software"
                    : "This computer cannot identify other apps or confirm it is you for Mauborgne");
        }
    }

    public async Caller identify (DBusConnection session, string sender) throws Error {
        UnixFDList? passed;
        var reply = yield session.call_with_unix_fd_list (
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetConnectionCredentials",
            new Variant ("(s)", sender), new VariantType ("(a{sv})"), DBusCallFlags.NONE, -1, null, null, out passed);

        var handle = reply.get_child_value (0).lookup_value ("ProcessFD", VariantType.HANDLE);

        if (handle == null || passed == null) {
            throw new CredentialError.UNAVAILABLE ("This computer's message bus cannot say which process is asking");
        }

        var fds = new UnixFDList ();
        fds.append (passed.get (handle.get_handle ()));
        var answer = yield call ("IdentifyCaller", new Variant ("(h)", 0), "(ss)", fds);

        string id, name;
        answer.get ("(ss)", out id, out name);

        if (id == "") {
            throw new CredentialError.DENIED ("Mauborgne cannot tell which app is asking");
        }

        if (id == Caller.PASSKEY_SERVICE) {
            return new Caller (id, _("This computer's passkey service"));
        }

        return new Caller (id, name != "" ? name : id);
    }

    public async bool verify () throws Error {
        var reply = yield call ("VerifyUser", null, "(b)");

        return reply.get_child_value (0).get_boolean ();
    }
}
