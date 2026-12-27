/* The D-Bus API, called by a second client on the private test bus. */
namespace CredentialBusTests {

    private const string IFACE = "io.github.jhaygood86.mauborgne.Credentials1";
    private const string ERRORS = "io.github.jhaygood86.mauborgne.Credentials1.Error.";

    public void register () {
        Test.add_func ("/credentials/bus_generic", test_generic);
        Test.add_func ("/credentials/bus_remembered", test_remembered);
        Test.add_func ("/credentials/bus_passkeys", test_passkeys);
        Test.add_func ("/credentials/bus_passkey_service", test_passkey_service);
        Test.add_func ("/credentials/bus_cloud_offer", test_cloud_offer);
        Test.add_func ("/credentials/bus_cloud_calls", test_cloud_calls);
        Test.add_func ("/credentials/bus_locked", test_locked);
        Test.add_func ("/credentials/bus_refusals_and_limits", test_limits);
        Test.add_func ("/credentials/bus_polkit", test_polkit);
        Test.add_func ("/credentials/bus_app_services", test_app_services);
        Test.add_func ("/credentials/bus_host", test_host);
    }

    private class FakeTrust : Object, Trust {
        public bool remembers = false;
        public bool confirm = true;
        public bool unavailable = false;
        public int verified = 0;
        public Caller caller = new Caller ("org.example.Client", "Client");

        public bool can_remember {
            get { return remembers; }
        }

        public async Caller identify (DBusConnection session, string sender) throws Error {
            if (unavailable) {
                throw new CredentialError.UNAVAILABLE ("not set up");
            }

            return remembers ? caller : new Caller ("", "An app");
        }

        public async bool verify () throws Error {
            verified++;
            return confirm;
        }
    }

    private class FakePrompter : Object, Prompter {
        public Choice choice = Choice.ALLOW;
        public int account = 0;
        public string[] rights = {};
        public bool hold = false;
        public Gee.List<PromptRequest> seen = new Gee.ArrayList<PromptRequest> ();
        public bool cancelled = false;
        private SourceFunc? waiting = null;

        public async PromptReply ask (PromptRequest request) {
            seen.add (request);
            var answer = choice;

            if (hold) {
                waiting = ask.callback;
                var id = request.withdrawn.cancelled.connect (() => {
                    cancelled = true;
                    Idle.add (() => {
                        release ();
                        return false;
                    });
                });
                yield;
                request.withdrawn.disconnect (id);

                if (cancelled) {
                    answer = Choice.DENY;
                }
            }

            var reply = new PromptReply (answer, account);
            reply.rights = rights;

            return reply;
        }

        public void release () {
            if (waiting != null) {
                var resume = (owned) waiting;
                waiting = null;
                resume ();
            }
        }
    }

    private class FakeCloud : Object, CloudGate {
        public bool offer = true;
        public int declined = 0;
        public int set_ups = 0;
        public int refreshes = 0;
        public int pushes = 0;
        /** What restoring brings. */
        public CredentialStore? restore = null;

        public bool can_offer () {
            return offer;
        }

        public string state = "off";
        public Gee.Set<string> handled = new Gee.HashSet<string> ();
        /** What the person leaves it as. */
        public string after_set_up = "off";

        public string status () {
            return state;
        }

        public bool handled_by (string app_id) {
            return app_id in handled;
        }

        public void mark_handled (string app_id) {
            handled.add (app_id);
        }

        public void decline () {
            declined++;
            offer = false;
        }

        public async void set_up () {
            set_ups++;
            offer = false;
            state = after_set_up;

            try {
                if (restore != null) {
                    restore.save_password ("restored.example", "sam", "secret");
                }
            } catch (Error e) {
                error ("%s", e.message);
            }
        }

        public async void refresh () {
            refreshes++;
        }

        public void push () {
            pushes++;
        }
    }

    private Variant? call_sync (Setup setup, string method, Variant? parameters) {
        Variant? value = null;
        var waiter = new TestSupport.Waiter ();

        setup.client.call.begin (setup.server.unique_name, CredentialService.OBJECT_PATH, IFACE, method, parameters,
                                 null, DBusCallFlags.NONE, -1, null, (obj, res) => {
            try {
                value = setup.client.call.end (res);
            } catch (Error e) {
                Test.message ("%s: %s", method, e.message);
            }

            waiter.done ();
        });
        waiter.wait ();

        return value;
    }

