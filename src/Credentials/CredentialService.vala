/*
 * The D-Bus API other apps use (data/io.github.jhaygood86.mauborgne.Credentials1.xml). Secrets travel
 * only in the reply to an approved caller: never in signals and never in logs. Passkey private keys are
 * never handed out.
 */
public struct Login {
    public string id;
    public string site;
    public string username;
    public string password;
}

public struct PasskeyInfo {
    public string credential_id;
    public string rp_id;
    public string username;
}

[DBus (name = "io.github.jhaygood86.mauborgne.Credentials1")]
public class CredentialService : Object {

    public const string BUS_NAME = "io.github.jhaygood86.mauborgne.Credentials";
    public const string OBJECT_PATH = "/io/github/jhaygood86/mauborgne/Credentials";
    private const string INTERFACE = "io.github.jhaygood86.mauborgne.Credentials1";

    private const int QUEUE_LIMIT = 4;
    private const int REFUSALS_BEFORE_PAUSE = 3;
    private const int64 PAUSE_US = 5 * 60 * TimeSpan.SECOND;

    /** Dialogs one app may bring up in a minute. */
    [DBus (visible = false)]
    public int prompts_per_minute { get; set; default = 6; }

    private CredentialStore store;
    private Trust trust;
    private Prompter prompter;
    private AccessList access;
    private DBusConnection? connection = null;

    /** Null where there is no Cloud Backup to offer. */
    [DBus (visible = false)]
    public CloudGate? cloud { get; set; }
    private bool offering = false;
    /** Connections of unidentified apps that handle the offer themselves. */
    private Gee.Set<string> handlers = new Gee.HashSet<string> ();

    private bool prompting = false;
    private Gee.LinkedList<Waiting> queue = new Gee.LinkedList<Waiting> ();
    private Gee.Map<string, Gee.ArrayList<int64?>> asked = new Gee.HashMap<string, Gee.ArrayList<int64?>> ();
    private Gee.Map<string, Gee.ArrayList<int64?>> refused = new Gee.HashMap<string, Gee.ArrayList<int64?>> ();
    /** Connections that were given logins, to be told when they change. */
    private Gee.Set<string> listeners = new Gee.HashSet<string> ();

    private class Waiting {
        public SourceFunc resume;

        public Waiting (owned SourceFunc resume) {
            this.resume = (owned) resume;
        }
    }

    /** Emitted around each request, so the app stays running while one is open. */
    [DBus (visible = false)]
    public signal void started ();
    [DBus (visible = false)]
    public signal void finished ();

    public CredentialService (CredentialStore store, Trust trust, Prompter prompter, AccessList access) {
        this.store = store;
        this.trust = trust;
        this.prompter = prompter;
        this.access = access;
    }

    [DBus (visible = false)]
    public uint register (DBusConnection connection) throws IOError {
        this.connection = connection;

        return connection.register_object (OBJECT_PATH, this);
    }

    /** Tells the apps that were given logins that some changed. Names items only. */
    [DBus (visible = false)]
    public void notify_changed () {
        if (connection == null || Vault.get_default ().locked) {
            return;
        }

        try {
            var keys = new VariantBuilder (new VariantType ("as"));

            foreach (var entry in store.passwords ()) {
                keys.add ("s", entry.key);
            }

            var parameters = new Variant ("(as)", keys);

            foreach (var listener in listeners) {
                connection.emit_signal (listener, OBJECT_PATH, INTERFACE, "Changed", parameters);
            }
        } catch (Error e) {
            warning ("Could not tell apps about a change: %s", e.message);
        }
    }

    // ---- passwords -------------------------------------------------------------------------

