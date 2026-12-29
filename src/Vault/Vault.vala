/*
 * Seals Mauborgne's saved secrets (passcode secrets, the key of the stored items, the cloud password) with a key
 * the system holds (Orbylis, KeepSecrets=yes), so that the keyring and copied files are not enough to read them.
 *
 * Reading or writing a secret never asks the person anything: it fails while the vault is locked. Only unlock ()
 * asks, and only something the person or another app asked for calls it.
 */
public errordomain VaultError {
    /** The key is not held, and the value needs it. */
    LOCKED,
    /** The value was not sealed with this key, or has been altered. */
    DAMAGED
}

/** Where the key comes from. The answers are "ok", "locked", "denied", "not-allowed" and "unavailable". */
public interface VaultKeys : Object {
    /** Writes the key at `key` without ever asking the person. */
    public abstract string get_silently (void* key);

    /** Writes the key at `key`, after asking the person if that is needed. */
    public abstract async string get_asking (void* key);
}

/** Remembers that secrets have been sealed, so that new ones are never written unsealed after that. */
public interface VaultState : Object {
    public abstract bool sealed_before { get; set; }
    /** The person was offered a backup before what they had saved was sealed. */
    public abstract bool backup_offered { get; set; }
}

public class MemoryVaultState : Object, VaultState {
    public bool sealed_before { get; set; }
    public bool backup_offered { get; set; }
}

public class SettingsVaultState : Object, VaultState {
    private Settings settings;

    public SettingsVaultState (Settings settings) {
        this.settings = settings;
    }

    public bool sealed_before {
        get { return settings.get_boolean ("vault-in-use"); }
        set { settings.set_boolean ("vault-in-use", value); }
    }

    public bool backup_offered {
        get { return settings.get_boolean ("vault-backup-offered"); }
        set { settings.set_boolean ("vault-backup-offered", value); }
    }
}

public class Vault : Object {

    public const int KEY_SIZE = 32;
    private const string PREFIX = "vault1:";

    private static Vault? shared = null;

    private VaultKeys? keys;
    private VaultState state;
    /* plain memory of its own, which is where the system writes the key */
    private uint8* key;
    private bool held = false;
    private string last_answer = "unavailable";
    private Gee.List<Waiting> waiting = new Gee.ArrayList<Waiting> ();
    private bool asking = false;

    private class Waiting {
        public SourceFunc resume;

        public Waiting (owned SourceFunc resume) {
            this.resume = (owned) resume;
        }
    }

    /** The key has arrived: what was locked can be read, and what is not sealed yet can be. */
    public signal void opened ();

    public Vault (VaultKeys? keys = null, VaultState? state = null) {
        this.keys = keys;
        this.state = state ?? new MemoryVaultState ();
        key = (uint8*) GLib.malloc0 (KEY_SIZE);
    }

    ~Vault () {
        Memory.set (key, 0, KEY_SIZE);
        GLib.free (key);
    }

    /** The one vault. Without a system to hold its key (the Generic edition, tests), it leaves everything as it is. */
    public static Vault get_default () {
        if (shared == null) {
            shared = new Vault ();
        }

        return shared;
    }

    public static void set_default (Vault? vault) {
        shared = vault;
    }

    public bool backup_offered {
        get { return state.backup_offered; }
        set { state.backup_offered = value; }
    }

    public bool has_key {
        get { return held; }
    }

    /** Sealed secrets exist, and they cannot be read now. */
    public bool locked {
        get { return !held && state.sealed_before; }
    }

    /** Asking the person would open the vault: it is locked, or nothing could be sealed yet for want of the key. */
    public bool wants_unlock {
        get { return !held && (state.sealed_before || last_answer == "locked"); }
    }

    /** Why the last request for the key failed, as VaultKeys answers. */
    public string answer {
        get { return last_answer; }
    }

    /** Takes the key if signing in opened the vault. Never asks. */
    public void open_silently () {
        if (keys != null && !held) {
            took (keys.get_silently (key));
        }
    }

    /**
     * Asks the person if need be. True if secrets can be used afterwards: the key is held, or nothing needs it.
     * Requests made while one is asking share its answer.
     */
    public async bool unlock () {
        if (!wants_unlock) {
            return true;
        }

        if (asking) {
            waiting.add (new Waiting (unlock.callback));
            yield;
        } else if (keys != null) {
            asking = true;
            took (yield keys.get_asking (key));
            asking = false;

            foreach (var other in waiting) {
                Idle.add ((owned) other.resume);
            }

            waiting.clear ();
        }

        return !locked;
    }

    private void took (string answer) {
        last_answer = answer;

        if (answer == "ok") {
            held = true;
            opened ();
        }
    }

    public static bool is_sealed (string stored) {
        return stored.has_prefix (PREFIX);
    }

    /**
     * What to store for a secret. Unsealed only where there never was a vault: once something is sealed, this fails
     * rather than write a secret in the open.
     */
    public string seal (string secret) throws VaultError {
        if (!held) {
            if (state.sealed_before) {
                throw new VaultError.LOCKED ("Mauborgne is locked");
            }

            return secret;
        }

        var copy = key_copy ();
        var plaintext = secret.data;
        var stored = PREFIX + Base64.encode (Mauborgne.CloudCrypto.seal (copy, plaintext, PREFIX.data));
        Mauborgne.CloudCrypto.zero (copy);

        // whatever this replaces may be the only other copy
        if (open (stored) != secret) {
            throw new VaultError.DAMAGED ("Sealing did not give the secret back");
        }

        // before the value is written, so that a crash in between cannot leave it sealed and unnoticed
        state.sealed_before = true;

        return stored;
    }

    /** The secret a stored value holds; one from before the vault is returned as it is. */
    public string open (string stored) throws VaultError {
        if (!is_sealed (stored)) {
            return stored;
        }

        if (!held) {
            throw new VaultError.LOCKED ("Mauborgne is locked");
        }

        var copy = key_copy ();
        var plaintext = Mauborgne.CloudCrypto.open (copy, Base64.decode (stored.substring (PREFIX.length)), PREFIX.data);
        Mauborgne.CloudCrypto.zero (copy);

        if (plaintext == null) {
            throw new VaultError.DAMAGED ("A saved secret failed its integrity check");
        }

        var text = new StringBuilder ();
        text.append_len ((string) plaintext, plaintext.length);
        Mauborgne.CloudCrypto.zero (plaintext);

        return (owned) text.str;
    }

    private uint8[] key_copy () {
        var copy = new uint8[KEY_SIZE];
        Memory.copy (copy, key, KEY_SIZE);

        return copy;
    }
}