    private void test_cloud_offer () {
        var setup = new Setup ();
        var cloud = new FakeCloud ();
        cloud.restore = setup.store;
        setup.service.cloud = cloud;
        setup.service.prompts_per_minute = 100;
        setup.trust.remembers = true;

        // a lookup that finds nothing offers to restore, and then answers from what came back
        var found = call_sync (setup, "Lookup", new Variant ("(s)", "restored.example"));
        assert_nonnull (found);
        assert_cmpint ((int) found.get_child_value (0).n_children (), CompareOperator.EQ, 1);
        assert_true (setup.prompter.seen[0].kind == PromptKind.CLOUD_LOOKUP);
        assert_true (setup.prompter.seen[1].kind == PromptKind.PASSWORD);
        assert_cmpint (cloud.set_ups, CompareOperator.EQ, 1);
        assert_cmpint (cloud.refreshes, CompareOperator.EQ, 1);

        // turned down, the save still happens and the offer is not made again
        cloud.offer = true;
        setup.prompter.seen.clear ();
        setup.prompter.choice = Choice.DENY;
        assert_null (call_sync (setup, "ListPasskeys", new Variant ("(s)", "https://new.example")));
        assert_true (setup.prompter.seen[0].kind == PromptKind.CLOUD_LOOKUP);
        assert_cmpint (cloud.declined, CompareOperator.EQ, 1);

        setup.prompter.seen.clear ();
        setup.prompter.choice = Choice.ALLOW;
        assert_nonnull (call_sync (setup, "Save", new Variant ("(sss)", "new.example", "sam", "secret")));
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, 1);
        assert_cmpint (cloud.pushes, CompareOperator.EQ, 1);

        // saving, and keeping in sync, offer it too
        cloud.offer = true;
        setup.prompter.seen.clear ();
        assert_nonnull (call_sync (setup, "Save", new Variant ("(sss)", "other.example", "sam", "secret")));
        assert_true (setup.prompter.seen[0].kind == PromptKind.CLOUD_SAVE);