    public async Login[] lookup (string site, BusName sender) throws Error {
        started ();

        try {
            var host = RelyingParty.host_of (site);

            if (host == null) {
                throw new CredentialError.INVALID ("Not a site");
            }

            var caller = yield trust.identify (connection, sender);
            yield open_vault (caller);
            yield refresh ();
            var found = store.lookup (host);

            if (found.size == 0) {
                yield offer_cloud (caller, sender, PromptKind.CLOUD_LOOKUP);
                found = store.lookup (host);
            }

            if (granted (caller, Right.PASSWORDS_READ)) {
                access.record (caller.name, "lookup", host, true);
                listeners.add (sender);
                return logins (found);
            }

            if (found.size == 0) {
                // nothing to approve, and saying so costs a prompt so that it cannot be probed for free
                count_prompt (caller);
                throw new CredentialError.NOT_FOUND ("Nothing is saved for that site");
            }

            var request = request_for (PromptKind.PASSWORD, caller);
            request.site = host;

            request.accounts = usernames (found);

            var reply = yield approve (caller, sender, request, "lookup", Right.PASSWORDS_READ, false);

            if (reply.choice == Choice.ALWAYS) {
                listeners.add (sender);
                return logins (found);
            }

            var chosen = new Gee.ArrayList<PasswordEntry> ();
            chosen.add (found[reply.account.clamp (0, found.size - 1)]);

            return logins (chosen);
        } finally {
            finished ();
        }
    }

    public async Login[] list_all (BusName sender) throws Error {
        started ();

        try {
            var caller = yield trust.identify (connection, sender);
            yield open_vault (caller);

            yield refresh ();

            if (!granted (caller, Right.PASSWORDS_READ)) {
                yield approve (caller, sender, request_for (PromptKind.PASSWORD, caller), "list",
                               Right.PASSWORDS_READ, false);
            } else {
                access.record (caller.name, "list", "", true);
            }

            if (trust.can_remember) {
                listeners.add (sender);
            }

            if (store.passwords ().size == 0) {
                yield offer_cloud (caller, sender, PromptKind.CLOUD_LOOKUP);
            }

            return logins (store.passwords ());
        } finally {
            finished ();
        }
    }

    public async string save (string site, string username, string password, BusName sender) throws Error {
        started ();

        try {
            var host = RelyingParty.host_of (site);

            if (host == null || password == "") {
                throw new CredentialError.INVALID ("A site and a password are needed");
            }

            var caller = yield trust.identify (connection, sender);
            yield open_vault (caller);
            yield refresh ();
            // before looking for what it would replace: restoring may bring that
            yield offer_cloud (caller, sender, PromptKind.CLOUD_SAVE);
            var existing = store.find (host, username);
            var replaces = existing != null && existing.password != password;

            // an update is always asked about, whatever was allowed before
            if (granted (caller, Right.PASSWORDS_SAVE) && !replaces) {
                access.record (caller.name, "save", host, true);
                return saved (host, username, password);
            }

            var request = request_for (replaces ? PromptKind.UPDATE : PromptKind.SAVE, caller);
            request.site = host;
            request.username = username;
            request.new_password = password;
            request.old_password = replaces ? existing.password : "";
            var reply = yield approve (caller, sender, request, "save", Right.PASSWORDS_SAVE, false);

            if (reply.choice == Choice.SAVE_NEW) {
                var other = 2;

                while (store.find (host, "%s (%d)".printf (username, other)) != null) {
                    other++;
                }

                return saved (host, "%s (%d)".printf (username, other), password);
            }

            return saved (host, username, password);
        } finally {
            finished ();
        }
    }

    public async string[] request_access (string[] rights, BusName sender) throws Error {
        started ();

        try {
            if (!trust.can_remember) {
                throw new CredentialError.NOT_SUPPORTED ("This computer cannot tell apps apart, so every request is asked about");
            }

            var caller = yield trust.identify (connection, sender);

            if (caller.acts_for_others) {
                throw new CredentialError.NOT_SUPPORTED ("Every request from this service is asked about");
            }

            string[] wanted = {};
            var new_ones = false;

            foreach (var right in Right.ALL) {
                if (right in rights) {
                    wanted += right;
                    new_ones = new_ones || !access.allows (caller.id, right);
                }
            }

            if (wanted.length == 0) {
                throw new CredentialError.INVALID ("No known right was asked for");
            }

            if (!new_ones) {
                // asked again after a restart of either side: to be told of changes again
                listeners.add (sender);
                yield offer_cloud (caller, sender, PromptKind.CLOUD_SYNC);
                yield refresh ();
                return wanted;
            }

            var request = request_for (PromptKind.KEEP_IN_SYNC, caller);
            request.rights = wanted;
            var reply = yield ask (caller, sender, request);
            string[] given = {};

            foreach (var right in wanted) {
                if (right in reply.rights) {
                    given += right;
                }
            }

            if (reply.choice != Choice.ALWAYS || given.length == 0 || !(yield trust.verify ())) {
                refuse (caller, "keep in sync", "");
            }

            access.grant (caller.id, caller.name, given);
            access.record (caller.name, "keep in sync", "", true);
            listeners.add (sender);
            yield offer_cloud (caller, sender, PromptKind.CLOUD_SYNC);
            yield refresh ();

            return given;
        } finally {
            finished ();
        }
    }

