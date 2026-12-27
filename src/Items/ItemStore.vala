/** This device's copy of the items, so they can be put back if the cloud copy is deleted. */
public interface ItemStore : Object {
    /** Something other than sync changed the items. */
    public signal void changed ();

    /** Sync brought items in from the cloud. */
    public signal void synced ();

    /** Throws rather than returning less than is stored. */
    public abstract ItemSnapshot load () throws Error;

    public abstract void save (ItemSnapshot snapshot) throws Error;

    /**
     * Makes room for a restore where what is stored can no longer be opened, as after the vault key is lost. It is
     * kept, out of the way. False if the store reads as it should; throws if that cannot be told now (locked).
     */
    public virtual bool set_aside_unreadable () throws Error {
        return false;
    }

    /** Folds merged items into what is stored now, keeping anything changed here since. */
    public void apply (ItemSnapshot merged) throws Error {
        var current = load ();
        var result = ItemSnapshot.merge (current, merged, OneTimePad.now_ms ());

        if (!result.equivalent_to (current)) {
            save (result);
            synced ();
        }
    }
}

public errordomain ItemStoreError {
    UNREADABLE
}

/** Where the store's encryption key lives. */
public interface ItemStoreKey : Object {
    /** The key, or null if there is none yet. Throws if the keyring cannot be read. */
    public abstract uint8[]? load () throws Error;

    public abstract void save (uint8[] key) throws Error;

    /** Keeps the current key apart, so that the next one does not overwrite it. */
    public virtual void set_aside () throws Error {
    }
}

public class KeyringItemStoreKey : Object, ItemStoreKey {

    private static Secret.Schema schema = new Secret.Schema (
        "io.github.jhaygood86.mauborgne.items", Secret.SchemaFlags.NONE,
        "kind", Secret.SchemaAttributeType.STRING);

    public uint8[]? load () throws Error {
        var stored = Secret.password_lookup_sync (schema, null, "kind", "store-key");

        return stored != null ? Base64.decode (Vault.get_default ().open (stored)) : null;
    }

    public void save (uint8[] key) throws Error {
        Secret.password_store_sync (schema, Secret.COLLECTION_DEFAULT, "Mauborgne passkeys and passwords key",
                                    Vault.get_default ().seal (Base64.encode (key)), null, "kind", "store-key");
    }

    public void set_aside () throws Error {
        var stored = Secret.password_lookup_sync (schema, null, "kind", "store-key");

        if (stored == null) {
            return;
        }

        Secret.password_store_sync (schema, Secret.COLLECTION_DEFAULT, "Mauborgne earlier passkeys and passwords key",
                                    stored, null, "kind", "store-key-set-aside");
        Secret.password_clear_sync (schema, null, "kind", "store-key");
    }
}

/** One AES-GCM sealed file. The plain document is never written and never logged. */
public class EncryptedItemStore : Object, ItemStore {

    private const string AAD = "mauborgne-items-store-v1";

    private File file;
    private ItemStoreKey keys;

    private static EncryptedItemStore? shared = null;

    /** The one store the window, sync and the D-Bus API share, so each hears what the others change. */
    public static EncryptedItemStore get_default () {
        if (shared == null) {
            shared = new EncryptedItemStore ();
        }

        return shared;
    }

    public EncryptedItemStore (string? path = null, ItemStoreKey? keys = null) {
        this.file = File.new_for_path (path ?? Path.build_filename (Environment.get_user_data_dir (), "items.bin"));
        this.keys = keys ?? new KeyringItemStoreKey ();
    }

    public bool set_aside_unreadable () throws Error {
        try {
            load ();

            // without a file, load () does not try the key, which the next save would
            try {
                keys.load ();
            } catch (VaultError.DAMAGED e) {
                keys.set_aside ();
            }

            return false;
        } catch (ItemStoreError.UNREADABLE e) {
            message ("Setting the stored items aside: %s", e.message);
        } catch (VaultError.DAMAGED e) {
            message ("Setting the stored items aside: %s", e.message);
        }

        var aside = File.new_for_path ("%s.unreadable-%s".printf (file.get_path (), get_real_time ().to_string ()));
        file.move (aside, FileCopyFlags.NONE);
        keys.set_aside ();

        return true;
    }

    public ItemSnapshot load () throws Error {
        uint8[] sealed_bytes;

        try {
            file.load_contents (null, out sealed_bytes, null);
        } catch (IOError.NOT_FOUND e) {
            return new ItemSnapshot ();
        }

        var key = keys.load ();

        if (key == null || key.length != Mauborgne.CloudCrypto.KEY_SIZE) {
            throw new ItemStoreError.UNREADABLE ("The key for the stored items is missing");
        }

        var plaintext = Mauborgne.CloudCrypto.open (key, sealed_bytes, AAD.data);
        Mauborgne.CloudCrypto.zero (key);

        if (plaintext == null) {
            throw new ItemStoreError.UNREADABLE ("The stored items failed their integrity check");
        }

        var text = new StringBuilder ();
        text.append_len ((string) plaintext, plaintext.length);
        Mauborgne.CloudCrypto.zero (plaintext);

        return ItemSnapshot.from_cxf (text.str);
    }

    public void save (ItemSnapshot snapshot) throws Error {
        var key = keys.load ();

        if (key == null) {
            // A file without its key is not replaced: the keyring may only be unavailable.
            if (file.query_exists ()) {
                throw new ItemStoreError.UNREADABLE ("The key for the stored items is missing");
            }

            key = Mauborgne.CloudCrypto.new_backup_key ();
            keys.save (key);
        }

        var document = snapshot.to_cxf (new DateTime.now_utc ().to_unix ());
        var sealed_bytes = Mauborgne.CloudCrypto.seal (key, document.data, AAD.data);
        Mauborgne.CloudCrypto.zero (key);

        DirUtils.create_with_parents (file.get_parent ().get_path (), 0700);
        file.replace_contents (sealed_bytes, null, false, FileCreateFlags.PRIVATE | FileCreateFlags.REPLACE_DESTINATION, null);
    }
}

/** Items that live only in memory, for tests. */
public class MemoryItemStore : Object, ItemStore {
    private string? document = null;

    public ItemSnapshot load () throws Error {
        return document != null ? ItemSnapshot.from_cxf (document) : new ItemSnapshot ();
    }

    public void save (ItemSnapshot snapshot) throws Error {
        document = snapshot.to_cxf (0);
    }
}
