/*
 * A license through the Orbylis Desktop account: Orbylis Online Accounts gives a short lived access token for this app, and the
 * Customer Portal exchanges it for the same license JWT its own sign-in issues. The token is asked for again before every use
 * and never stored or logged.
 */
public errordomain OrbylisSignInError {
    /** There is no Orbylis Desktop account on this computer. */
    NO_ACCOUNT,
    /** Online Accounts cannot help (missing, or it refused): sign in on the Portal instead. */
    USE_PORTAL,
    /** The Portal is busy or unreachable. */
    TRY_LATER,
    /** Still no license after registering; the message is the Portal's reason. */
    REFUSED,
    /** A bug or misconfiguration. */
    FAILED
}

/** Where access tokens for the Orbylis account come from. */
public interface OrbylisAccounts : Object {
    /** A fresh token. Throws OrbylisSignInError, or LicenseSignInError.CANCELLED. */
    public abstract async string access_token (Cancellable? cancellable) throws Error;

    /** Returns once there is an account. Throws LicenseSignInError.CANCELLED if cancelled first. */
    public abstract async void wait_for_account (Cancellable cancellable) throws Error;

    /** Opens the settings page where an account is added. */
    public abstract async void open_settings (Gtk.Window parent) throws Error;
}

/** Shows the Portal's registration page. */
public interface OrbylisRegistration : Object {
    /**
     * Loads url, sending bearer with the request if it is not null. True once the page reaches completed_url, false if
     * the user closes it first.
     */
    public abstract async bool show_page (string url, string? bearer, string completed_url);
}

/** Orbylis Online Accounts over D-Bus. The call is made from this process: the service tells apps apart by their Flatpak ID. */
public class OnlineAccounts : Object, OrbylisAccounts {

    private const string NAME = "org.gnome.OnlineAccounts";
    private const string PATH = "/org/gnome/OnlineAccounts";

    public async string access_token (Cancellable? cancellable) throws Error {
        try {
            var bus = yield Bus.get (BusType.SESSION, cancellable);
            var path = yield find_account (bus, cancellable);

            // the first call opens an approval window, which can take as long as the user takes
            var reply = yield bus.call (NAME, path, NAME + ".OAuth2Based", "GetAccessToken", null, new VariantType ("(si)"),
                                        DBusCallFlags.NONE, int.MAX, cancellable);

            string token;
            int expires_in;
            reply.get ("(si)", out token, out expires_in);

            return token;
        } catch (IOError.CANCELLED e) {
            throw new LicenseSignInError.CANCELLED ("Cancelled");
        } catch (OrbylisSignInError e) {
            throw e;
        } catch (Error e) {
            throw new OrbylisSignInError.USE_PORTAL ("%s", DBusError.get_remote_error (e) ?? e.message);
        }
    }

    public async void wait_for_account (Cancellable cancellable) throws Error {
        var bus = yield Bus.get (BusType.SESSION, cancellable);

        while (!cancellable.is_cancelled ()) {
            try {
                yield find_account (bus, cancellable);
                return;
            } catch (OrbylisSignInError.NO_ACCOUNT e) {
                // not yet
            }

            Timeout.add (1000, () => {
                wait_for_account.callback ();
                return Source.REMOVE;
            });
            yield;
        }

        throw new LicenseSignInError.CANCELLED ("Cancelled");
    }

    public async void open_settings (Gtk.Window parent) throws Error {
        yield new Gtk.UriLauncher ("settings://accounts/online").launch (parent, null);
    }

    private async string find_account (DBusConnection bus, Cancellable? cancellable) throws Error {
        var reply = yield bus.call (NAME, PATH, "org.freedesktop.DBus.ObjectManager", "GetManagedObjects", null,
                                    new VariantType ("(a{oa{sa{sv}}})"), DBusCallFlags.NONE, -1, cancellable);
        var objects = reply.get_child_value (0);

        for (size_t i = 0; i < objects.n_children (); i++) {
            var entry = objects.get_child_value (i);
            var interfaces = entry.get_child_value (1);
            var account = interfaces.lookup_value (NAME + ".Account", null);

            if (account == null || interfaces.lookup_value (NAME + ".OAuth2Based", null) == null) {
                continue;
            }

            var provider = account.lookup_value ("ProviderType", VariantType.STRING);

            if (provider != null && provider.get_string () == "orbylis") {
                return entry.get_child_value (0).get_string ();
            }
        }

        throw new OrbylisSignInError.NO_ACCOUNT ("No Orbylis Desktop account");
    }
}

/** Gets and stores a license for the Orbylis account, registering with the Portal first if it asks for that. */
public class OrbylisSignIn : Object {

    /** The registration page is about to show (true) or has closed (false). */
    public signal void registering (bool shown);

    private enum Outcome {
        LICENSED,
        TOKEN_REFUSED,
        REGISTER
    }

    private class Answer {
        public Outcome outcome;
        public string register_url = "";
        public string reason = "";
        public string state = "";
    }

    /** Set when run () failed because the account has no license, which signing up can change. */
    public bool needs_license { get; private set; }