    // ---- passkeys --------------------------------------------------------------------------

    public async PasskeyInfo[] list_passkeys (string origin, BusName sender) throws Error {
        started ();

        try {
            var rp_id = RelyingParty.for_origin (origin, null);

            if (rp_id == null) {
                throw new CredentialError.INVALID ("Not an origin");
            }

            var caller = yield trust.identify (connection, sender);
            yield open_vault (caller);
            yield refresh ();
            var found = store.passkeys (rp_id);

            if (found.size == 0) {
                yield offer_cloud (caller, sender, PromptKind.CLOUD_LOOKUP);
                found = store.passkeys (rp_id);
            }

            // the passkey service lists only to show a choice: the person is asked when one is used
            if (caller.acts_for_others) {
                count_prompt (caller);
                access.record (caller.name, "list passkeys", rp_id, true);
            } else if (!granted (caller, Right.PASSKEYS)) {
                var request = request_for (PromptKind.PASSKEY_SIGN_IN, caller);
                request.site = rp_id;
                request.origin = origin;

                request.accounts = usernames (found);

                yield approve (caller, sender, request, "list passkeys", Right.PASSKEYS, true);
            }

            PasskeyInfo[] result = {};

            foreach (var entry in found) {
                result += PasskeyInfo () { credential_id = entry.credential_id, rp_id = rp_id, username = entry.username };
            }

            return result;
        } finally {
            finished ();
        }
    }

    public async string get_assertion (string origin, string request_json, uint8[] client_data_hash, BusName sender)
    throws Error {
        started ();

        try {
            var parsed = passkey_request (origin, request_json);
            var hash = client_hash (client_data_hash);
            var caller = yield trust.identify (connection, sender);
            yield open_vault (caller);
            yield refresh ();
            var usable = usable_passkeys (parsed);

            if (usable.size == 0) {
                yield offer_cloud (caller, sender, PromptKind.CLOUD_LOOKUP);
                usable = usable_passkeys (parsed);
            }

            if (usable.size == 0) {
                count_prompt (caller);
                throw new CredentialError.NOT_FOUND ("There is no passkey for that site");
            }

            var chosen = 0;

            if (granted (caller, Right.PASSKEYS) && usable.size == 1) {
                // no question to ask, but the person is still confirmed for every use
                yield confirm (caller, "sign in", parsed.rp_id);
            } else {
                var request = request_for (PromptKind.PASSKEY_SIGN_IN, caller);
                request.site = parsed.rp_id;
                request.origin = origin;

                request.accounts = usernames (usable);

                var reply = yield approve (caller, sender, request, "sign in", Right.PASSKEYS, true);
                chosen = reply.account.clamp (0, usable.size - 1);
            }

            access.record (caller.name, "sign in", parsed.rp_id, true);

            return Passkeys.assertion (parsed, usable[chosen].credential, hash, true);
        } finally {
            finished ();
        }
    }

    public async string create_credential (string origin, string request_json, uint8[] client_data_hash, BusName sender)
    throws Error {
        started ();

        try {
            Passkeys.Creation creation;

            try {
                creation = new Passkeys.Creation (origin, request_json);
            } catch (PasskeyError e) {
                throw new CredentialError.INVALID ("%s", e.message);
            }

            var hash = client_hash (client_data_hash);
            var caller = yield trust.identify (connection, sender);
            yield open_vault (caller);
            var excluded = creation.excluded ();

            var request = request_for (PromptKind.PASSKEY_CREATE, caller);
            request.site = creation.rp_id;
            request.origin = origin;
            request.username = creation.username;

            // a new passkey can replace one, so it is always shown
            yield approve (caller, sender, request, "create passkey", Right.PASSKEYS, true);
            // before the check below: restoring may bring this account's passkey
            yield refresh ();
            yield offer_cloud (caller, sender, PromptKind.CLOUD_SAVE);

            foreach (var entry in store.passkeys (creation.rp_id)) {
                if (entry.credential_id in excluded) {
                    throw new CredentialError.EXISTS ("A passkey for this account is already saved");
                }
            }

            var created = Passkeys.create (creation, hash, true);
            store.add_passkey (created.credential, creation.rp_name);
            push ();
            access.record (caller.name, "create passkey", creation.rp_id, true);

            return created.response;
        } finally {
            finished ();
        }
    }

