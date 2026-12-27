/**
 * Everything sync compares and merges for items (passkeys, passwords and whatever else was imported
 * on Android). Its serialized form is a CXF 1.0 document; what CXF cannot say (millisecond times,
 * deletions, links to passcodes) goes in an extension on each account.
 *
 * A port of ItemSnapshot.cs, ItemModels.cs and CxfDocument.cs from the Windows and Android apps.
 */
public errordomain CxfError {
    /** Not a CXF 1.x document, or one that cannot be kept without losing something. */
    UNSUPPORTED
}

/** One CXF item, kept as it was. */
public class StoredItem : Object {
    public string key { get; construct; }
    public string account_id { get; construct; }
    public int64 modified_at { get; construct; }
    public string[] pad_keys;
    public JsonValue item { get; construct; }

    public StoredItem (string key, string account_id, int64 modified_at, owned string[] pad_keys, JsonValue item) {
        Object (key: key, account_id: account_id, modified_at: modified_at, item: item);
        this.pad_keys = (owned) pad_keys;
    }

    /** Passkeys are identified by (rpId, credentialId), so the same passkey imported twice is one item. */
    public static string key_for (JsonValue item) {
        var credentials = item.get ("credentials");

        if (credentials != null) {
            foreach (var credential in credentials.elements) {
                if (credential.member_text ("type") != "passkey") {
                    continue;
                }

                var rp_id = credential.member_text ("rpId");
                var id = credential.member_text ("credentialId");

                if (rp_id != null && id != null) {
                    return "passkey:%s:%s".printf (rp_id, id);
                }

                break;
            }
        }

        return "item:%s".printf (item.member_text ("id") ?? "");
    }

    internal bool same_as (StoredItem other) {
        return key == other.key && account_id == other.account_id && modified_at == other.modified_at
            && string.joinv ("\x01", pad_keys) == string.joinv ("\x01", other.pad_keys)
            && item.equals (other.item);
    }
}

/** A CXF account without its items: user details, collections and other extensions. */
public class StoredAccount : Object {
    public string id { get; construct; }
    public int64 modified_at { get; construct; }
    public JsonValue account { get; construct; }

    public StoredAccount (string id, int64 modified_at, JsonValue account) {
        Object (id: id, modified_at: modified_at, account: account);
    }

    internal bool same_as (StoredAccount other) {
        return id == other.id && modified_at == other.modified_at && account.equals (other.account);
    }
}

public class ItemSnapshot : Object {

    private const string EXPORTER_RP_ID = "mauborgne.app";
    private const string SYNC_EXTENSION = EXPORTER_RP_ID + "/sync";

    public Gee.List<StoredItem> items { get; set; default = new Gee.ArrayList<StoredItem> (); }
    public Gee.List<StoredAccount> accounts { get; set; default = new Gee.ArrayList<StoredAccount> (); }

    /** Item key to deletion time (Unix ms). */
    public Gee.Map<string, int64?> deleted { get; set; default = new Gee.HashMap<string, int64?> (); }

    public bool is_empty {
        get { return items.size == 0 && deleted.size == 0; }
    }

    // ---- reading and writing ----------------------------------------------------------------

