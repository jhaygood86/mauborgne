/**
 * A web page inside the app, for signing in to or signing up with the Customer Portal.
 * Pass a redirect_prefix to catch the OAuth redirect: navigating to it is stopped and
 * reported through redirected, so nothing has to listen on that address.
 */
public class WebPageDialog : Adw.Dialog {

    public signal void redirected (string uri);

    public string start_url { get; construct; }
    public string? redirect_prefix { get; construct; }

    private PortalWebView portal;

    public WebPageDialog (string title, string start_url, string? redirect_prefix = null) {
        Object (title: title, start_url: start_url, redirect_prefix: redirect_prefix);
    }

    construct {
        content_width = 520;
        content_height = 680;

        portal = new PortalWebView (start_url, redirect_prefix);
        portal.redirected.connect ((uri) => redirected (uri));

        var header = new Adw.HeaderBar ();
        var window_title = new Adw.WindowTitle (title, "");
        header.title_widget = window_title;

        portal.widget.notify["title"].connect (() => {
            if (portal.widget.title != null && portal.widget.title != "") {
                window_title.title = portal.widget.title;
            }
        });

        var toolbar_view = new Adw.ToolbarView ();
        toolbar_view.add_top_bar (header);
        toolbar_view.content = portal.widget;

        child = toolbar_view;
    }

    internal void run_script_for_test (string script) {
        portal.run_script_for_test (script);
    }
}
