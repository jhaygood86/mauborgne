/**
 * The WebAuthn authenticator side for CXF passkeys, a port of PasskeyAuthenticator.cs and
 * WebAuthnCeremony.cs. Passkeys here are synced, so they are always flagged backup-eligible and
 * backed up, and the signature counter is always zero (CXF requires it). Callers must have verified
 * the user before asking for a signature. Private keys never leave this file and the store.
 */
namespace Passkeys {

    /** Identifies Mauborgne as the authenticator model. Never change it. */
    private const uint8[] AAGUID = {
        0x6b, 0x1f, 0x0c, 0x3e, 0x9d, 0x4a, 0x4f, 0x7e, 0xa2, 0xb8, 0x51, 0xc7, 0xe0, 0xd9, 0xa6, 0x34
    };

    private const uint8 USER_PRESENT = 0x01;
    private const uint8 USER_VERIFIED = 0x04;
    private const uint8 BACKUP_ELIGIBLE = 0x08;
    private const uint8 BACKED_UP = 0x10;
    private const uint8 HAS_CREDENTIAL_DATA = 0x40;

    private string required (JsonValue node, string name) throws PasskeyError {
        var text = node.member_text (name);

        if (text == null || text == "") {
            throw new PasskeyError.INVALID ("Missing %s", name);
        }

        return text;
    }

    private JsonValue parse_object (string json) throws PasskeyError {
        try {
            var value = JsonValue.parse (json);

            if (value.kind == JsonValue.Kind.OBJECT) {
                return value;
            }
        } catch (JsonValueError e) {
            // the parser's message is not passed on: the document may hold secrets
        }

        throw new PasskeyError.INVALID ("Not a WebAuthn request");
    }

    private JsonValue? object_member (JsonValue? node, string name) {
        var value = node != null ? node.get (name) : null;

        return value != null && value.kind == JsonValue.Kind.OBJECT ? value : null;
    }

    private string[] ids (JsonValue? list) {
        string[] found = {};

        if (list != null && list.kind == JsonValue.Kind.ARRAY) {
            foreach (var entry in list.elements) {
                var id = entry.kind == JsonValue.Kind.OBJECT ? entry.member_text ("id") : null;

                if (id != null) {
                    found += id.replace ("=", "");
                }
            }
        }

        return found;
    }

    private void append (ByteArray to, uint8[] bytes) {
        to.append (bytes);
    }

    private uint8[] authenticator_data (string rp_id, uint8 flags, uint8[] attested) {
        var data = new ByteArray ();
        append (data, PasskeyCrypto.sha256 (rp_id.data));
        append (data, { flags, 0, 0, 0, 0 });
        append (data, attested);

        return data.data;
    }

    private uint8 flags (bool verified) {
        return USER_PRESENT | BACKUP_ELIGIBLE | BACKED_UP | (verified ? USER_VERIFIED : 0);
    }

    private uint8[] random (int length) {
        var bytes = new uint8[length];
        GCrypt.Random.randomize (bytes);

        return bytes;
    }

    /** CBOR {"fmt": "none", "attStmt": {}, "authData": bytes}. */
    private uint8[] attestation_object (uint8[] data) {
        var result = new ByteArray ();
        append (result, { 0xA3, 0x63, 'f', 'm', 't', 0x64, 'n', 'o', 'n', 'e' });
        append (result, { 0x67, 'a', 't', 't', 'S', 't', 'm', 't', 0xA0 });
        // a one-byte length: the data is always 148 bytes, and browsers reject a longer form than needed
        append (result, { 0x68, 'a', 'u', 't', 'h', 'D', 'a', 't', 'a', 0x58, (uint8) data.length });
        append (result, data);

        return result.data;
    }

    /** A passkeys.create() request. */
    public class Creation : Object {
        public string origin { get; private set; }
        public string rp_id { get; private set; }
        public string rp_name { get; private set; }
        public string username { get; private set; }
        public string display_name { get; private set; }
        public uint8[] user_handle;

        internal string challenge;
        internal JsonValue options;

        public Creation (string origin, string json) throws PasskeyError {
            options = parse_object (json);
            challenge = required (options, "challenge");

            var user = object_member (options, "user");

            if (user == null) {
                throw new PasskeyError.INVALID ("The request has no user");
            }

            user_handle = PasskeyCrypto.from_base64url (required (user, "id"));
            username = user.member_text ("name") ?? "";
            display_name = user.member_text ("displayName") ?? "";

            var rp = object_member (options, "rp");
            var allowed = RelyingParty.for_origin (origin, rp != null ? rp.member_text ("id") : null);

            if (allowed == null) {
                throw new PasskeyError.NOT_ALLOWED ("That origin may not use that site");
            }

            this.origin = origin;
            rp_id = allowed;
            rp_name = (rp != null ? rp.member_text ("name") : null) ?? allowed;

            var parameters = options.get ("pubKeyCredParams");

            if (parameters != null && parameters.kind == JsonValue.Kind.ARRAY && parameters.elements.size > 0) {
                var es256 = false;

                foreach (var parameter in parameters.elements) {
                    es256 = es256 || (parameter.kind == JsonValue.Kind.OBJECT && parameter.member_int ("alg") == -7);
                }

                if (!es256) {
                    throw new PasskeyError.UNSUPPORTED ("The site does not accept ES256");
                }
            }
        }

