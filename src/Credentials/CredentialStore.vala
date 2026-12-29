/**
 * Passwords (CXF "basic-auth" credentials) and passkeys in the items store, for the D-Bus API. This is
 * the one place Linux creates or changes items, so it stamps real modification times.
 */
public class PasswordEntry : Object {
    public string key { get; construct; }
    public string site { get; construct; }
    public string username { get; construct; }
    public string password { get; construct; }
    /** The item's name, or the site where it has none. */
    public string title { get; set; default = ""; }
    /** Which of the item's passwords this is. */
    public int position { get; set; }

    public PasswordEntry (string key, string site, string username, string password) {
        Object (key: key, site: site, username: username, password: password);
    }
}

public class PasskeyEntry : Object {
    public string key { get; construct; }
    public string credential_id { get; construct; }
    public string rp_id { get; construct; }
    public string username { get; construct; }
    public JsonValue credential { get; construct; }

    public string display_name {
        owned get { return credential.member_text ("userDisplayName") ?? ""; }
    }

    public PasskeyEntry (string key, string credential_id, string rp_id, string username, JsonValue credential) {
        Object (key: key, credential_id: credential_id, rp_id: rp_id, username: username, credential: credential);
    }
}

/** What an import did. */
public struct ImportSummary {
    public int added;
    /** Already saved with the same password. */
    public int unchanged;
    /** Saved with another password, which was left as it is. */
    public int different;
}

public class CredentialStore : Object {

    private const string PASSWORD_TYPE = "basic-auth";
    private const string PASSKEY_TYPE = "passkey";
    private const string HISTORY_EXTENSION = "mauborgne.app/history";
    private const int HISTORY_LIMIT = 10;

    public ItemStore store { get; construct; }

    public CredentialStore (ItemStore store) {
        Object (store: store);
    }

    private static JsonValue[] credentials (JsonValue item, string type) {
        JsonValue[] found = {};
        var list = item.get ("credentials");

        if (list != null && list.kind == JsonValue.Kind.ARRAY) {
            foreach (var credential in list.elements) {
                if (credential.kind == JsonValue.Kind.OBJECT && credential.member_text ("type") == type) {
                    found += credential;
                }
            }
        }

        return found;
    }

    private static string field (JsonValue credential, string name) {
        var value = credential.get (name);

        return (value != null && value.kind == JsonValue.Kind.OBJECT ? value.member_text ("value") : null) ?? "";
    }

    private static string[] hosts (JsonValue item) {
        string[] found = {};
        var scope = item.get ("scope");
        var urls = scope != null && scope.kind == JsonValue.Kind.OBJECT ? scope.get ("urls") : null;

        if (urls != null && urls.kind == JsonValue.Kind.ARRAY) {
            foreach (var url in urls.elements) {
                var host = url.text () != null ? RelyingParty.host_of (url.text ()) : null;

                if (host != null) {
                    found += host;
                }
            }
        }

        return found;
    }

    public Gee.List<PasswordEntry> passwords () throws Error {
        var result = new Gee.ArrayList<PasswordEntry> ();

        var snapshot = store.load ();

        foreach (var stored in snapshot.items) {
            var sites = hosts (stored.item);
            var site = sites.length > 0 ? sites[0] : stored.item.member_text ("title") ?? "";

            var position = 0;

            foreach (var credential in credentials (stored.item, PASSWORD_TYPE)) {
                var entry = new PasswordEntry (stored.key, site, field (credential, "username"),
                                               field (credential, "password"));
                var title = stored.item.member_text ("title") ?? "";
                entry.title = title != "" ? title : site;
                entry.position = position++;
                result.add (entry);
            }
        }

        return result;
    }

