/**
 * The items blob (passkeys, passwords and whatever else was imported) stored beside the vault.
 * An items master key, wrapped under a secret from the OPAQUE export_key, wraps a fresh data key for
 * every upload. Everything is nonce | tag | AES-256-GCM, bound to the account and the items id.
 * The byte formats match CloudBackupCrypto.cs.
 */
namespace Mauborgne.CloudCrypto {

    private const string ITEMS_WRAP_INFO = "mauborgne cloud items wrap v1";
    private const string ITEMS_AAD_PREFIX = "mauborgne-cloud-items-v1";
    private const int SEAL_NONCE_SIZE = 12;
    private const int SEAL_TAG_SIZE = 16;

    public uint8[] derive_items_wrap_key (uint8[] export_key) {
        return hkdf_sha256 (export_key, new uint8[0], ITEMS_WRAP_INFO.data, KEY_SIZE);
    }

    private uint8[] items_aad (string purpose, string credential_id, string items_id) {
        var builder = new ByteArray ();
        builder.append (ITEMS_AAD_PREFIX.data);
        builder.append ({ 0 });
        builder.append (purpose.data);
        builder.append ({ 0 });
        builder.append (credential_id.data);
        builder.append ({ 0 });
        builder.append (items_id.data);

        return builder.data;
    }

    /** nonce is random unless a test fixes it. */
    public uint8[] seal (uint8[] key, uint8[] plaintext, uint8[] aad, uint8[]? fixed_nonce = null) {
        var nonce = new uint8[SEAL_NONCE_SIZE];

        if (fixed_nonce != null) {
            Memory.copy (nonce, fixed_nonce, SEAL_NONCE_SIZE);
        } else {
            GCrypt.Random.randomize (nonce);
        }

        GCrypt.Cipher.Cipher aes;
        GCrypt.Cipher.Cipher.open (out aes, GCrypt.Cipher.Algorithm.AES256, GCrypt.Cipher.Mode.GCM, 0);
        aes.set_key (key);
        aes.set_iv (nonce);
        aes.authenticate (aad);

        var ciphertext = new uint8[plaintext.length];
        aes.encrypt (ciphertext, plaintext);

        var tag = new uint8[SEAL_TAG_SIZE];
        aes.gettag (tag);

        var output = new uint8[SEAL_NONCE_SIZE + SEAL_TAG_SIZE + ciphertext.length];
        Memory.copy (output, nonce, SEAL_NONCE_SIZE);
        Memory.copy ((uint8*) output + SEAL_NONCE_SIZE, tag, SEAL_TAG_SIZE);
        Memory.copy ((uint8*) output + SEAL_NONCE_SIZE + SEAL_TAG_SIZE, ciphertext, ciphertext.length);

        return output;
    }

    /** The plaintext, or null if the blob was altered, moved, or the key is wrong. */
    public uint8[]? open (uint8[] key, uint8[] blob, uint8[] aad) {
        if (blob.length < SEAL_NONCE_SIZE + SEAL_TAG_SIZE) {
            return null;
        }

        var nonce = blob[0:SEAL_NONCE_SIZE];
        var tag = blob[SEAL_NONCE_SIZE:SEAL_NONCE_SIZE + SEAL_TAG_SIZE];
        var ciphertext = blob[SEAL_NONCE_SIZE + SEAL_TAG_SIZE:blob.length];

        GCrypt.Cipher.Cipher aes;
        GCrypt.Cipher.Cipher.open (out aes, GCrypt.Cipher.Algorithm.AES256, GCrypt.Cipher.Mode.GCM, 0);
        aes.set_key (key);
        aes.set_iv (nonce);
        aes.authenticate (aad);

        var plaintext = new uint8[ciphertext.length];

        if (ciphertext.length > 0) {
            aes.decrypt (plaintext, ciphertext);
        }

        if (aes.checktag (tag) != 0) {
            zero (plaintext);
            return null;
        }

        return plaintext;
    }

    public uint8[] wrap_items_master_key (uint8[] wrap_key, uint8[] master_key, string credential_id) {
        return seal (wrap_key, master_key, items_aad ("master", credential_id, ""));
    }

    public uint8[]? unwrap_items_master_key (uint8[] wrap_key, uint8[] blob, string credential_id) {
        var key = open (wrap_key, blob, items_aad ("master", credential_id, ""));

        return key != null && key.length == KEY_SIZE ? key : null;
    }

    public class SealedItems : Object {
        /** base64 of the sealed document. */
        public string items;
        public uint8[] wrapped_key;
    }

    /** Encrypts one upload with a fresh data key, and wraps that key, with the ciphertext's hash. */
    public SealedItems seal_items (uint8[] master_key, string document, string credential_id, string items_id) {
        var key = new_backup_key ();
        var result = new SealedItems ();
        result.items = Base64.encode (seal (key, document.data, items_aad ("document", credential_id, items_id)));

        var inner = new ByteArray ();
        inner.append (key);
        inner.append (hash_vault (result.items));
        result.wrapped_key = seal (master_key, inner.data, items_aad ("key", credential_id, items_id));

        zero (key);
        zero (inner.data);

        return result;
    }

    /** The items document, or null if anything was altered, moved or swapped. */
    public string? open_items (uint8[] master_key, string items, uint8[] wrapped_key, string credential_id, string items_id) {
        var inner = open (master_key, wrapped_key, items_aad ("key", credential_id, items_id));

        if (inner == null || inner.length != KEY_SIZE * 2) {
            return null;
        }

        var key = inner[0:KEY_SIZE];
        string? document = null;

        if (fixed_time_equals (hash_vault (items), inner[KEY_SIZE:KEY_SIZE * 2])) {
            var plaintext = open (key, Base64.decode (items), items_aad ("document", credential_id, items_id));

            if (plaintext != null) {
                var text = new StringBuilder ();
                text.append_len ((string) plaintext, plaintext.length);

                // An embedded NUL would cut the document short.
                if (text.str.length == plaintext.length && text.str.validate ()) {
                    document = text.str;
                }

                zero (plaintext);
            }
        }

        zero (key);
        zero (inner);

        return document;
    }
}
