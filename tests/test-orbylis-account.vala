/* The Orbylis edition's license through the Orbylis Desktop account, against a mock Online Accounts and a mock Portal. */
namespace OrbylisAccountTests {

    private const string SIGNUP_TOKEN = "CiNvjP-rrA36PRLwEgIhp5LnMARROZGc0cYBVWlLB3g";

    // ---- mock Online Accounts ------------------------------------------------------------

    [DBus (name = "org.gnome.OnlineAccounts.Error")]
    private errordomain AccountsError {
        NOT_AUTHORIZED
    }

    [DBus (name = "org.freedesktop.DBus.ObjectManager")]
    private class MockManager : Object {
        internal string provider = "orbylis";

        public HashTable<ObjectPath, HashTable<string, HashTable<string, Variant>>> get_managed_objects () throws DBusError, IOError {
            var objects = new HashTable<ObjectPath, HashTable<string, HashTable<string, Variant>>> (str_hash, str_equal);
            objects.insert (new ObjectPath ("/org/gnome/OnlineAccounts/Manager"), new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal));
            objects.insert (new ObjectPath ("/org/gnome/OnlineAccounts/Accounts/other"), account ("google"));
            objects.insert (new ObjectPath ("/org/gnome/OnlineAccounts/Accounts/mine"), account (provider));

            return objects;
        }

