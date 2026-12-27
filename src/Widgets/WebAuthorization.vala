/** Shows the Customer Portal sign-in in an embedded web view and catches the OAuth redirect. */
public class WebViewAuthorizationBrowser : Object, AuthorizationBrowser {

    private const int FIRST_PORT = 49152;
    private const int PORT_COUNT = 16384;

    private Gtk.Window parent;

    public WebViewAuthorizationBrowser (Gtk.Window parent) {
        this.parent = parent;
    }

    public async AuthorizationCallback authorize (BuildAuthorizeUrl build_url) throws Error {
        // The CRM accepts any loopback port, so this address needs no registration; the web view
        // stops the navigation before anything connects.
        var redirect = "http://127.0.0.1:%d/callback".printf (FIRST_PORT + Random.int_range (0, PORT_COUNT));

        var dialog = new WebPageDialog (_("Sign in to Cloud Backup"), build_url (redirect), redirect);

        AuthorizationCallback? result = null;
        var finished = false;
        SourceFunc resume = authorize.callback;

        dialog.redirected.connect ((uri) => {
            if (result == null) {
                result = parse_callback (uri);
                dialog.force_close ();
            }
        });

        dialog.closed.connect (() => {
            if (!finished) {
                finished = true;
                resume ();
            }
        });

        dialog.present (parent);
        yield;

        if (result == null) {
            throw new LicenseSignInError.CANCELLED ("Sign-in was closed");
        }

        return result;
    }

    internal static AuthorizationCallback parse_callback (string uri) {
        string? code = null;
        string? state = null;
        string? error = null;

        try {
            var parsed = Uri.parse (uri, UriFlags.PARSE_RELAXED);
            var query = parsed.get_query ();

            if (query != null) {
                var parameters = Uri.parse_params (query);
                code = parameters.lookup ("code");
                state = parameters.lookup ("state");
                error = parameters.lookup ("error");
            }
        } catch (Error e) {
            error = "invalid_redirect";
        }

        return new AuthorizationCallback (code, state, error);
    }
}
