/**
 * A web page inside the app, for signing in to or signing up with the Customer Portal.
 * Pass a redirect_prefix to catch the OAuth redirect, which is reported through redirected.
 */
public class WebPageDialog : Mauborgne.Dialog {

    public signal void redirected (string uri);

    public string start_url { get; construct; }
    public string? redirect_prefix { get; construct; }

    private PortalWebView portal;

    public WebPageDialog (string title, string start_url, string? redirect_prefix = null) {
        Object (title: title, start_url: start_url, redirect_prefix: redirect_prefix);
    }

    public bool registration { get; construct; }
    public string? bearer { private get; construct; }

    /** Opens with a request carrying the token, if there is one; the token is never part of the address. */
    public WebPageDialog.authorized (string title, string start_url, string redirect_prefix, string? bearer) {
        Object (title: title, start_url: start_url, redirect_prefix: redirect_prefix, registration: true, bearer: bearer);
    }

    construct {
        default_width = 520;
        default_height = 680;

        portal = registration
            ? new PortalWebView.authorized (start_url, redirect_prefix, bearer)
            : new PortalWebView (start_url, redirect_prefix);
        portal.redirected.connect ((uri) => redirected (uri));

        portal.widget.notify["title"].connect (() => {
            if (portal.widget.title != null && portal.widget.title != "") {
                title = portal.widget.title;
            }
        });

        get_content_area ().append (portal.widget);
    }

    internal void run_script_for_test (string script) {
        portal.run_script_for_test (script);
    }
}
