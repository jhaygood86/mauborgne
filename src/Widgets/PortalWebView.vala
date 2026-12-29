/**
 * The web view behind the sign-in and sign-up dialogs. Pass a redirect_prefix to catch the OAuth
 * redirect: navigating to it is stopped and reported, so nothing has to listen on that address.
 */
public class PortalWebView : Object {

    public signal void redirected (string uri);

    public string? redirect_prefix { get; construct; }
    public WebKit.WebView widget { get; private set; }

    public PortalWebView (string start_url, string? redirect_prefix) {
        Object (redirect_prefix: redirect_prefix);

        widget.load_uri (start_url);
    }

#if ORBYLIS
    /** As the constructor, sending the token (if any) as the first request's Authorization header. */
    public PortalWebView.authorized (string start_url, string? redirect_prefix, string? bearer) {
        Object (redirect_prefix: redirect_prefix);

        var request = new WebKit.URIRequest (start_url);

        if (bearer != null) {
            request.get_http_headers ().replace ("Authorization", "Bearer " + bearer);
        }

        widget.load_request (request);
    }

#endif
    construct {
        // Nothing about the Portal session is kept: signing in again later starts fresh.
        widget = (WebKit.WebView) Object.new (typeof (WebKit.WebView),
            "network-session", new WebKit.NetworkSession.ephemeral ());
        widget.vexpand = true;
        widget.hexpand = true;

        widget.decide_policy.connect (on_decide_policy);
        widget.load_failed.connect (on_load_failed);
    }

    /** Lets a test make the page navigate, standing in for the Portal's redirect. */
    internal void run_script_for_test (string script) {
        widget.evaluate_javascript.begin (script, -1, null, null, null);
    }

    private bool is_redirect (string? uri) {
        return redirect_prefix != null && uri != null && uri.has_prefix (redirect_prefix);
    }

    private bool on_decide_policy (WebKit.PolicyDecision decision, WebKit.PolicyDecisionType type) {
        if (type != WebKit.PolicyDecisionType.NAVIGATION_ACTION && type != WebKit.PolicyDecisionType.NEW_WINDOW_ACTION) {
            return false;
        }

        var navigation = decision as WebKit.NavigationPolicyDecision;
        var uri = navigation.navigation_action.get_request ().get_uri ();

        if (is_redirect (uri)) {
            decision.ignore ();
            redirected (uri);
            return true;
        }

        if (type == WebKit.PolicyDecisionType.NEW_WINDOW_ACTION) {
            // links that want a new window open in this one
            decision.ignore ();
            widget.load_uri (uri);
            return true;
        }

        return false;
    }

    private bool on_load_failed (WebKit.LoadEvent event, string failing_uri, Error error) {
        // nothing listens on the redirect address; seeing it fail is also how a redirect arrives
        if (is_redirect (failing_uri)) {
            redirected (failing_uri);
            return true;
        }

        return false;
    }
}
