/** The Portal's registration page in the app's own web view. */
public class WebViewRegistration : Object, OrbylisRegistration {

    private Gtk.Window parent;

    /** The page while it shows, for tests. */
    internal WebPageDialog? dialog { get; private set; }

    public WebViewRegistration (Gtk.Window parent) {
        this.parent = parent;
    }

    public async bool show_page (string url, string? bearer, string completed_url) {
        var page = new WebPageDialog.authorized (_("Sign Up for Cloud Backup"), url, completed_url, bearer);
        var completed = false;
        var finished = false;
        SourceFunc resume = show_page.callback;

        page.redirected.connect ((uri) => {
            if (!completed) {
                completed = true;
                // not from inside the web view's own decision
                Idle.add (() => {
                    page.force_close ();
                    return Source.REMOVE;
                });
            }
        });

        page.closed.connect (() => {
            if (!finished) {
                finished = true;
                Idle.add ((owned) resume);
            }
        });

        dialog = page;
        page.present (parent);
        yield;
        dialog = null;

        return completed;
    }
}
