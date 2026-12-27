/**
 * Key generation and signing for passkeys, on GnuTLS. Keys are PKCS#8 DER, as CXF holds them.
 */
public errordomain PasskeyError {
    /** Not a request or a credential that can be used. */
    INVALID,
    /** A key of a kind this build cannot sign with. */
    UNSUPPORTED,
    /** The requesting origin may not use that site. */
    NOT_ALLOWED
}

namespace PasskeyCrypto {

    private Gtls.Datum datum (uint8[] bytes) {
        return Gtls.Datum () { data = bytes, size = bytes.length };
    }

    /** Copies what GnuTLS allocated, wipes it and frees it. */
    private uint8[] take (Gtls.Datum result) {
        var copy = new uint8[result.size];
        Memory.copy (copy, result.data, result.size);
        Memory.set (result.data, 0, result.size);
        Gtls.free (result.data);

        return copy;
    }

    private void check (int status) throws PasskeyError {
        if (status < 0) {
            throw new PasskeyError.UNSUPPORTED ("The passkey's key could not be used");
        }
    }

    /** A new P-256 private key. */
    public uint8[] generate () throws PasskeyError {
        Gtls.X509PrivateKey key;
        check (Gtls.X509PrivateKey.create (out key));
        check (key.generate (Gtls.PK_ECDSA, Gtls.P256_BITS, 0));

        Gtls.Datum result;
        check (key.export_pkcs8 (Gtls.FMT_DER, null, Gtls.PKCS_PLAIN, out result));

        return take (result);
    }

    private Gtls.PrivateKey load (uint8[] pkcs8) throws PasskeyError {
        Gtls.X509PrivateKey parsed;
        check (Gtls.X509PrivateKey.create (out parsed));
        var input = datum (pkcs8);
        check (parsed.import_pkcs8 (ref input, Gtls.FMT_DER, null, Gtls.PKCS_PLAIN));

        Gtls.PrivateKey key;
        check (Gtls.PrivateKey.create (out key));
        check (key.import_x509 (parsed, Gtls.IMPORT_COPY));

        var algorithm = key.algorithm (null);

        if (algorithm != Gtls.PK_ECDSA && algorithm != Gtls.PK_RSA) {
            throw new PasskeyError.UNSUPPORTED ("This passkey's algorithm is not supported");
        }

        return key;
    }

    /** ES256 (DER) or RS256, whichever the key is. */
    public uint8[] sign (uint8[] pkcs8, uint8[] data) throws PasskeyError {
        var key = load (pkcs8);
        var input = datum (data);
        Gtls.Datum result;
        check (key.sign (Gtls.SHA256, 0, ref input, out result));

        return take (result);
    }

    /** SubjectPublicKeyInfo, DER. */
    public uint8[] public_key (uint8[] pkcs8) throws PasskeyError {
        var key = load (pkcs8);
        Gtls.PublicKey public_key;
        check (Gtls.PublicKey.create (out public_key));
        check (public_key.import_private (key, 0, 0));

        Gtls.Datum result;
        check (public_key.export (Gtls.FMT_DER, out result));

        return take (result);
    }

    public bool verify (uint8[] spki, uint8[] data, uint8[] signature, bool rsa = false) {
        Gtls.PublicKey key;

        if (Gtls.PublicKey.create (out key) < 0) {
            return false;
        }

        var encoded = datum (spki);
        var message = datum (data);
        var signed = datum (signature);

        return key.import (ref encoded, Gtls.FMT_DER) >= 0
            && key.verify (rsa ? Gtls.SIGN_RSA_SHA256 : Gtls.SIGN_ECDSA_SHA256, 0, ref message, ref signed) >= 0;
    }

    public uint8[] sha256 (uint8[] data) {
        var checksum = new Checksum (ChecksumType.SHA256);
        checksum.update (data, data.length);

        var digest = new uint8[32];
        size_t length = digest.length;
        checksum.get_digest (digest, ref length);

        return digest;
    }

    public uint8[] hmac_sha256 (uint8[] key, uint8[] data) {
        var hmac = new Hmac (ChecksumType.SHA256, key);
        hmac.update (data);

        var digest = new uint8[32];
        size_t length = digest.length;
        hmac.get_digest (digest, ref length);

        return digest;
    }

    public string base64url (uint8[] bytes) {
        return Base64.encode (bytes).replace ("=", "").replace ("+", "-").replace ("/", "_");
    }

    public uint8[] from_base64url (string text) throws PasskeyError {
        var trimmed = text.replace ("=", "");

        if (trimmed.length % 4 == 1 || !Regex.match_simple ("^[A-Za-z0-9_-]*$", trimmed)) {
            throw new PasskeyError.INVALID ("Not base64url");
        }

        var standard = trimmed.replace ("-", "+").replace ("_", "/");

        while (standard.length % 4 != 0) {
            standard += "=";
        }

        return Base64.decode (standard);
    }
}
