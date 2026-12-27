/**
 * Seals what was saved before there was a vault. Each value is checked to open again before it replaces the old
 * one, and read back after; an interrupted run carries on the next time.
 */
public class VaultMigration : Object {

    public static async void run (Vault vault, OneTimePadLibrary library, ItemStoreKey items, SyncPasswordStore sync) {
        if (!vault.has_key) {
            return;
        }

        foreach (var pad in library.get_set ().to_array ()) {
            try {
                yield pad.seal_stored_secret ();
            } catch (Error e) {
                warning ("Could not lock a passcode away: %s", e.message);
            }
        }

        try {
            var key = items.load ();

            if (key != null) {
                items.save (key);
                var kept = items.load ();

                if (kept == null || kept.length != key.length || Memory.cmp (kept, key, key.length) != 0) {
                    warning ("The keyring did not keep the sealed items key");
                }
            }
        } catch (Error e) {
            warning ("Could not lock the items key away: %s", e.message);
        }

        var password = sync.load ();

        if (password != null) {
            sync.save (password);

            if (sync.load () != password) {
                warning ("The keyring did not keep the sealed cloud password");
            }
        }
    }
}