    // ---- cloud backup ----------------------------------------------------------------------

    /** "on", "off" or "unavailable". Never shows anything. The app offers Cloud Backup itself from then on. */
    public async string get_cloud_backup_status (BusName sender) throws Error {
        started ();

        try {
            handles_offer (yield trust.identify (connection, sender), sender);

            return cloud != null ? cloud.status () : "unavailable";
        } finally {
            finished ();
        }
    }

    /**
     * For an app whose user already chose Cloud Backup: opens it, whatever was answered to Mauborgne's own offer,
     * and returns the status once they are done.
     */
    public async string set_up_cloud_backup (BusName sender) throws Error {
        started ();

        try {
            var caller = yield trust.identify (connection, sender);
            handles_offer (caller, sender);

            if (cloud == null || cloud.status () != "off") {
                return cloud != null ? cloud.status () : "unavailable";
            }

            if (offering) {
                throw new CredentialError.BUSY ("Cloud Backup is already open");
            }

            count_prompt (caller);
            offering = true;

            try {
                yield cloud.set_up ();
            } finally {
                offering = false;
            }

            var status = cloud.status ();

            // closed without turning it on: as good as a no, so that it cannot be opened over and over
            if (status != "on") {
                times (refused, caller).add (get_monotonic_time ());
            }

            return status;
        } finally {
            finished ();
        }
    }

    private void handles_offer (Caller caller, string sender) {
        if (!caller.identified) {
            handlers.add (sender);
        } else if (cloud != null) {
            cloud.mark_handled (caller.id);
        }
    }

    /**
     * On a computer where Cloud Backup was never set up, asks once whether to set it up now. The request goes on
     * either way, with whatever is on this computer.
     */
    private async void offer_cloud (Caller caller, string sender, PromptKind kind) throws Error {
        if (cloud == null || offering || !cloud.can_offer () || sender in handlers
            || (caller.identified && cloud.handled_by (caller.id))) {
            return;
        }

        offering = true;

        try {
            var reply = yield ask (caller, sender, request_for (kind, caller));

            if (reply.choice == Choice.DENY) {
                cloud.decline ();
            } else {
                yield cloud.set_up ();
            }
        } catch (CredentialError.BUSY e) {
            debug ("Not offering Cloud Backup now: %s", e.message);
        } finally {
            offering = false;
        }
    }

    private async void refresh () {
        if (cloud != null) {
            yield cloud.refresh ();
        }
    }

    private void push () {
        if (cloud != null) {
            cloud.push ();
        }
    }

    private Gee.ArrayList<PasskeyEntry> usable_passkeys (Passkeys.Request parsed) throws Error {
        var usable = new Gee.ArrayList<PasskeyEntry> ();

        foreach (var entry in store.passkeys (parsed.rp_id)) {
            if (parsed.allows (entry.credential_id)) {
                usable.add (entry);
            }
        }

        return usable;
    }

    /* A locked vault asks the person here, as part of the request. */
    private async void open_vault (Caller caller) throws Error {
        var vault = Vault.get_default ();

        if (!vault.wants_unlock) {
            return;
        }

        count_prompt (caller);

        if (!(yield vault.unlock ())) {
            times (refused, caller).add (get_monotonic_time ());
            throw new CredentialError.LOCKED ("Mauborgne is locked");
        }
    }

    // ---- approval --------------------------------------------------------------------------

    private static Passkeys.Request passkey_request (string origin, string json) throws CredentialError {
        try {
            return new Passkeys.Request (origin, json);
        } catch (PasskeyError e) {
            throw new CredentialError.INVALID ("%s", e.message);
        }
    }

    private static uint8[]? client_hash (uint8[] hash) throws CredentialError {
        if (hash.length != 0 && hash.length != 32) {
            throw new CredentialError.INVALID ("A client data hash is 32 bytes");
        }

        return hash.length == 0 ? null : hash;
    }

    private static string[] usernames (Gee.List<Object> entries) {
        string[] names = {};

        foreach (var entry in entries) {
            var login = entry as PasswordEntry;
            names += login != null ? login.username : ((PasskeyEntry) entry).username;
        }

        return names;
    }