    /** Passwords offered on `host`. An item with no address of its own is never offered. */
    public Gee.List<PasswordEntry> lookup (string host) throws Error {
        var result = new Gee.ArrayList<PasswordEntry> ();

        var snapshot = store.load ();

        foreach (var stored in snapshot.items) {
            string? match = null;

            foreach (var site in hosts (stored.item)) {
                if (match == null && RelyingParty.covers (site, host)) {
                    match = site;
                }
            }

            if (match == null) {
                continue;
            }

            foreach (var credential in credentials (stored.item, PASSWORD_TYPE)) {
                result.add (new PasswordEntry (stored.key, match, field (credential, "username"),
                                               field (credential, "password")));
            }
        }

        return result;
    }

    /** The login already saved for exactly this site and user name. */
    public PasswordEntry? find (string host, string username) throws Error {
        foreach (var entry in lookup (host)) {
            if (entry.username == username && entry.site == host) {
                return entry;
            }
        }

        return null;
    }

    private static string first_account (ItemSnapshot snapshot) {
        if (snapshot.accounts.size > 0) {
            return snapshot.accounts[0].id;
        }

        if (snapshot.items.size > 0) {
            return snapshot.items[0].account_id;
        }

        return Mauborgne.CloudCrypto.new_backup_id ();
    }

    private static JsonValue editable_field (string type, string value) {
        var result = new JsonValue.object ();
        result.set ("fieldType", new JsonValue.from_string (type));
        result.set ("value", new JsonValue.from_string (value));

        return result;
    }

    private static JsonValue new_item (string title, string host, JsonValue credential, int64 now_ms) {
        var urls = new JsonValue.array ();
        urls.elements.add (new JsonValue.from_string ("https://" + host));
        var scope = new JsonValue.object ();
        scope.set ("urls", urls);
        scope.set ("androidApps", new JsonValue.array ());

        var list = new JsonValue.array ();
        list.elements.add (credential);

        var item = new JsonValue.object ();
        item.set ("id", new JsonValue.from_string (Mauborgne.CloudCrypto.new_backup_id ()));
        item.set ("creationAt", new JsonValue.from_int (now_ms / 1000));
        item.set ("modifiedAt", new JsonValue.from_int (now_ms / 1000));
        item.set ("title", new JsonValue.from_string (title));
        item.set ("scope", scope);
        item.set ("credentials", list);

        return item;
    }

    private static void add_item (ItemSnapshot snapshot, JsonValue item, int64 now_ms) {
        var key = StoredItem.key_for (item);
        snapshot.items.add (new StoredItem (key, first_account (snapshot), now_ms, {}, item));
        snapshot.deleted.unset (key);
    }

    /** Creates a login, or changes its password and keeps the old one in the item's history. */
    public string save_password (string host, string username, string password) throws Error {
        var existing = find (host, username);
        var snapshot = store.load ();
        var now = OneTimePad.now_ms ();

        if (existing != null) {
            if (existing.password == password) {
                return existing.key;
            }

            for (int i = 0; i < snapshot.items.size; i++) {
                var stored = snapshot.items[i];

                if (stored.key != existing.key) {
                    continue;
                }

                var item = stored.item.copy ();

                foreach (var credential in credentials (item, PASSWORD_TYPE)) {
                    if (field (credential, "username") == username) {
                        keep_history (item, username, field (credential, "password"), now);
                        credential.set ("password", editable_field ("concealed-string", password));
                    }
                }

                item.set ("modifiedAt", new JsonValue.from_int (now / 1000));
                snapshot.items[i] = new StoredItem (stored.key, stored.account_id, int64.max (now, stored.modified_at + 1),
                                                    stored.pad_keys, item);
            }

            write (snapshot);

            return existing.key;
        }

        var credential = new JsonValue.object ();
        credential.set ("type", new JsonValue.from_string (PASSWORD_TYPE));
        credential.set ("username", editable_field ("string", username));
        credential.set ("password", editable_field ("concealed-string", password));

        var item = new_item (host, host, credential, now);
        add_item (snapshot, item, now);
        write (snapshot);

        return StoredItem.key_for (item);
    }