    public static ItemSnapshot from_cxf (string document) throws CxfError {
        JsonValue header;

        try {
            header = JsonValue.parse (document);
        } catch (JsonValueError e) {
            throw new CxfError.UNSUPPORTED ("Not a CXF document");
        }

        var version = header.get ("version");
        var accounts = header.get ("accounts");

        if (version == null || version.member_int ("major", -1) != 1 || accounts == null || accounts.kind != JsonValue.Kind.ARRAY) {
            throw new CxfError.UNSUPPORTED ("This version of the Credential Exchange Format is not supported");
        }

        var snapshot = new ItemSnapshot ();
        var keys = new Gee.HashSet<string> ();
        var ids = new Gee.HashSet<string> ();

        foreach (var source in accounts.elements) {
            if (source.kind != JsonValue.Kind.OBJECT) {
                throw new CxfError.UNSUPPORTED ("A CXF account is not an object");
            }

            var account = source.copy ();
            var id = account.member_text ("id");

            // Merging by id or key would silently drop one of two that share it.
            if (id == null || !ids.add (id)) {
                throw new CxfError.UNSUPPORTED ("A CXF account has no id of its own");
            }

            var items = account.get ("items");
            account.set ("items", new JsonValue.array ());

            var extension = take_sync_extension (account);
            var details = new Gee.HashMap<string, JsonValue> ();

            if (extension != null && extension.get ("items") != null) {
                foreach (var detail in extension.get ("items").elements) {
                    var key = detail.member_text ("key");

                    if (key != null) {
                        details[key] = detail;
                    }
                }
            }

            if (items != null) {
                foreach (var item in items.elements) {
                    if (item.kind != JsonValue.Kind.OBJECT) {
                        throw new CxfError.UNSUPPORTED ("A CXF item is not an object");
                    }

                    var key = StoredItem.key_for (item);

                    if (!keys.add (key)) {
                        throw new CxfError.UNSUPPORTED ("Two CXF items share a key");
                    }

                    var detail = details.has_key (key) ? details[key] : null;
                    string[] pads = {};

                    if (detail != null && detail.get ("pads") != null) {
                        foreach (var pad in detail.get ("pads").elements) {
                            var text = pad.text ();

                            if (text != null) {
                                pads += text;
                            }
                        }
                    }

                    var modified = detail != null ? detail.member_int ("modified") : 0;
                    snapshot.items.add (new StoredItem (key, id, modified, (owned) pads, item));
                }
            }

            if (extension != null && extension.get ("deleted") != null) {
                var deleted = extension.get ("deleted");

                foreach (var member in deleted.get_members ()) {
                    int64 at;
                    snapshot.deleted[member.name] = member.value.get_int (out at) ? at : 0;
                }
            }

            var modified_at = extension != null ? extension.member_int ("modified") : 0;
            snapshot.accounts.add (new StoredAccount (id, modified_at, account));
        }

        return snapshot;
    }

    /** Removes our extension from the account and returns it; other extensions stay. */
    private static JsonValue? take_sync_extension (JsonValue account) {
        var extensions = account.get ("extensions");

        if (extensions == null || extensions.kind != JsonValue.Kind.ARRAY) {
            return null;
        }

        for (int i = 0; i < extensions.elements.size; i++) {
            var extension = extensions.elements[i];

            if (extension.member_text ("name") != SYNC_EXTENSION) {
                continue;
            }

            extensions.elements.remove_at (i);

            // CXF: an optional array must be absent rather than empty.
            if (extensions.elements.size == 0) {
                account.remove ("extensions");
            }

            return extension;
        }

        return null;
    }

    public string to_cxf (int64 now_seconds) {
        var written = new Gee.ArrayList<StoredAccount> ();
        var ids = new Gee.HashSet<string> ();

        foreach (var account in accounts) {
            written.add (account);
            ids.add (account.id);
        }

        foreach (var item in items) {
            if (ids.add (item.account_id)) {
                written.add (new StoredAccount (item.account_id, 0, new_account (item.account_id)));
            }
        }

        // Deletions need an account to travel on even when nothing is left.
        if (written.size == 0 && deleted.size > 0) {
            var id = Mauborgne.CloudCrypto.new_backup_id ();
            written.add (new StoredAccount (id, 0, new_account (id)));
        }

        var array = new JsonValue.array ();
        var first = true;

        foreach (var stored in written) {
            var account = stored.account.copy ();
            var mine = new JsonValue.array ();
            var details = new JsonValue.array ();

            foreach (var item in items) {
                if (item.account_id != stored.id) {
                    continue;
                }

                mine.elements.add (item.item.copy ());

                var pads = new JsonValue.array ();

                foreach (var pad in item.pad_keys) {
                    pads.elements.add (new JsonValue.from_string (pad));
                }

                var detail = new JsonValue.object ();
                detail.set ("key", new JsonValue.from_string (item.key));
                detail.set ("modified", new JsonValue.from_int (item.modified_at));
                detail.set ("pads", pads);
                details.elements.add (detail);
            }

            account.set ("items", mine);

            var extension = new JsonValue.object ();
            extension.set ("name", new JsonValue.from_string (SYNC_EXTENSION));
            extension.set ("modified", new JsonValue.from_int (stored.modified_at));
            extension.set ("items", details);

            if (first) {
                var tombstones = new JsonValue.object ();

                foreach (var entry in deleted.entries) {
                    tombstones.set (entry.key, new JsonValue.from_int (entry.value));
                }

                extension.set ("deleted", tombstones);
                first = false;
            }

            var extensions = account.get ("extensions");

            if (extensions == null || extensions.kind != JsonValue.Kind.ARRAY) {
                extensions = new JsonValue.array ();
                account.set ("extensions", extensions);
            }

            extensions.elements.add (extension);
            array.elements.add (account);
        }

        var version = new JsonValue.object ();
        version.set ("major", new JsonValue.from_int (1));
        version.set ("minor", new JsonValue.from_int (0));

        var header = new JsonValue.object ();
        header.set ("version", version);
        header.set ("exporterRpId", new JsonValue.from_string (EXPORTER_RP_ID));
        header.set ("exporterDisplayName", new JsonValue.from_string ("Mauborgne"));
        header.set ("timestamp", new JsonValue.from_int (now_seconds));
        header.set ("accounts", array);

        return header.to_json ();
    }