        /** The credential ids the site says it already has. */
        public string[] excluded () {
            return ids (options.get ("excludeCredentials"));
        }
    }

    /** A new passkey: the CXF credential to store, and the WebAuthn response for it. */
    public class Created : Object {
        public JsonValue credential { get; construct; }
        public string response { get; construct; }

        public Created (JsonValue credential, string response) {
            Object (credential: credential, response: response);
        }
    }

    /** A new ES256 passkey with its own PRF secrets, and the "none" attestation for it. */
    public Created create (Creation request, uint8[]? client_data_hash, bool verified) throws PasskeyError {
        var key = PasskeyCrypto.generate ();
        var spki = PasskeyCrypto.public_key (key);
        var credential_id = random (16);
        var id = PasskeyCrypto.base64url (credential_id);

        var hmac = new JsonValue.object ();
        hmac.set ("algorithm", new JsonValue.from_string ("hmac-sha256"));
        hmac.set ("credWithUV", new JsonValue.from_string (PasskeyCrypto.base64url (random (32))));
        hmac.set ("credWithoutUV", new JsonValue.from_string (PasskeyCrypto.base64url (random (32))));
        var fido2 = new JsonValue.object ();
        fido2.set ("hmacCredentials", hmac);

        var credential = new JsonValue.object ();
        credential.set ("type", new JsonValue.from_string ("passkey"));
        credential.set ("credentialId", new JsonValue.from_string (id));
        credential.set ("rpId", new JsonValue.from_string (request.rp_id));
        credential.set ("username", new JsonValue.from_string (request.username));
        credential.set ("userDisplayName", new JsonValue.from_string (request.display_name));
        credential.set ("userHandle", new JsonValue.from_string (PasskeyCrypto.base64url (request.user_handle)));
        credential.set ("key", new JsonValue.from_string (PasskeyCrypto.base64url (key)));
        credential.set ("fido2Extensions", fido2);
        Mauborgne.CloudCrypto.zero (key);

        // COSE_Key: {1: EC2, 3: ES256, -1: P-256, -2: x, -3: y}. A P-256 SPKI ends with x and y.
        var cose = new ByteArray ();
        append (cose, { 0xA5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20 });
        append (cose, spki[spki.length - 64:spki.length - 32]);
        append (cose, { 0x22, 0x58, 0x20 });
        append (cose, spki[spki.length - 32:spki.length]);

        var attested = new ByteArray ();
        append (attested, AAGUID);
        append (attested, { 0, (uint8) credential_id.length });
        append (attested, credential_id);
        append (attested, cose.data);

        var data = authenticator_data (request.rp_id, flags (verified) | HAS_CREDENTIAL_DATA, attested.data);

        var response = new JsonValue.object ();
        response.set ("clientDataJSON", new JsonValue.from_string (
            client_data ("webauthn.create", request.challenge, request.origin, client_data_hash)));
        response.set ("attestationObject", new JsonValue.from_string (PasskeyCrypto.base64url (attestation_object (data))));
        response.set ("authenticatorData", new JsonValue.from_string (PasskeyCrypto.base64url (data)));
        response.set ("publicKey", new JsonValue.from_string (PasskeyCrypto.base64url (spki)));
        response.set ("publicKeyAlgorithm", new JsonValue.from_int (-7));
        var transports = new JsonValue.array ();
        transports.elements.add (new JsonValue.from_string ("internal"));
        transports.elements.add (new JsonValue.from_string ("hybrid"));
        response.set ("transports", transports);

        var cred_props = new JsonValue.object ();
        cred_props.set ("rk", new JsonValue.from_bool (true));
        var results = new JsonValue.object ();
        results.set ("credProps", cred_props);

        var prf = object_member (object_member (request.options, "extensions"), "prf");

        if (prf != null) {
            var reply = new JsonValue.object ();
            reply.set ("enabled", new JsonValue.from_bool (true));
            var values = evaluate (credential, object_member (prf, "eval"), verified);

            if (values != null) {
                reply.set ("results", values);
            }

            results.set ("prf", reply);
        }

        return new Created (credential, public_key_credential (id, response, results));
    }

    /** A passkeys.get() request. */
    public class Request : Object {
        public string origin { get; private set; }
        public string rp_id { get; private set; }

        internal string challenge;
        internal JsonValue options;

        public Request (string origin, string json) throws PasskeyError {
            options = parse_object (json);
            challenge = required (options, "challenge");

            var allowed = RelyingParty.for_origin (origin, options.member_text ("rpId"));

            if (allowed == null) {
                throw new PasskeyError.NOT_ALLOWED ("That origin may not use that site");
            }

            this.origin = origin;
            rp_id = allowed;
        }