    private OrbylisAccounts accounts;
    private LicenseService licenses;
    private OrbylisRegistration registration;
    private Soup.Session http;

    public OrbylisSignIn (OrbylisAccounts accounts, LicenseService licenses, OrbylisRegistration registration) {
        this.accounts = accounts;
        this.licenses = licenses;
        this.registration = registration;
        this.http = new Soup.Session () {
            user_agent = "Mauborgne/%s".printf (VERSION)
        };
    }

    /** Returns once the license is stored. Throws OrbylisSignInError or LicenseSignInError.CANCELLED. */
    public async void run (Cancellable? cancellable = null) throws Error {
        var answer = yield exchange (cancellable);

        if (answer.outcome == Outcome.LICENSED) {
            return;
        }

        var portal = licenses.portal_base;
        var token = yield accounts.access_token (cancellable);

        registering (true);
        var completed = yield registration.show_page (answer.register_url,
                                                     answer.register_url.has_prefix (portal) ? token : null,
                                                     portal + "orbylis/register/complete");
        registering (false);

        if (!completed) {
            throw new LicenseSignInError.CANCELLED ("Registration was closed");
        }

        answer = yield exchange (cancellable);

        if (answer.outcome != Outcome.LICENSED) {
            needs_license = answer.state == "license_required";
            throw new OrbylisSignInError.REFUSED ("%s", answer.reason);
        }
    }

    /** One exchange, tried again with a new token if the Portal rejects the first. Never returns TOKEN_REFUSED. */
    private async Answer exchange (Cancellable? cancellable) throws Error {
        var answer = yield post (yield accounts.access_token (cancellable), cancellable);

        if (answer.outcome == Outcome.TOKEN_REFUSED) {
            answer = yield post (yield accounts.access_token (cancellable), cancellable);
        }

        if (answer.outcome == Outcome.TOKEN_REFUSED) {
            throw new OrbylisSignInError.USE_PORTAL ("The Portal does not accept the account's token");
        }

        return answer;
    }

    /** The last part of the sign-up link identifies the product being signed up for. */
    public static string signup_token () {
        var parts = Mauborgne.CloudBackupLinks.SIGNUP_URL.split ("/");

        return parts[parts.length - 1];
    }

    private async Answer post (string token, Cancellable? cancellable) throws Error {
        var fields = new HashTable<string, string> (str_hash, str_equal);
        fields["client_id"] = LicenseService.client_id ();
        fields["signup_token"] = signup_token ();

        var message = new Soup.Message.from_encoded_form ("POST", licenses.portal_base + "api/orbylis/license",
                                                          Soup.Form.encode_hash (fields));
        message.request_headers.replace ("Authorization", "Bearer " + token);
        // the token goes to this address and no other
        message.flags |= Soup.MessageFlags.NO_REDIRECT;

        Bytes response;

        try {
            response = yield http.send_and_read_async (message, Priority.DEFAULT, cancellable);
        } catch (IOError.CANCELLED e) {
            throw new LicenseSignInError.CANCELLED ("Cancelled");
        } catch (Error e) {
            throw new OrbylisSignInError.TRY_LATER ("Could not reach the Customer Portal");
        }

        var status = (uint) message.status_code;
        var body = object_of (response);
        var state = text_of (body, "status");
        var answer = new Answer ();

        switch (status) {
            case 200:
                var license = text_of (body, "licenseKey");

                if (state == "licensed" && license != null && licenses.adopt (license)) {
                    answer.outcome = Outcome.LICENSED;
                    return answer;
                }

                break;
            case 401:
                answer.outcome = Outcome.TOKEN_REFUSED;
                return answer;
            case 403:
                var url = text_of (body, "registerUrl");

                if (url != null && (url.has_prefix ("https://") || url.has_prefix (licenses.portal_base))
                    && (state == "registration_required" || state == "license_required" || state == "terms_required")) {
                    answer.outcome = Outcome.REGISTER;
                    answer.register_url = url;
                    answer.state = state;
                    answer.reason = text_of (body, "reason") ?? state;
                    return answer;
                }

                break;
            case 429:
            case 503:
                throw new OrbylisSignInError.TRY_LATER ("The Customer Portal is busy");
        }

        throw new OrbylisSignInError.FAILED ("The Customer Portal answered %u", status);
    }

    private static Json.Object? object_of (Bytes bytes) {
        var parser = new Json.Parser ();

        // a refusal may have no body at all
        if (bytes.get_size () == 0) {
            return null;
        }

        try {
            parser.load_from_data ((string) bytes.get_data (), (ssize_t) bytes.get_size ());
        } catch (Error e) {
            return null;
        }

        var root = parser.get_root ();

        return root != null && root.get_node_type () == Json.NodeType.OBJECT ? root.dup_object () : null;
    }

    private static string? text_of (Json.Object? object, string name) {
        if (object == null || !object.has_member (name) || object.get_member (name).get_value_type () != typeof (string)) {
            return null;
        }

        return object.get_string_member (name);
    }
}