    private static void keep_history (JsonValue item, string username, string password, int64 now) {
        var extensions = item.get ("extensions");

        if (extensions == null || extensions.kind != JsonValue.Kind.ARRAY) {
            extensions = new JsonValue.array ();
            item.set ("extensions", extensions);
        }

        JsonValue? history = null;

        foreach (var extension in extensions.elements) {
            if (extension.member_text ("name") == HISTORY_EXTENSION) {
                history = extension;
            }
        }

        if (history == null) {
            history = new JsonValue.object ();
            history.set ("name", new JsonValue.from_string (HISTORY_EXTENSION));
            history.set ("passwords", new JsonValue.array ());
            extensions.elements.add (history);
        }

        var entry = new JsonValue.object ();
        entry.set ("username", new JsonValue.from_string (username));
        entry.set ("password", new JsonValue.from_string (password));
        entry.set ("replaced", new JsonValue.from_int (now));

        var list = history.get ("passwords");
        list.elements.add (entry);

        while (list.elements.size > HISTORY_LIMIT) {
            list.elements.remove_at (0);
        }
    }

    /** Every passkey, or only those of one site. */
    public Gee.List<PasskeyEntry> passkeys (string? rp_id = null) throws Error {
        var result = new Gee.ArrayList<PasskeyEntry> ();

        var snapshot = store.load ();

        foreach (var stored in snapshot.items) {
            foreach (var credential in credentials (stored.item, PASSKEY_TYPE)) {
                var id = credential.member_text ("credentialId");

                var site = credential.member_text ("rpId");

                if (site != null && (rp_id == null || site == rp_id) && id != null) {
                    result.add (new PasskeyEntry (stored.key, id.replace ("=", ""), site,
                                                  credential.member_text ("username") ?? "", credential));
                }
            }
        }

        return result;
    }

    /**
     * Stores a new passkey. Like a security key, one passkey per site and account: an older one for the
     * same user handle is removed (with a tombstone, so other devices remove it too).
     */
    public void add_passkey (JsonValue credential, string title) throws Error {
        var rp_id = credential.member_text ("rpId");
        var handle = credential.member_text ("userHandle");
        var snapshot = store.load ();
        var now = OneTimePad.now_ms ();

        for (int i = snapshot.items.size - 1; i >= 0; i--) {
            var stored = snapshot.items[i];

            foreach (var old in credentials (stored.item, PASSKEY_TYPE)) {
                if (old.member_text ("rpId") == rp_id && old.member_text ("userHandle") == handle) {
                    snapshot.items.remove_at (i);
                    snapshot.deleted[stored.key] = int64.max (now, stored.modified_at + 1);
                    break;
                }
            }
        }

        add_item (snapshot, new_item (title, rp_id, credential.copy (), now), now);
        write (snapshot);
    }

    private static int index_of (ItemSnapshot snapshot, string key) throws Error {
        for (int i = 0; i < snapshot.items.size; i++) {
            if (snapshot.items[i].key == key) {
                return i;
            }
        }

        throw new IOError.NOT_FOUND (_("It is no longer saved"));
    }

    /* Puts a changed item in place. Its key follows its first passkey, so losing one is a deletion to other devices. */
    private static void replace_item (ItemSnapshot snapshot, int index, JsonValue item, int64 now_ms) {
        var stored = snapshot.items[index];
        var modified = int64.max (now_ms, stored.modified_at + 1);
        var key = StoredItem.key_for (item);
        item.set ("modifiedAt", new JsonValue.from_int (now_ms / 1000));

        if (key != stored.key) {
            snapshot.deleted[stored.key] = modified;
            snapshot.deleted.unset (key);
        }

        snapshot.items[index] = new StoredItem (key, stored.account_id, modified, stored.pad_keys, item);
    }