    private static Login[] logins (Gee.List<PasswordEntry> entries) {
        Login[] result = {};

        foreach (var entry in entries) {
            result += Login () { id = entry.key, site = entry.site, username = entry.username, password = entry.password };
        }

        return result;
    }

    private string saved (string host, string username, string password) throws Error {
        var key = store.save_password (host, username, password);
        notify_changed ();
        push ();

        return key;
    }

    private bool granted (Caller caller, string right) {
        return trust.can_remember && caller.identified && !caller.acts_for_others && access.allows (caller.id, right);
    }

    private PromptRequest request_for (PromptKind kind, Caller caller) {
        var request = new PromptRequest (kind);
        request.requester = caller.name;
        request.requester_id = caller.id;
        request.identified = caller.identified;
        request.can_remember = trust.can_remember && caller.identified && !caller.acts_for_others;

        return request;
    }

    /**
     * Asks, then confirms the person when this computer cannot tell apps apart, when a passkey is used,
     * or when a permission is to be kept. Returns only if allowed.
     */
    private async PromptReply approve (Caller caller, string sender, PromptRequest request, string what,
                                       string right, bool passkey) throws Error {
        var reply = yield ask (caller, sender, request);

        if (reply.choice == Choice.DENY) {
            refuse (caller, what, request.site);
        }

        var keep = reply.choice == Choice.ALWAYS && request.can_remember;

        if (!trust.can_remember || passkey || keep) {
            yield confirm (caller, what, request.site);
        }

        if (keep) {
            access.grant (caller.id, caller.name, { right });
        }

        access.record (caller.name, what, request.site, true);

        return reply;
    }

    private async void confirm (Caller caller, string what, string site) throws Error {
        if (!(yield trust.verify ())) {
            refuse (caller, what, site);
        }
    }

    [NoReturn]
    private void refuse (Caller caller, string what, string site) throws CredentialError {
        times (refused, caller).add (get_monotonic_time ());
        access.record (caller.name, what, site, false);

        throw new CredentialError.DENIED ("The request was not allowed");
    }

    private Gee.ArrayList<int64?> times (Gee.Map<string, Gee.ArrayList<int64?>> map, Caller caller) {
        if (!map.has_key (caller.id)) {
            map[caller.id] = new Gee.ArrayList<int64?> ();
        }

        return map[caller.id];
    }

    private static void forget_before (Gee.ArrayList<int64?> list, int64 cutoff) {
        while (list.size > 0 && list[0] < cutoff) {
            list.remove_at (0);
        }
    }

    /** Throws BUSY for a caller that asks too often or was just refused repeatedly. */
    private void count_prompt (Caller caller) throws CredentialError {
        var now = get_monotonic_time ();
        var prompts = times (asked, caller);
        var refusals = times (refused, caller);
        forget_before (prompts, now - TimeSpan.MINUTE);
        forget_before (refusals, now - PAUSE_US);

        if (prompts.size >= prompts_per_minute || refusals.size >= REFUSALS_BEFORE_PAUSE) {
            throw new CredentialError.BUSY ("Too many requests. Try again later.");
        }

        prompts.add (now);
    }

    /** One dialog at a time. The dialog closes if the caller goes away. */
    private async PromptReply ask (Caller caller, string sender, PromptRequest request) throws Error {
        count_prompt (caller);

        var gone = request.withdrawn;
        var watch = Bus.watch_name_on_connection (connection, sender, BusNameWatcherFlags.NONE, null,
                                                  () => gone.cancel ());

        try {
            if (prompting) {
                if (queue.size >= QUEUE_LIMIT) {
                    throw new CredentialError.BUSY ("Too many requests are waiting");
                }

                queue.offer (new Waiting (ask.callback));
                yield;
            }

            prompting = true;

            if (gone.is_cancelled ()) {
                next ();
                throw new CredentialError.DENIED ("The app went away");
            }

            var reply = yield prompter.ask (request);
            next ();

            if (gone.is_cancelled ()) {
                throw new CredentialError.DENIED ("The app went away");
            }

            return reply;
        } finally {
            Bus.unwatch_name (watch);
        }
    }

    private void next () {
        var waiting = queue.poll ();

        if (waiting == null) {
            prompting = false;
        } else {
            Idle.add ((owned) waiting.resume);
        }
    }
}