        cloud.offer = true;
        setup.prompter.seen.clear ();
        setup.prompter.choice = Choice.ALWAYS;
        setup.prompter.rights = { Right.PASSWORDS_READ };
        string[] wanted = { Right.PASSWORDS_READ };
        assert_nonnull (call_sync (setup, "RequestAccess", new Variant.tuple ({ new Variant.strv (wanted) })));
        assert_true (setup.prompter.seen[0].kind == PromptKind.KEEP_IN_SYNC);
        assert_true (setup.prompter.seen[1].kind == PromptKind.CLOUD_SYNC);
        setup.done ();
    }

    private void test_cloud_calls () {
        var setup = new Setup ();
        setup.service.prompts_per_minute = 100;
        setup.trust.remembers = true;

        // no Cloud Backup at all
        var value = call_sync (setup, "GetCloudBackupStatus", null);
        assert_cmpstr (value.get_child_value (0).get_string (), CompareOperator.EQ, "unavailable");
        value = call_sync (setup, "SetUpCloudBackup", null);
        assert_cmpstr (value.get_child_value (0).get_string (), CompareOperator.EQ, "unavailable");

        var cloud = new FakeCloud ();
        setup.service.cloud = cloud;
        value = call_sync (setup, "GetCloudBackupStatus", null);
        assert_cmpstr (value.get_child_value (0).get_string (), CompareOperator.EQ, "off");
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, 0);

        // having asked, the app offers it itself
        assert_nonnull (call_sync (setup, "ListPasskeys", new Variant ("(s)", "https://none.example")));
        foreach (var request in setup.prompter.seen) {
            assert_true (request.kind != PromptKind.CLOUD_LOOKUP);
        }

        // left off three times, it cannot be opened again for a while
        for (int i = 0; i < 3; i++) {
            value = call_sync (setup, "SetUpCloudBackup", null);
            assert_cmpstr (value.get_child_value (0).get_string (), CompareOperator.EQ, "off");
        }

        assert_null (call_sync (setup, "SetUpCloudBackup", null));
        assert_cmpint (cloud.set_ups, CompareOperator.EQ, 3);
        setup.done ();

        // turned on, and then there is nothing more to open
        setup = new Setup ();
        cloud = new FakeCloud ();
        cloud.after_set_up = "on";
        setup.service.cloud = cloud;

        for (int i = 0; i < 2; i++) {
            value = call_sync (setup, "SetUpCloudBackup", null);
            assert_cmpstr (value.get_child_value (0).get_string (), CompareOperator.EQ, "on");
        }

        assert_cmpint (cloud.set_ups, CompareOperator.EQ, 1);
        setup.done ();
    }

    // it asks for whatever site a browser is on, so nothing kept for it may stand in for a question
    private void test_passkey_service () {
        var setup = new Setup ();
        setup.service.prompts_per_minute = 100;
        setup.trust.remembers = true;
        setup.trust.caller = new Caller (Caller.PASSKEY_SERVICE, "Passkeys");
        setup.access.grant (Caller.PASSKEY_SERVICE, "Passkeys", { Right.PASSKEYS });
        setup.prompter.choice = Choice.ALWAYS;

        // listing shows a choice and asks nothing, every use is asked about
        expect (call (setup, "ListPasskeys", new Variant ("(s)", "https://site.example")), "");
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, 0);
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, 0);

        expect (call (setup, "CreateCredential", passkey_args ("https://site.example", CREATION)), "");

        for (int i = 0; i < 2; i++) {
            expect (call (setup, "GetAssertion", passkey_args ("https://site.example", REQUEST)), "");
        }

        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, 3);
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, 3);

        foreach (var request in setup.prompter.seen) {
            assert_false (request.can_remember);

            foreach (var button in PromptButton.for_request (request)) {
                assert_true (button.choice != Choice.ALWAYS);
            }
        }

        expect (call (setup, "RequestAccess", new Variant.tuple ({ new Variant.strv ({ Right.PASSKEYS }) })), "NotSupported");
        setup.done ();
    }

    private void test_locked () {
        var setup = new Setup ();
        setup.service.prompts_per_minute = 100;
        var state = new MemoryVaultState ();
        state.sealed_before = true;
        Vault.set_default (new Vault (null, state));

        // locked is an error, never an empty answer
        string[] calls = { "Lookup", "ListAll", "Save" };
        Variant?[] arguments = { new Variant ("(s)", "example.com"), null,
                                 new Variant ("(sss)", "example.com", "sam", "secret") };

        for (int i = 0; i < calls.length; i++) {
            expect (call (setup, calls[i], arguments[i]), "Locked");
        }

        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, 0);
        Vault.set_default (null);
        setup.done ();
    }

    private class Setup : Object {
        public DBusConnection server;
        public DBusConnection client;
        public CredentialService service;
        public FakeTrust trust = new FakeTrust ();
        public FakePrompter prompter = new FakePrompter ();
        public MemoryItemStore items = new MemoryItemStore ();
        public CredentialStore store;
        public AccessList access;
        private uint registration;

        public Setup () {
            try {
                server = Bus.get_sync (BusType.SESSION);
                client = connect_client ();
                store = new CredentialStore (items);
                access = new AccessList (DirUtils.make_tmp ("mauborgne-bus-XXXXXX"));
                service = new CredentialService (store, trust, prompter, access);
                registration = service.register (server);
            } catch (Error e) {
                error ("%s", e.message);
            }
        }

        public void done () {
            server.unregister_object (registration);
        }
    }

    private DBusConnection connect_client () throws Error {
        return new DBusConnection.for_address_sync (
            Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
    }

    private class Result {
        public Variant? value = null;
        /** The error's name after the interface's prefix, or "". */
        public string error = "";
    }

    private async void call_async (Setup setup, DBusConnection from, string method, Variant? parameters, Result result) {
        try {
            result.value = yield from.call (setup.server.unique_name, CredentialService.OBJECT_PATH, IFACE, method,
                                            parameters, null, DBusCallFlags.NONE, -1);
        } catch (Error e) {
            var remote = DBusError.get_remote_error (e) ?? e.message;
            result.error = remote.replace (ERRORS, "");
        }
    }

    private Result call (Setup setup, string method, Variant? parameters = null) {
        var result = new Result ();
        var waiter = new TestSupport.Waiter ();
        call_async.begin (setup, setup.client, method, parameters, result, (obj, res) => waiter.done ());
        waiter.wait ();

        return result;
    }

    private void spin (uint milliseconds = 100) {
        var waiter = new TestSupport.Waiter ();
        Timeout.add (milliseconds, () => {
            waiter.done ();
            return Source.REMOVE;
        });
        waiter.wait ();
    }

    private void expect (Result result, string error) {
        assert_cmpstr (result.error, CompareOperator.EQ, error);
    }

    private Variant save_args (string site, string user, string password) {
        return new Variant ("(sss)", site, user, password);
    }

    private void test_generic () {
        var setup = new Setup ();
        setup.service.prompts_per_minute = 100;

        expect (call (setup, "Save", save_args ("example.com", "sam", "secret")), "");
        assert_cmpint (setup.prompter.seen[0].kind, CompareOperator.EQ, PromptKind.SAVE);
        assert_false (setup.prompter.seen[0].identified);
        assert_false (setup.prompter.seen[0].can_remember);
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, 1);

        // every request is confirmed, "always" or not
        setup.prompter.choice = Choice.ALWAYS;
        var found = call (setup, "Lookup", new Variant ("(s)", "https://login.example.com/a"));
        expect (found, "");
        assert_cmpint ((int) found.value.get_child_value (0).n_children (), CompareOperator.EQ, 1);
        assert_cmpstr (found.value.get_child_value (0).get_child_value (0).get_child_value (3).get_string (),
                       CompareOperator.EQ, "secret");
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, 2);
        assert_cmpint (setup.access.grants ().size, CompareOperator.EQ, 0);

        expect (call (setup, "RequestAccess", new Variant.tuple ({ new Variant.strv ({ Right.PASSKEYS }) })), "NotSupported");

        // a different password is shown as an update
        setup.prompter.choice = Choice.ALLOW;
        expect (call (setup, "Save", save_args ("example.com", "sam", "newer")), "");
        var update = setup.prompter.seen[setup.prompter.seen.size - 1];
        assert_cmpint (update.kind, CompareOperator.EQ, PromptKind.UPDATE);
        assert_cmpstr (update.old_password, CompareOperator.EQ, "secret");

        setup.prompter.choice = Choice.SAVE_NEW;
        expect (call (setup, "Save", save_args ("example.com", "sam", "third")), "");
        assert_cmpstr (setup.store.find ("example.com", "sam (2)").password, CompareOperator.EQ, "third");

        setup.prompter.choice = Choice.ALLOW;
        var all = call (setup, "ListAll");
        assert_cmpint ((int) all.value.get_child_value (0).n_children (), CompareOperator.EQ, 2);

        expect (call (setup, "Lookup", new Variant ("(s)", "nothing.example")), "NotFound");
        expect (call (setup, "Lookup", new Variant ("(s)", "not a site")), "Invalid");
        expect (call (setup, "Save", save_args ("example.com", "sam", "")), "Invalid");

        // the person can say no at either step
        setup.trust.confirm = false;
        expect (call (setup, "ListAll"), "Denied");
        setup.done ();
    }

    private void test_remembered () {
        var setup = new Setup ();
        setup.trust.remembers = true;
        setup.service.prompts_per_minute = 100;

        setup.prompter.choice = Choice.ALWAYS;
        expect (call (setup, "Save", save_args ("example.com", "sam", "secret")), "");
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, 1);
        assert_true (setup.access.allows ("org.example.Client", Right.PASSWORDS_SAVE));

        // kept: no more questions, but an update is still asked about
        var asked = setup.prompter.seen.size;
        expect (call (setup, "Save", save_args ("example.com", "kim", "other")), "");
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, asked);
        setup.prompter.choice = Choice.ALLOW;
        expect (call (setup, "Save", save_args ("example.com", "sam", "changed")), "");
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, asked + 1);

        // allowed once: the chosen account only
        setup.prompter.account = 1;
        var one = call (setup, "Lookup", new Variant ("(s)", "example.com"));
        assert_cmpint ((int) one.value.get_child_value (0).n_children (), CompareOperator.EQ, 1);
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, 1);

        // keeping in sync grants what was ticked, and then changes are sent to that app alone
        var changes = 0;
        var watching = setup.client.signal_subscribe (null, IFACE, "Changed", CredentialService.OBJECT_PATH, null,
            DBusSignalFlags.NONE, () => changes++);
        setup.prompter.choice = Choice.ALWAYS;
        setup.prompter.rights = { Right.PASSWORDS_READ };
        var rights = new Variant.tuple ({ new Variant.strv ({ Right.PASSWORDS_READ, Right.PASSKEYS, "nonsense" }) });
        var granted = call (setup, "RequestAccess", rights);
        expect (granted, "");
        assert_cmpint ((int) granted.value.get_child_value (0).n_children (), CompareOperator.EQ, 1);
        assert_false (setup.access.allows ("org.example.Client", Right.PASSKEYS));

        asked = setup.prompter.seen.size;
        expect (call (setup, "Lookup", new Variant ("(s)", "example.com")), "");
        expect (call (setup, "ListAll"), "");
        expect (call (setup, "RequestAccess", new Variant.tuple ({ new Variant.strv ({ Right.PASSWORDS_READ }) })), "");
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, asked);

        setup.service.notify_changed ();
        spin ();
        assert_cmpint (changes, CompareOperator.EQ, 1);
        setup.client.signal_unsubscribe (watching);

        expect (call (setup, "RequestAccess", new Variant.tuple ({ new Variant.strv ({ "nonsense" }) })), "Invalid");
        setup.prompter.choice = Choice.DENY;
        expect (call (setup, "RequestAccess", rights), "Denied");

        // removed in Connected Apps: asked again
        try {
            setup.access.revoke ("org.example.Client");
        } catch (Error e) {
            Test.fail ();
        }

        expect (call (setup, "ListAll"), "Denied");
        setup.done ();
    }

    private const string CREATION = """{"rp":{"id":"site.example"},"user":{"id":"aGFuZGxl","name":"sam"},"challenge":"YQ"}""";
    private const string REQUEST = """{"rpId":"site.example","challenge":"Yg"}""";

    private Variant passkey_args (string origin, string json, uint8[] hash = {}) {
        return new Variant ("(ss@ay)", origin, json,
                            Variant.new_from_data (new VariantType ("ay"), hash, true, hash));
    }

    private void test_passkeys () {
        var setup = new Setup ();
        setup.trust.remembers = true;
        setup.service.prompts_per_minute = 100;

        var created = call (setup, "CreateCredential", passkey_args ("https://site.example", CREATION));
        expect (created, "");
        assert_cmpint (setup.prompter.seen[0].kind, CompareOperator.EQ, PromptKind.PASSKEY_CREATE);
        assert_cmpstr (setup.prompter.seen[0].origin, CompareOperator.EQ, "https://site.example");
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, 1);

        // the private key never leaves
        var credential = setup.store.passkeys ("site.example")[0].credential;
        assert_false (created.value.get_child_value (0).get_string ().contains (credential.member_text ("key")));

        setup.prompter.choice = Choice.ALWAYS;
        var signed = call (setup, "GetAssertion", passkey_args ("https://site.example", REQUEST, new uint8[32]));
        expect (signed, "");
        assert_false (signed.value.get_child_value (0).get_string ().contains (credential.member_text ("key")));
        assert_true (setup.access.allows ("org.example.Client", Right.PASSKEYS));

        // kept permission: no question, the person still confirmed
        var asked = setup.prompter.seen.size;
        var verified = setup.trust.verified;
        expect (call (setup, "GetAssertion", passkey_args ("https://site.example", REQUEST)), "");
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, asked);
        assert_cmpint (setup.trust.verified, CompareOperator.EQ, verified + 1);

        var listed = call (setup, "ListPasskeys", new Variant ("(s)", "https://site.example"));
        assert_cmpint ((int) listed.value.get_child_value (0).n_children (), CompareOperator.EQ, 1);

        setup.trust.confirm = false;
        expect (call (setup, "GetAssertion", passkey_args ("https://site.example", REQUEST)), "Denied");

        expect (call (setup, "GetAssertion", passkey_args ("https://evil.example", REQUEST)), "Invalid");
        expect (call (setup, "GetAssertion", passkey_args ("https://site.example", REQUEST, new uint8[3])), "Invalid");
        expect (call (setup, "CreateCredential", passkey_args ("https://site.example", "{}")), "Invalid");
        expect (call (setup, "ListPasskeys", new Variant ("(s)", "junk")), "Invalid");
        expect (call (setup, "GetAssertion", passkey_args ("https://other.example", """{"challenge":"Yg"}""")), "NotFound");

        // a site that lists a credential already held gets no second one
        setup.trust.confirm = true;
        setup.prompter.choice = Choice.ALLOW;
        var excluding = CREATION.replace ("\"challenge\":\"YQ\"",
            "\"challenge\":\"YQ\",\"excludeCredentials\":[{\"id\":\"%s\"}]".printf (credential.member_text ("credentialId")));
        expect (call (setup, "CreateCredential", passkey_args ("https://site.example", excluding)), "Exists");
        setup.done ();

        var generic = new Setup ();
        expect (call (generic, "ListPasskeys", new Variant ("(s)", "https://site.example")), "");
        assert_cmpint (generic.trust.verified, CompareOperator.EQ, 1);
        generic.done ();
    }

    private void test_limits () {
        var setup = new Setup ();
        setup.trust.unavailable = true;
        expect (call (setup, "ListAll"), "Unavailable");
        setup.trust.unavailable = false;

        // three refusals and the caller is left to wait
        setup.prompter.choice = Choice.DENY;

        for (int i = 0; i < 3; i++) {
            expect (call (setup, "ListAll"), "Denied");
        }

        expect (call (setup, "ListAll"), "Busy");
        assert_cmpint (setup.prompter.seen.size, CompareOperator.EQ, 3);
        setup.done ();

        // only so many dialogs a minute, whatever was answered
        var chatty = new Setup ();
        chatty.service.prompts_per_minute = 2;
        expect (call (chatty, "ListAll"), "");
        expect (call (chatty, "ListAll"), "");
        expect (call (chatty, "ListAll"), "Busy");
        chatty.done ();

        // one dialog at a time, and only so many waiting
        var queued = new Setup ();
        queued.prompter.hold = true;
        var results = new Result[6];
        var finished = 0;
        var all = new TestSupport.Waiter ();

        for (int i = 0; i < results.length; i++) {
            results[i] = new Result ();
            call_async.begin (queued, queued.client, "ListAll", null, results[i], (obj, res) => {
                if (++finished == results.length) {
                    all.done ();
                }
            });
        }

        spin (300);
        assert_cmpint (queued.prompter.seen.size, CompareOperator.EQ, 1);
        var release = Timeout.add (50, () => {
            queued.prompter.release ();
            return Source.CONTINUE;
        });
        all.wait ();
        Source.remove (release);

        var allowed = 0;
        var busy = 0;

        foreach (var result in results) {
            allowed += result.error == "" ? 1 : 0;
            busy += result.error == "Busy" ? 1 : 0;
        }

        assert_cmpint (allowed, CompareOperator.EQ, 5);
        assert_cmpint (busy, CompareOperator.EQ, 1);
        queued.done ();

        // the dialog closes when the app that asked goes away
        var leaving = new Setup ();
        leaving.prompter.hold = true;

        try {
            var other = connect_client ();
            var result = new Result ();
            call_async.begin (leaving, other, "ListAll", null, result);
            spin (300);
            other.close_sync ();
            spin (300);
            assert_true (leaving.prompter.cancelled);
        } catch (Error e) {
            Test.fail ();
        }

        leaving.done ();
    }

    private void test_polkit () {
        var polkit = new MockPolkit.Authority ();
        var trust = new PolkitTrust ();
        assert_false (trust.can_remember);

        try {
            var session = Bus.get_sync (BusType.SESSION);
            var waiter = new TestSupport.Waiter ();
            run_polkit.begin (trust, session, polkit, (obj, res) => waiter.done ());
            waiter.wait ();
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }

        polkit.stop ();
    }

    private async void run_polkit (PolkitTrust trust, DBusConnection session, MockPolkit.Authority polkit) {
        try {
            // nothing on the bus yet
            try {
                yield trust.identify (session, ":1.1");
                Test.fail ();
            } catch (CredentialError.UNAVAILABLE e) {
                // expected
            }

            yield polkit.start ();

            try {
                yield trust.identify (session, ":1.1");
                Test.fail ();
            } catch (CredentialError.UNAVAILABLE e) {
                assert_true (e.message.contains ("policy"));
            }

            polkit.registered = true;
            var caller = yield trust.identify (session, ":1.1");
            assert_false (caller.identified);
            assert_true (yield trust.verify ());
            assert_cmpstr (polkit.checked_action, CompareOperator.EQ, PolkitTrust.ACTION);
            assert_cmpint ((int) polkit.checked_flags, CompareOperator.EQ, 1);
            polkit.allow = false;
            assert_false (yield trust.verify ());
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_app_services () {
        var mock = new MockAppServices.Service ();
        var waiter = new TestSupport.Waiter ();
        run_app_services.begin (mock, (obj, res) => waiter.done ());
        waiter.wait ();
        mock.stop ();
    }

    private async void run_app_services (MockAppServices.Service mock) {
        try {
            var session = yield Bus.get (BusType.SESSION);
            var client = connect_client ();
            var trust = new AppServicesTrust ();
            assert_true (trust.can_remember);

            try {
                yield trust.identify (session, client.unique_name);
                Test.fail ();
            } catch (CredentialError.UNAVAILABLE e) {
                // no service yet
            }

            yield mock.start ();
            var caller = yield trust.identify (session, client.unique_name);
            mock.answer = Caller.PASSKEY_SERVICE;
            var service = yield trust.identify (session, client.unique_name);
            assert_true (service.acts_for_others);
            assert_cmpstr (service.name, CompareOperator.EQ, "This computer's passkey service");
            mock.answer = caller.id;
            assert_cmpstr (caller.id, CompareOperator.EQ, "org.example.Client");
            assert_cmpstr (caller.name, CompareOperator.EQ, "Client");
            // it was handed the process that is asking
            assert_cmpint (mock.pid, CompareOperator.EQ, (int) Posix.getpid ());
            assert_true (yield trust.verify ());

            mock.answer = "";

            try {
                yield trust.identify (session, client.unique_name);
                Test.fail ();
            } catch (CredentialError.DENIED e) {
                // an app it cannot name is refused
            }

            mock.refuse = true;

            try {
                yield trust.verify ();
                Test.fail ();
            } catch (CredentialError.UNAVAILABLE e) {
                // the capability is off: the API says what to allow
                assert_true (e.message.contains ("on its page in Software"));
            }
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_host () {
        try {
            var session = Bus.get_sync (BusType.SESSION);
            var app = new GLib.Application ("io.github.jhaygood86.mauborgne", ApplicationFlags.NON_UNIQUE);
            var items = new MemoryItemStore ();
            var trust = new FakeTrust ();
            var host = new CredentialHost (app, session, new FakePrompter (), items, trust);
            spin ();

            var client = connect_client ();
            var asked = AtomicInt.get (ref MockSecrets.PortalBackground.requests);

            // two calls, one request to run in the background, and none to start at sign-in
            for (int i = 0; i < 2; i++) {
                var result = new Result ();
                var waiter = new TestSupport.Waiter ();
                call_name.begin (client, result, (obj, res) => waiter.done ());
                waiter.wait ();
                expect (result, "");
                spin ();
            }

            assert_cmpint (AtomicInt.get (ref MockSecrets.PortalBackground.requests), CompareOperator.EQ, asked + 1);
            assert_true (MockSecrets.PortalBackground.autostart_refused);

            var store = new CredentialStore (items);
            var settings = new Settings ("io.github.jhaygood86.mauborgne");
            settings.set_boolean ("cloud-sync-enabled", true);
            store.save_password ("example.com", "sam", "secret");
            assert_true (settings.get_boolean ("cloud-sync-dirty"));
            items.apply (new ItemSnapshot ());
            settings.reset ("cloud-sync-enabled");
            settings.reset ("cloud-sync-dirty");

            host.close ();
            host.close ();
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private async void call_name (DBusConnection client, Result result) {
        try {
            result.value = yield client.call (CredentialService.BUS_NAME, CredentialService.OBJECT_PATH, IFACE,
                                              "ListAll", null, null, DBusCallFlags.NONE, -1);
        } catch (Error e) {
            result.error = e.message;
        }
    }
}