    private static JsonValue new_account (string id) {
        var account = new JsonValue.object ();
        account.set ("id", new JsonValue.from_string (id));
        account.set ("username", new JsonValue.from_string (""));
        account.set ("email", new JsonValue.from_string (""));
        account.set ("collections", new JsonValue.array ());
        account.set ("items", new JsonValue.array ());

        return account;
    }

    // ---- comparing and merging ----------------------------------------------------------------

    public bool equivalent_to (ItemSnapshot other) {
        if (items.size != other.items.size || accounts.size != other.accounts.size || deleted.size != other.deleted.size) {
            return false;
        }

        foreach (var entry in deleted.entries) {
            if (!other.deleted.has_key (entry.key) || other.deleted[entry.key] != entry.value) {
                return false;
            }
        }

        var other_items = index_items (other);

        foreach (var item in items) {
            if (!other_items.has_key (item.key) || !item.same_as (other_items[item.key])) {
                return false;
            }
        }

        var other_accounts = new Gee.HashMap<string, StoredAccount> ();

        foreach (var account in other.accounts) {
            other_accounts[account.id] = account;
        }

        foreach (var account in accounts) {
            if (!other_accounts.has_key (account.id) || !account.same_as (other_accounts[account.id])) {
                return false;
            }
        }

        return true;
    }

    /**
     * The newer side of each item wins (a tie keeps the local one), a deletion wins unless the item
     * changed after it, and old tombstones are forgotten. No modification time is ever invented.
     */
    public static ItemSnapshot merge (ItemSnapshot local, ItemSnapshot remote, int64 now_ms) {
        var cutoff = now_ms - Mauborgne.SyncMerge.TOMBSTONE_LIFETIME_MS;
        var local_items = index_items (local);
        var remote_items = index_items (remote);

        // every key once, in a stable order
        var keys = new Gee.ArrayList<string> ();
        var seen = new Gee.HashSet<string> ();

        foreach (var side in new ItemSnapshot[] { local, remote }) {
            foreach (var item in side.items) {
                if (seen.add (item.key)) {
                    keys.add (item.key);
                }
            }
        }

        foreach (var side in new ItemSnapshot[] { local, remote }) {
            foreach (var key in side.deleted.keys) {
                if (seen.add (key)) {
                    keys.add (key);
                }
            }
        }

        var result = new ItemSnapshot ();

        foreach (var key in keys) {
            var mine = local_items.has_key (key) ? local_items[key] : null;
            var theirs = remote_items.has_key (key) ? remote_items[key] : null;
            var winner = mine == null || (theirs != null && theirs.modified_at > mine.modified_at) ? theirs : mine;

            var tombstone = int64.max (local.deleted.has_key (key) ? local.deleted[key] : 0,
                                       remote.deleted.has_key (key) ? remote.deleted[key] : 0);

            if (winner != null && (tombstone == 0 || winner.modified_at > tombstone)) {
                result.items.add (winner);
            } else if (tombstone > cutoff) {
                result.deleted[key] = tombstone;
            }
        }

        var positions = new Gee.HashMap<string, int> ();

        foreach (var account in local.accounts) {
            positions[account.id] = result.accounts.size;
            result.accounts.add (account);
        }

        foreach (var account in remote.accounts) {
            if (!positions.has_key (account.id)) {
                positions[account.id] = result.accounts.size;
                result.accounts.add (account);
            } else if (account.modified_at > result.accounts[positions[account.id]].modified_at) {
                result.accounts[positions[account.id]] = account;
            }
        }

        return result;
    }

    private static Gee.Map<string, StoredItem> index_items (ItemSnapshot snapshot) {
        var map = new Gee.HashMap<string, StoredItem> ();

        foreach (var item in snapshot.items) {
            map[item.key] = item;
        }

        return map;
    }
}