        private HashTable<string, HashTable<string, Variant>> account (string type) {
            var properties = new HashTable<string, Variant> (str_hash, str_equal);
            properties.insert ("ProviderType", new Variant.string (type));

            var interfaces = new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
            interfaces.insert ("org.gnome.OnlineAccounts.Account", properties);
            interfaces.insert ("org.gnome.OnlineAccounts.OAuth2Based", new HashTable<string, Variant> (str_hash, str_equal));

            return interfaces;
        }
    }

    [DBus (name = "org.gnome.OnlineAccounts.OAuth2Based")]
    private class MockOAuth2 : Object {
        internal bool refuse = false;
        internal bool hold = false;
        internal int asked = 0;

        public async void get_access_token (out string access_token, out int expires_in) throws AccountsError, DBusError, IOError {
            asked++;
            access_token = "bus-token";
            expires_in = 600;

            if (refuse) {
                throw new AccountsError.NOT_AUTHORIZED ("refused");
            }

            // the approval window nobody answers, for a while
            if (hold) {
                Timeout.add (500, get_access_token.callback);
                yield;
            }
        }
    }

    private class MockAccountsService {
        public MockManager manager = new MockManager ();
        public MockOAuth2 oauth2 = new MockOAuth2 ();

        private DBusConnection bus;
        private uint[] objects = {};
        private uint name;

        public MockAccountsService () {
            var waiter = new TestSupport.Waiter ();

            try {
                bus = Bus.get_sync (BusType.SESSION);
                objects += bus.register_object ("/org/gnome/OnlineAccounts", manager);
                objects += bus.register_object ("/org/gnome/OnlineAccounts/Accounts/mine", oauth2);
            } catch (IOError e) {
                Test.fail ();
            }

            name = Bus.own_name_on_connection (bus, "org.gnome.OnlineAccounts", BusNameOwnerFlags.NONE, () => waiter.done ());
            waiter.wait ();
        }

        public void stop () {
            Bus.unown_name (name);

            foreach (var id in objects) {
                bus.unregister_object (id);
            }
        }
    }

    // ---- fakes ---------------------------------------------------------------------------

    private class FakeAccounts : Object, OrbylisAccounts {
        public int issued = 0;
        public Error? failure = null;
        public bool hold = false;
        public int settings_opened = 0;
        public bool settings_missing = false;
        /** Whether the account shows up while being waited for. */
        public bool appears = false;

        public async void wait_for_account (Cancellable cancellable) throws Error {
            if (appears) {
                failure = null;
                return;
            }

            SourceFunc resume = wait_for_account.callback;
            var source = new CancellableSource (cancellable);
            source.set_callback (() => {
                resume ();
                return Source.REMOVE;
            });
            source.attach ();
            yield;

            throw new LicenseSignInError.CANCELLED ("cancelled");
        }

        public async void open_settings (Gtk.Window parent) throws Error {
            settings_opened++;

            if (settings_missing) {
                throw new IOError.NOT_SUPPORTED ("nothing handles settings");
            }
        }

        public async string access_token (Cancellable? cancellable) throws Error {
            if (failure != null) {
                throw failure;
            }

            // waits until the user gives up
            if (hold) {
                SourceFunc resume = access_token.callback;
                var source = new CancellableSource (cancellable);
                source.set_callback (() => {
                    resume ();
                    return Source.REMOVE;
                });
                source.attach ();
                yield;

                throw new LicenseSignInError.CANCELLED ("cancelled");
            }

            return "token-%d".printf (++issued);
        }
    }

    private class FakeRegistration : Object, OrbylisRegistration {
        public bool complete = true;
        public string? url = null;
        public string? bearer = null;
        public string? completed_url = null;

        public async bool show_page (string url, string? bearer, string completed_url) {
            this.url = url;
            this.bearer = bearer;
            this.completed_url = completed_url;

            return complete;
        }
    }

    private class MemoryStore : Object, LicenseStore {
        public string? license = null;

        public string? load () {
            return license;
        }

        public void save (string value) {
            license = value;
        }

        public void clear () {
            license = null;
        }
    }

    private class FakeBrowser : Object, AuthorizationBrowser {
        public int opened = 0;

        public async AuthorizationCallback authorize (BuildAuthorizeUrl build_url) throws Error {
            opened++;
            throw new LicenseSignInError.CANCELLED ("closed");
        }
    }

    private class Portal : Object {
        public Soup.Server server = new Soup.Server (null);
        public string url;

        /* the answers to the exchange, in order; the last one repeats */
        public uint[] statuses = {};
        public string[] bodies = {};

        public int exchanges = 0;
        public string[] authorizations = {};
        public string? form = null;
        public bool page_requested = false;
        public string? page_authorization = null;
        public bool page_completes = true;

        public Portal () {
            server.add_handler (null, (srv, message, path, query) => {
                var authorization = message.get_request_headers ().get_one ("Authorization");

                if (path == "/api/orbylis/license") {
                    var body = message.get_request_body ();
                    var text = new StringBuilder.sized ((size_t) body.length);
                    text.append_len ((string) body.data, (ssize_t) body.length);
                    form = text.str;
                    authorizations += authorization ?? "";

                    var i = int.min (exchanges++, statuses.length - 1);
                    message.set_status (statuses[i], null);

                    if (statuses[i] == 307) {
                        message.get_response_headers ().append ("Location", url + "elsewhere");
                    }

                    message.set_response ("application/json", Soup.MemoryUse.COPY, bodies[i].data);
                } else if (path == "/register") {
                    page_requested = true;
                    page_authorization = authorization;
                    var script = page_completes ? "<script>window.location = '/orbylis/register/complete';</script>" : "";
                    message.set_status (200, null);
                    message.set_response ("text/html", Soup.MemoryUse.COPY, ("<html><body>Register" + script + "</body></html>").data);
                } else {
                    message.set_status (404, null);
                }
            });

            try {
                server.listen_local (0, Soup.ServerListenOptions.IPV4_ONLY);
            } catch (Error e) {
                Test.fail ();
            }

            url = server.get_uris ().data.to_string ();
        }

        public void answer (uint status, string body) {
            statuses += status;
            bodies += body;
        }

        public void license (string token) {
            answer (200, "{\"status\":\"licensed\",\"licenseKey\":\"%s\",\"expiresIn\":600}".printf (token));
        }

        public void register_first (string state, string register_url) {
            answer (403, "{\"status\":\"%s\",\"registerUrl\":\"%s\"}".printf (state, register_url));
        }

        public void stop () {
            server.disconnect ();
        }
    }

    private string license_token () {
        var header = LicenseService.base64_url ("{\"alg\":\"RS256\"}".data);
        var claims = LicenseService.base64_url ("{\"exp\":%lld}".printf (new DateTime.now_utc ().to_unix () + 86400 * 90).data);

        return "%s.%s.%s".printf (header, claims, LicenseService.base64_url ("signature".data));
    }

    private class Exchange {
        public Portal portal = new Portal ();
        public FakeAccounts accounts = new FakeAccounts ();
        public FakeRegistration registration = new FakeRegistration ();
        public MemoryStore store = new MemoryStore ();
        public FakeBrowser browser = new FakeBrowser ();
        public LicenseService licenses;

        public Exchange () {
            Environment.set_variable ("MAUBORGNE_PORTAL_URL", portal.url, true);
            licenses = new LicenseService (browser, store);
        }

        /* Runs the sign-in; returns what it threw */
        public Error? run (Cancellable? cancellable = null) {
            var sign_in = new OrbylisSignIn (accounts, licenses, registration);
            var waiter = new TestSupport.Waiter ();
            Error? failure = null;

            sign_in.run.begin (cancellable, (obj, res) => {
                try {
                    sign_in.run.end (res);
                } catch (Error e) {
                    failure = e;
                }

                waiter.done ();
            });
            waiter.wait ();

            return failure;
        }
    }

    public void register () {
        Test.add_func ("/cloud/orbylis_licensed", test_licensed);
        Test.add_func ("/cloud/orbylis_registration", test_registration);
        Test.add_func ("/cloud/orbylis_registration_unfinished", test_registration_unfinished);
        Test.add_func ("/cloud/orbylis_invalid_token", test_invalid_token);
        Test.add_func ("/cloud/orbylis_failures", test_failures);
        Test.add_func ("/cloud/orbylis_online_accounts", test_online_accounts);
        Test.add_func ("/ui/orbylis_register_page", test_register_page);
        Test.add_func ("/ui/orbylis_flow", test_flow);
    }

    // ---- the exchange --------------------------------------------------------------------

    private void test_licensed () {
        var exchange = new Exchange ();
        var token = license_token ();
        exchange.portal.license (token);

        assert_true (exchange.run () == null);
        assert_cmpstr (exchange.store.license, CompareOperator.EQ, token);
        assert_cmpstr (exchange.portal.authorizations[0], CompareOperator.EQ, "Bearer token-1");

        var form = Soup.Form.decode (exchange.portal.form);
        assert_cmpstr (form.lookup ("client_id"), CompareOperator.EQ, LicenseService.client_id ());
        assert_cmpstr (form.lookup ("signup_token"), CompareOperator.EQ, SIGNUP_TOKEN);
        assert_cmpuint (form.size (), CompareOperator.EQ, 2);
        exchange.portal.stop ();
    }

    private void test_registration () {
        foreach (var state in new string[] { "registration_required", "license_required", "terms_required" }) {
            var exchange = new Exchange ();
            var url = exchange.portal.url + "register";
            exchange.portal.register_first (state, url);
            exchange.portal.license (license_token ());

            assert_true (exchange.run () == null);
            assert_cmpstr (exchange.registration.url, CompareOperator.EQ, url);
            // each use has a token of its own
            assert_cmpstr (exchange.registration.bearer, CompareOperator.EQ, "token-2");
            assert_cmpstr (exchange.portal.authorizations[1], CompareOperator.EQ, "Bearer token-3");
            assert_cmpstr (exchange.registration.completed_url, CompareOperator.EQ, exchange.portal.url + "orbylis/register/complete");
            assert_nonnull (exchange.store.license);
            exchange.portal.stop ();
        }

        // a page elsewhere gets no token
        var exchange = new Exchange ();
        exchange.portal.register_first ("license_required", "https://elsewhere.invalid/register");
        exchange.portal.license (license_token ());

        assert_true (exchange.run () == null);
        assert_null (exchange.registration.bearer);
        exchange.portal.stop ();
    }

    private void test_registration_unfinished () {
        var closed = new Exchange ();
        closed.portal.register_first ("registration_required", closed.portal.url + "register");
        closed.registration.complete = false;

        assert_true (closed.run () is LicenseSignInError.CANCELLED);
        assert_cmpint (closed.portal.exchanges, CompareOperator.EQ, 1);
        closed.portal.stop ();

        // still refused afterwards: say why rather than opening the page again
        var refused = new Exchange ();
        var url = refused.portal.url + "register";
        refused.portal.answer (403, "{\"status\":\"license_required\",\"reason\":\"Seats are full\",\"registerUrl\":\"%s\"}".printf (url));

        var failure = refused.run ();
        assert_true (failure is OrbylisSignInError.REFUSED);
        assert_cmpstr (failure.message, CompareOperator.EQ, "Seats are full");
        assert_cmpint (refused.portal.exchanges, CompareOperator.EQ, 2);
        refused.portal.stop ();
    }

    private void test_invalid_token () {
        var once = new Exchange ();
        once.portal.answer (401, "{\"error\":\"invalid_token\"}");
        once.portal.license (license_token ());

        assert_true (once.run () == null);
        assert_cmpstr (once.portal.authorizations[1], CompareOperator.EQ, "Bearer token-2");
        once.portal.stop ();

        var twice = new Exchange ();
        twice.portal.answer (401, "{\"error\":\"invalid_token\"}");

        assert_true (twice.run () is OrbylisSignInError.USE_PORTAL);
        assert_cmpint (twice.portal.exchanges, CompareOperator.EQ, 2);
        twice.portal.stop ();
    }

    private void expect (uint status, string body, int code) {
        var exchange = new Exchange ();
        exchange.portal.answer (status, body);

        var failure = exchange.run ();
        assert_true (failure is OrbylisSignInError);
        assert_cmpint (failure.code, CompareOperator.EQ, code);
        assert_cmpint (exchange.portal.exchanges, CompareOperator.EQ, 1);
        assert_null (exchange.store.license);
        exchange.portal.stop ();
    }

    private void test_failures () {
        expect (400, "{\"error\":\"invalid_request\"}", OrbylisSignInError.FAILED);
        expect (429, "", OrbylisSignInError.TRY_LATER);
        expect (503, "not json", OrbylisSignInError.TRY_LATER);
        expect (500, "[]", OrbylisSignInError.FAILED);
        expect (200, "{\"status\":\"licensed\",\"licenseKey\":\"not a license\"}", OrbylisSignInError.FAILED);
        expect (403, "{\"status\":\"license_required\",\"registerUrl\":\"file:///etc/passwd\"}", OrbylisSignInError.FAILED);
        expect (403, "{\"status\":\"banned\",\"registerUrl\":\"https://example.invalid/\"}", OrbylisSignInError.FAILED);
        // the token is not carried along a redirect
        expect (307, "", OrbylisSignInError.FAILED);

        var offline = new Exchange ();
        offline.portal.stop ();
        assert_true (offline.run () is OrbylisSignInError.TRY_LATER);

        var cancelled = new Exchange ();
        cancelled.accounts.hold = true;
        var cancellable = new Cancellable ();
        Timeout.add (50, () => {
            cancellable.cancel ();
            return Source.REMOVE;
        });

        var gave_up = cancelled.run (cancellable);
        assert_true (gave_up is IOError.CANCELLED || gave_up is LicenseSignInError.CANCELLED);
        assert_cmpint (cancelled.portal.exchanges, CompareOperator.EQ, 0);
        cancelled.portal.stop ();
    }

    // ---- Online Accounts -----------------------------------------------------------------

    private string? ask_bus (out Error? failure, Cancellable? cancellable = null) {
        var accounts = new OnlineAccounts ();
        var waiter = new TestSupport.Waiter ();
        string? token = null;
        Error? thrown = null;

        accounts.access_token.begin (cancellable, (obj, res) => {
            try {
                token = accounts.access_token.end (res);
            } catch (Error e) {
                thrown = e;
            }

            waiter.done ();
        });
        waiter.wait ();
        failure = thrown;

        return token;
    }

    private Error? await_account (Cancellable cancellable) {
        var accounts = new OnlineAccounts ();
        var waiter = new TestSupport.Waiter ();
        Error? thrown = null;

        accounts.wait_for_account.begin (cancellable, (obj, res) => {
            try {
                accounts.wait_for_account.end (res);
            } catch (Error e) {
                thrown = e;
            }

            waiter.done ();
        });
        waiter.wait ();

        return thrown;
    }

    private void test_online_accounts () {
        Error? failure;

        // no service at all
        assert_null (ask_bus (out failure));
        assert_true (failure is OrbylisSignInError.USE_PORTAL);

        var mock = new MockAccountsService ();

        assert_cmpstr (ask_bus (out failure), CompareOperator.EQ, "bus-token");
        assert_true (failure == null);

        mock.manager.provider = "owncloud";
        assert_null (ask_bus (out failure));
        assert_true (failure is OrbylisSignInError.NO_ACCOUNT);
        mock.manager.provider = "orbylis";

        mock.oauth2.refuse = true;
        assert_null (ask_bus (out failure));
        assert_true (failure is OrbylisSignInError.USE_PORTAL);
        mock.oauth2.refuse = false;

        mock.oauth2.hold = true;
        var cancellable = new Cancellable ();
        Timeout.add (100, () => {
            cancellable.cancel ();
            return Source.REMOVE;
        });
        assert_null (ask_bus (out failure, cancellable));
        // GLib reports a cancelled call as its own error
        assert_true (failure is IOError.CANCELLED || failure is LicenseSignInError.CANCELLED);
        assert_cmpint (mock.oauth2.asked, CompareOperator.EQ, 3);

        // waiting for an account ends when it is added, or when the person gives up
        mock.oauth2.hold = false;
        mock.manager.provider = "owncloud";
        Timeout.add (200, () => {
            mock.manager.provider = "orbylis";
            return Source.REMOVE;
        });
        assert_true (await_account (new Cancellable ()) == null);

        mock.manager.provider = "owncloud";
        var give_up = new Cancellable ();
        Timeout.add (200, () => {
            give_up.cancel ();
            return Source.REMOVE;
        });
        var gave_up = await_account (give_up);
        assert_true (gave_up is IOError.CANCELLED || gave_up is LicenseSignInError.CANCELLED);
        mock.manager.provider = "orbylis";

        // let the held call answer before the object goes away
        var waiter = new TestSupport.Waiter ();
        Timeout.add (600, () => {
            waiter.done ();
            return Source.REMOVE;
        });
        waiter.wait ();
        mock.stop ();
    }

    // ---- the windows ---------------------------------------------------------------------

    private bool can_show_web () {
        if (!TestSupport.display_available () || !TestSupport.session_bus_available ()) {
            Test.skip ("needs a display and a session bus");
            return false;
        }

        Granite.init ();

        return true;
    }

    private void test_register_page () {
        if (!can_show_web ()) {
            return;
        }

        // Broadway has no OpenGL, which WebKit warns about
        var fatal = Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
        var parent = new Gtk.Window ();
        parent.present ();

        foreach (var bearer in new string?[] { "page-token", null }) {
            var portal = new Portal ();
            var registration = new WebViewRegistration (parent);
            var waiter = new TestSupport.Waiter ();
            var completed = false;

            registration.show_page.begin (portal.url + "register", bearer, portal.url + "orbylis/register/complete", (obj, res) => {
                completed = registration.show_page.end (res);
                waiter.done ();
            });
            waiter.wait ();

            assert_true (completed);
            assert_cmpstr (portal.page_authorization, CompareOperator.EQ, bearer != null ? "Bearer page-token" : null);
            portal.stop ();
        }

        // closed by the user before finishing
        var portal = new Portal ();
        portal.page_completes = false;
        var registration = new WebViewRegistration (parent);
        var waiter = new TestSupport.Waiter ();
        var completed = true;

        registration.show_page.begin (portal.url + "register", "page-token", portal.url + "orbylis/register/complete", (obj, res) => {
            completed = registration.show_page.end (res);
            waiter.done ();
        });
        Timeout.add (100, () => {
            if (!portal.page_requested) {
                return Source.CONTINUE;
            }

            registration.dialog.close ();
            return Source.REMOVE;
        });
        waiter.wait ();

        assert_false (completed);
        portal.stop ();
        parent.destroy ();
        Log.set_always_fatal (fatal);
    }

    /* The first button with this label in any window */
    private Gtk.Button? button (Gtk.Widget widget, string label) {
        var candidate = widget as Gtk.Button;

        if (candidate != null && candidate.label == label && candidate.get_mapped ()) {
            return candidate;
        }

        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var found = button (child, label);

            if (found != null) {
                return found;
            }
        }

        return null;
    }

    /* Signs in, pressing the buttons with these labels as they appear */
    private bool sign_in (CloudBackupFlow flow, string[] presses) {
        var waiter = new TestSupport.Waiter ();
        var result = false;
        var next = 0;

        var press = Timeout.add (50, () => {
            if (next < presses.length) {
                foreach (var window in Gtk.Window.list_toplevels ()) {
                    var found = button (window, presses[next]);

                    if (found != null) {
                        next++;
                        found.clicked ();
                        break;
                    }
                }
            }

            return Source.CONTINUE;
        });

        flow.sign_in.begin ((obj, res) => {
            result = flow.sign_in.end (res);
            waiter.done ();
        });
        waiter.wait ();
        Source.remove (press);
        assert_cmpint (next, CompareOperator.EQ, presses.length);

        return result;
    }

    /* Opens Cloud Backup, pressing the button with this label when it appears */
    private void show (CloudBackupFlow flow, string press, string? then_press = null) {
        var waiter = new TestSupport.Waiter ();
        var pressed = false;
        var again = then_press == null;

        var source = Timeout.add (50, () => {
            foreach (var window in Gtk.Window.list_toplevels ()) {
                assert_null (button (window, "Not Now"));
                var found = !pressed ? button (window, press) : again ? null : button (window, then_press);

                if (found != null) {
                    again = again || pressed;
                    pressed = true;
                    found.clicked ();
                    break;
                }
            }

            return Source.CONTINUE;
        });

        flow.show.begin ((obj, res) => {
            flow.show.end (res);
            waiter.done ();
        });
        waiter.wait ();
        Source.remove (source);
        assert_true (pressed && again);
    }

    private void test_flow () {
        if (!can_show_web ()) {
            return;
        }

        // failed sign-ins are logged as warnings, and Broadway has no OpenGL for WebKit
        var fatal = Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
        var parent = new Gtk.Window ();
        parent.present ();

        var exchange = new Exchange ();
        exchange.portal.license (license_token ());

        var library = OneTimePadLibrary.get_default ();
        var settings = new MemoryCloudSettings ();
        var cloud = new CloudBackupService (Mauborgne.OpaqueFactory.create (), exchange.licenses);
        var items = new MemoryItemStore ();
        var sync = new CloudSyncService (cloud, library, settings, new MemorySyncPasswordStore (), items);
        var flow = new CloudBackupFlow.with_services (parent, library, settings, exchange.licenses, cloud, sync, items);
        flow.accounts = exchange.accounts;

        // Cloud Backup with no license and no account: straight to adding one, with no sign-in question first
        exchange.accounts.failure = new OrbylisSignInError.NO_ACCOUNT ("none");
        show (flow, "Online Accounts…", "Cancel");
        assert_cmpint (exchange.accounts.settings_opened, CompareOperator.EQ, 1);
        assert_cmpint (exchange.browser.opened, CompareOperator.EQ, 0);
        exchange.accounts.failure = null;
        exchange.accounts.settings_opened = 0;

        assert_true (sign_in (flow, {}));
        assert_cmpint (exchange.browser.opened, CompareOperator.EQ, 0);

        // busy, refused and broken: each says so
        exchange.portal.statuses = { 503 };
        exchange.portal.bodies = { "" };
        assert_false (sign_in (flow, { "Close" }));
        exchange.portal.statuses = { 400 };
        assert_false (sign_in (flow, { "Close" }));
        exchange.portal.statuses = { 403 };
        exchange.portal.bodies = { "{\"status\":\"license_required\",\"registerUrl\":\"%sregister\"}".printf (exchange.portal.url) };
        assert_false (sign_in (flow, { "Close" }));
        assert_true (exchange.portal.page_authorization.has_prefix ("Bearer token-"));

        // no license: signing up is offered, and the sign-in tried again once the page is closed
        flow.signup_url = exchange.portal.url + "signup";
        exchange.portal.exchanges = 0;
        exchange.portal.statuses = { 403, 403, 200 };
        exchange.portal.bodies = {
            exchange.portal.bodies[0], exchange.portal.bodies[0],
            "{\"status\":\"licensed\",\"licenseKey\":\"%s\",\"expiresIn\":600}".printf (license_token ())
        };

        var close_signup = Timeout.add (100, () => {
            foreach (var window in Gtk.Window.list_toplevels ()) {
                var page = window as WebPageDialog;

                if (page != null && page.start_url == flow.signup_url && page.get_mapped ()) {
                    page.close ();
                }
            }

            return Source.CONTINUE;
        });
        assert_true (sign_in (flow, { "Sign Up…" }));
        Source.remove (close_signup);

        // the account cannot be used: the Portal's own sign-in, which the fake closes
        exchange.accounts.failure = new OrbylisSignInError.USE_PORTAL ("refused");
        assert_false (sign_in (flow, {}));
        assert_cmpint (exchange.browser.opened, CompareOperator.EQ, 1);

        exchange.accounts.failure = new OrbylisSignInError.NO_ACCOUNT ("none");
        assert_false (sign_in (flow, { "Cancel" }));
        assert_cmpint (exchange.accounts.settings_opened, CompareOperator.EQ, 0);
        assert_false (sign_in (flow, { "Online Accounts…", "Cancel" }));
        assert_cmpint (exchange.accounts.settings_opened, CompareOperator.EQ, 1);
        // where nothing opens it, it says where to go
        exchange.accounts.settings_missing = true;
        assert_false (sign_in (flow, { "Online Accounts…", "Close", "Cancel" }));
        exchange.accounts.settings_missing = false;

        // once it is added, the sign-in carries on by itself
        exchange.portal.statuses = { 200 };
        exchange.portal.bodies = { "{\"status\":\"licensed\",\"licenseKey\":\"%s\",\"expiresIn\":600}".printf (license_token ()) };
        exchange.accounts.appears = true;
        assert_true (sign_in (flow, { "Online Accounts…" }));
        exchange.accounts.appears = false;

        // giving up on the wait
        exchange.accounts.failure = null;
        exchange.accounts.hold = true;
        assert_false (sign_in (flow, { "Cancel" }));
        assert_cmpint (exchange.browser.opened, CompareOperator.EQ, 1);

        assert_cmpstr (CloudBackupFlow.refusal_text ("Seats are full"), CompareOperator.EQ, "Seats are full");

        foreach (var state in new string[] { "registration_required", "license_required", "terms_required" }) {
            assert_cmpstr (CloudBackupFlow.refusal_text (state), CompareOperator.NE, state);
        }

        exchange.portal.stop ();
        parent.destroy ();
        Log.set_always_fatal (fatal);
    }
}
