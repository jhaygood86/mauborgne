/**
 * Seals what was saved before there was a vault. Each value is checked to open again before it replaces the old
 * one, and read back after; an interrupted run carries on the next time.
 */
public class VaultMigration : Object {

    /**
     * True while there is something the person should be offered a backup of before it is sealed. With nothing
     * saved there is nothing to offer, now or later.
     */
    public static bool backup_due (Vault vault, OneTimePadLibrary library, ItemStore items) {
        if (!vault.has_key || vault.backup_offered) {
            return false;
        }

        var saved = library.get_set ().size > 0;

        try {
            saved = saved || items.load ().items.size > 0;
        } catch (Error e) {
            // what cannot be read now may still be there
            saved = true;
        }

        vault.backup_offered = !saved;

        return saved;
    }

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