        /** Whether the site would take this credential; an empty list means any. */
        public bool allows (string credential_id) {
            var listed = ids (options.get ("allowCredentials"));

            return listed.length == 0 || credential_id.replace ("=", "") in listed;
        }
    }

    /** Signs with the passkey. The user must just have been verified if `verified` is claimed. */
    public string assertion (Request request, JsonValue credential, uint8[]? client_data_hash, bool verified)
    throws PasskeyError {
        var data_text = client_data ("webauthn.get", request.challenge, request.origin, client_data_hash);
        var hash = client_data_hash ?? PasskeyCrypto.sha256 (PasskeyCrypto.from_base64url (data_text));
        var data = authenticator_data (required (credential, "rpId"), flags (verified), {});

        var signed = new ByteArray ();
        append (signed, data);
        append (signed, hash);

        var key = PasskeyCrypto.from_base64url (required (credential, "key"));
        uint8[] signature = {};

        try {
            signature = PasskeyCrypto.sign (key, signed.data);
        } finally {
            Mauborgne.CloudCrypto.zero (key);
        }

        var id = required (credential, "credentialId").replace ("=", "");
        var response = new JsonValue.object ();
        response.set ("clientDataJSON", new JsonValue.from_string (data_text));
        response.set ("authenticatorData", new JsonValue.from_string (PasskeyCrypto.base64url (data)));
        response.set ("signature", new JsonValue.from_string (PasskeyCrypto.base64url (signature)));
        response.set ("userHandle", new JsonValue.from_string (required (credential, "userHandle")));

        var results = new JsonValue.object ();
        var prf = object_member (object_member (request.options, "extensions"), "prf");

        if (prf != null) {
            var input = object_member (object_member (prf, "evalByCredential"), id) ?? object_member (prf, "eval");
            var values = evaluate (credential, input, verified);

            if (values != null) {
                var reply = new JsonValue.object ();
                reply.set ("results", values);
                results.set ("prf", reply);
            }
        }

        return public_key_credential (id, response, results);
    }

    private string public_key_credential (string id, JsonValue response, JsonValue results) {
        var credential = new JsonValue.object ();
        credential.set ("id", new JsonValue.from_string (id));
        credential.set ("rawId", new JsonValue.from_string (id));
        credential.set ("type", new JsonValue.from_string ("public-key"));
        credential.set ("authenticatorAttachment", new JsonValue.from_string ("platform"));
        credential.set ("response", response);
        credential.set ("clientExtensionResults", results);

        return credential.to_json ();
    }

    /** The client data, base64url. A caller that sends its own hash builds the data itself and ignores this. */
    private string client_data (string type, string challenge, string origin, uint8[]? hash) {
        if (hash != null) {
            return PasskeyCrypto.base64url ("{}".data);
        }

        var data = new JsonValue.object ();
        data.set ("type", new JsonValue.from_string (type));
        data.set ("challenge", new JsonValue.from_string (challenge.replace ("=", "")));
        data.set ("origin", new JsonValue.from_string (origin));
        data.set ("crossOrigin", new JsonValue.from_bool (false));

        return PasskeyCrypto.base64url (data.to_json ().data);
    }

    /**
     * WebAuthn PRF over the passkey's hmac-secret, or null if it has none or was not asked for. Which
     * of the two secrets is used depends on whether the user was verified, as with a security key.
     */
    public uint8[]? prf (JsonValue credential, uint8[] input, bool verified) throws PasskeyError {
        var hmac = object_member (object_member (credential, "fido2Extensions"), "hmacCredentials");

        if (hmac == null || hmac.member_text ("algorithm") != "hmac-sha256") {
            return null;
        }

        var secret = PasskeyCrypto.from_base64url (required (hmac, verified ? "credWithUV" : "credWithoutUV"));
        var salted = new ByteArray ();
        append (salted, "WebAuthn PRF".data);
        append (salted, { 0 });
        append (salted, input);

        var result = PasskeyCrypto.hmac_sha256 (secret, PasskeyCrypto.sha256 (salted.data));
        Mauborgne.CloudCrypto.zero (secret);

        return result;
    }

    private JsonValue? evaluate (JsonValue credential, JsonValue? input, bool verified) throws PasskeyError {
        var first = input != null ? input.member_text ("first") : null;

        if (first == null) {
            return null;
        }

        var value = prf (credential, PasskeyCrypto.from_base64url (first), verified);

        if (value == null) {
            return null;
        }

        var reply = new JsonValue.object ();
        reply.set ("first", new JsonValue.from_string (PasskeyCrypto.base64url (value)));
        var second = input.member_text ("second");

        if (second != null) {
            reply.set ("second", new JsonValue.from_string (PasskeyCrypto.base64url (
                prf (credential, PasskeyCrypto.from_base64url (second), verified))));
        }

        return reply;
    }
}