    /** Changes a login. The old password is kept in the item's history. */
    public void update_password (PasswordEntry entry, string site, string username, string password) throws Error {
        var snapshot = store.load ();
        var index = index_of (snapshot, entry.key);
        var item = snapshot.items[index].item.copy ();
        var found = credentials (item, PASSWORD_TYPE);
        var now = OneTimePad.now_ms ();

        if (entry.position >= found.length) {
            throw new IOError.NOT_FOUND (_("It is no longer saved"));
        }

        var credential = found[entry.position];

        if (field (credential, "password") != password) {
            keep_history (item, field (credential, "username"), field (credential, "password"), now);
        }

        credential.set ("username", editable_field ("string", username));
        credential.set ("password", editable_field ("concealed-string", password));

        if (site != entry.site) {
            var urls = new JsonValue.array ();
            urls.elements.add (new JsonValue.from_string ("https://" + site));
            var scope = item.get ("scope");

            if (scope == null || scope.kind != JsonValue.Kind.OBJECT) {
                scope = new JsonValue.object ();
                scope.set ("androidApps", new JsonValue.array ());
                item.set ("scope", scope);
            }

            scope.set ("urls", urls);

            if (item.member_text ("title") == entry.site) {
                item.set ("title", new JsonValue.from_string (site));
            }
        }

        replace_item (snapshot, index, item, now);
        write (snapshot);
    }

    public void remove_password (PasswordEntry entry) throws Error {
        var snapshot = store.load ();
        var index = index_of (snapshot, entry.key);
        var found = credentials (snapshot.items[index].item, PASSWORD_TYPE);

        if (entry.position >= found.length) {
            throw new IOError.NOT_FOUND (_("It is no longer saved"));
        }

        remove_credential (snapshot, index, found[entry.position]);
    }

    public void remove_passkey (PasskeyEntry entry) throws Error {
        var snapshot = store.load ();
        var index = index_of (snapshot, entry.key);

        foreach (var credential in credentials (snapshot.items[index].item, PASSKEY_TYPE)) {
            if ((credential.member_text ("credentialId") ?? "").replace ("=", "") == entry.credential_id) {
                remove_credential (snapshot, index, credential);
                return;
            }
        }

        throw new IOError.NOT_FOUND (_("It is no longer saved"));
    }

    /** Whatever else the item holds is kept; an item with nothing left is removed, with a tombstone for sync. */
    private void remove_credential (ItemSnapshot snapshot, int index, JsonValue credential) throws Error {
        var stored = snapshot.items[index];
        var item = stored.item.copy ();
        var list = stored.item.get ("credentials");
        var copied = item.get ("credentials");
        var now = OneTimePad.now_ms ();

        for (int i = list.elements.size - 1; i >= 0; i--) {
            if (list.elements[i] == credential) {
                copied.elements.remove_at (i);
            }
        }

        if (stored.pad_keys.length == 0 && copied.elements.size == 0) {
            snapshot.items.remove_at (index);
            snapshot.deleted[stored.key] = int64.max (now, stored.modified_at + 1);
        } else {
            replace_item (snapshot, index, item, now);
        }

        write (snapshot);
    }

    /** Adds the logins that are not saved yet, in one write. */
    public ImportSummary import (Gee.List<CsvLogin> logins) throws Error {
        var summary = ImportSummary ();
        var saved = new Gee.HashMap<string, string> ();
        var snapshot = store.load ();
        var now = OneTimePad.now_ms ();

        foreach (var entry in passwords ()) {
            saved["%s\n%s".printf (entry.site, entry.username)] = entry.password;
        }

        foreach (var login in logins) {
            var id = "%s\n%s".printf (login.site, login.username);

            if (saved.has_key (id)) {
                if (saved[id] == login.password) {
                    summary.unchanged++;
                } else {
                    summary.different++;
                }

                continue;
            }

            var credential = new JsonValue.object ();
            credential.set ("type", new JsonValue.from_string (PASSWORD_TYPE));
            credential.set ("username", editable_field ("string", login.username));
            credential.set ("password", editable_field ("concealed-string", login.password));
            add_item (snapshot, new_item (login.title != "" ? login.title : login.site, login.site, credential, now), now);
            saved[id] = login.password;
            summary.added++;
        }

        if (summary.added > 0) {
            write (snapshot);
        }

        return summary;
    }

    private void write (ItemSnapshot snapshot) throws Error {
        store.save (snapshot);
        store.changed ();
    }
}
