/* Passwords and passkeys for other apps: the site rules, passkey signing, the store and the permissions. */
namespace CredentialTests {

    public void register () {
        Test.add_func ("/credentials/relying_party", test_relying_party);
        Test.add_func ("/credentials/passkey_ceremony", test_ceremony);
        Test.add_func ("/credentials/passkey_prf_vector", test_prf_vector);
        Test.add_func ("/credentials/passkey_rsa_and_bad_keys", test_rsa);
        Test.add_func ("/credentials/passkey_requests", test_requests);
        Test.add_func ("/credentials/store_passwords", test_store_passwords);
        Test.add_func ("/credentials/store_passkeys", test_store_passkeys);
        Test.add_func ("/credentials/access_list", test_access_list);
        Test.add_func ("/credentials/store_edits", test_store_edits);
        Test.add_func ("/credentials/password_csv", test_password_csv);
    }

    private const string CREATION = """{"rp":{"id":"site.example","name":"Site"},
        "user":{"id":"aGFuZGxl","name":"sam","displayName":"Sam"},"challenge":"Y2hhbGxlbmdl",
        "pubKeyCredParams":[{"type":"public-key","alg":-7}],"extensions":{"prf":{"eval":{"first":"c2FsdA"}}}}""";

    private JsonValue json (string text) {
        try {
            return JsonValue.parse (text);
        } catch (JsonValueError e) {
            Test.fail ();
            assert_not_reached ();
        }
    }

    private uint8[] bytes (string base64url) {
        try {
            return PasskeyCrypto.from_base64url (base64url);
        } catch (PasskeyError e) {
            Test.fail ();
            assert_not_reached ();
        }
    }

    private string member (string response, string name) {
        return json (response).get ("response").member_text (name);
    }

    private void test_relying_party () {
        assert_cmpstr (RelyingParty.for_origin ("https://site.example", null), CompareOperator.EQ, "site.example");
        assert_cmpstr (RelyingParty.for_origin ("https://login.site.example", "site.example"), CompareOperator.EQ, "site.example");
        assert_cmpstr (RelyingParty.for_origin ("http://localhost:8080", null), CompareOperator.EQ, "localhost");

        assert_null (RelyingParty.for_origin ("https://evilsite.example", "site.example"));
        assert_null (RelyingParty.for_origin ("https://site.example", "login.site.example"));
        assert_null (RelyingParty.for_origin ("http://site.example", null));
        assert_null (RelyingParty.for_origin ("https://site.example", "example"));
        assert_null (RelyingParty.for_origin ("https://a.co.uk", "co.uk"));
        assert_null (RelyingParty.for_origin ("https://user@site.example", null));
        assert_null (RelyingParty.for_origin ("not a url", null));

        foreach (var bad in new string[] { "site.example/path", "user@site.example", "site.example:8443",
                                           "Site.Example", "10.0.0.1", "nodot" }) {
            assert_false (RelyingParty.is_valid_id (bad));
        }

        assert_cmpstr (RelyingParty.host_of ("Example.com/login"), CompareOperator.EQ, "example.com");
        assert_null (RelyingParty.host_of ("not a site"));
        assert_true (RelyingParty.covers ("example.com", "www.example.com"));
        assert_true (RelyingParty.covers ("example.com", "login.example.com"));
        assert_false (RelyingParty.covers ("login.example.com", "example.com"));
        assert_false (RelyingParty.covers ("co.uk", "bank.co.uk"));
    }

    private void test_ceremony () {
        try {
            var creation = new Passkeys.Creation ("https://site.example", CREATION);
            var created = Passkeys.create (creation, null, true);
            var credential = created.credential;

            assert_cmpstr (creation.username, CompareOperator.EQ, "sam");
            assert_cmpstr (credential.member_text ("rpId"), CompareOperator.EQ, "site.example");

            var data = bytes (member (created.response, "authenticatorData"));
            assert_cmpint (data[32], CompareOperator.EQ, 0x5D);
            assert_cmpint (data[37], CompareOperator.EQ, 0x6b);

            var attestation = bytes (member (created.response, "attestationObject"));
            assert_cmpint (attestation[attestation.length - data.length - 1], CompareOperator.EQ, data.length);

            var client = (string) bytes (member (created.response, "clientDataJSON"));
            assert_true (client.contains ("\"type\":\"webauthn.create\""));
            assert_true (client.contains ("\"origin\":\"https://site.example\""));

            var request = new Passkeys.Request ("https://site.example",
                """{"rpId":"site.example","challenge":"bmV4dA","extensions":{"prf":{"eval":{"first":"c2FsdA","second":"c2FsdA"}}}}""");
            var response = Passkeys.assertion (request, credential, null, true);
            var signed_data = bytes (member (response, "authenticatorData"));
            assert_cmpint (signed_data[32], CompareOperator.EQ, 0x1D);
            assert_cmpint (signed_data.length, CompareOperator.EQ, 37);

            var all = new ByteArray ();
            all.append (signed_data);
            all.append (PasskeyCrypto.sha256 (bytes (member (response, "clientDataJSON"))));
            var spki = bytes (member (created.response, "publicKey"));
            assert_cmpint (spki.length, CompareOperator.EQ, 91);
            assert_true (PasskeyCrypto.verify (spki, all.data, bytes (member (response, "signature"))));

            // the same PRF value at sign-in as at creation
            var at_creation = json (created.response).get ("clientExtensionResults").get ("prf").get ("results");
            var at_sign_in = json (response).get ("clientExtensionResults").get ("prf").get ("results");
            assert_cmpstr (at_sign_in.member_text ("first"), CompareOperator.EQ, at_creation.member_text ("first"));
            assert_cmpstr (at_sign_in.member_text ("second"), CompareOperator.EQ, at_creation.member_text ("first"));

            // a caller with its own client data hash has that signed
            var hash = PasskeyCrypto.sha256 ("from the browser".data);
            var own = Passkeys.assertion (request, credential, hash, false);
            var own_all = new ByteArray ();
            own_all.append (bytes (member (own, "authenticatorData")));
            own_all.append (hash);
            assert_true (PasskeyCrypto.verify (spki, own_all.data, bytes (member (own, "signature"))));
            assert_cmpint (bytes (member (own, "authenticatorData"))[32], CompareOperator.EQ, 0x19);
        } catch (PasskeyError e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    // python: hmac(bytes(range(32)), sha256(b"WebAuthn PRF\x00first input"), sha256), as in the C# tests
    private void test_prf_vector () {
        var secret = new uint8[32];

        for (int i = 0; i < 32; i++) {
            secret[i] = (uint8) i;
        }

        var credential = json ("""{"fido2Extensions":{"hmacCredentials":{"algorithm":"hmac-sha256",
            "credWithUV":"%s","credWithoutUV":"%s"}}}""".printf (
            PasskeyCrypto.base64url (secret), PasskeyCrypto.base64url (new uint8[32])));

        try {
            var value = Passkeys.prf (credential, "first input".data, true);
            var hex = new StringBuilder ();

            foreach (var b in value) {
                hex.append_printf ("%02x", b);
            }

            assert_cmpstr (hex.str, CompareOperator.EQ, "c6031e0dca25994b93c9e3324e7692eab7b89463f132970ba860baa08acbb0b2");
            assert_false (Mauborgne.CloudCrypto.fixed_time_equals (value, Passkeys.prf (credential, "first input".data, false)));
            assert_null (Passkeys.prf (json ("{}"), "x".data, true));
        } catch (PasskeyError e) {
            Test.fail ();
        }
    }

    private uint8[] rsa_key () {
        Gtls.X509PrivateKey key;
        Gtls.X509PrivateKey.create (out key);
        key.generate (Gtls.PK_RSA, 2048, 0);
        Gtls.Datum result;
        key.export_pkcs8 (Gtls.FMT_DER, null, Gtls.PKCS_PLAIN, out result);

        var copy = new uint8[result.size];
        Memory.copy (copy, result.data, result.size);
        Gtls.free (result.data);

        return copy;
    }

    private void test_store_edits () {
        try {
            var items = new MemoryItemStore ();
            var store = new CredentialStore (items);
            store.save_password ("site.example", "sam", "first");

            var entry = store.passwords ()[0];
            assert_cmpstr (entry.title, CompareOperator.EQ, "site.example");
            store.update_password (entry, "new.example", "pat", "second");

            var changed = store.passwords ()[0];
            assert_cmpstr (changed.site, CompareOperator.EQ, "new.example");
            assert_cmpstr (changed.title, CompareOperator.EQ, "new.example");
            assert_cmpstr (changed.username, CompareOperator.EQ, "pat");
            assert_cmpstr (changed.password, CompareOperator.EQ, "second");
            assert_cmpstr (changed.key, CompareOperator.EQ, entry.key);
            assert_true (items.load ().to_cxf (0).contains ("first"));

            var credential = Passkeys.create (new Passkeys.Creation ("https://site.example", CREATION), null, true)
                .credential;
            store.add_passkey (credential, "Site");
            var passkey = store.passkeys ()[0];
            assert_cmpstr (passkey.display_name, CompareOperator.EQ, "Sam");

            store.remove_passkey (passkey);
            assert_cmpint (store.passkeys ().size, CompareOperator.EQ, 0);
            assert_true (items.load ().deleted.has_key (passkey.key));

            store.remove_password (changed);
            assert_cmpint (items.load ().items.size, CompareOperator.EQ, 0);
            assert_true (items.load ().deleted.has_key (changed.key));

            try {
                store.remove_password (changed);
                Test.fail ();
            } catch (IOError.NOT_FOUND e) {
            }
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_password_csv () {
        try {
            var chrome = PasswordCsv.parse ("\xef\xbb\xbfname,url,username,password,note\r\n"
                + "Site,https://site.example/login,sam,\"a,b\"\"c\",\r\n"
                + "App,android://x@com.example/,sam,pw,\r\n"
                + "Empty,https://empty.example,sam,,\r\n\r\n");
            assert_cmpint (chrome.logins.size, CompareOperator.EQ, 1);
            assert_cmpint (chrome.skipped, CompareOperator.EQ, 2);
            assert_cmpstr (chrome.logins[0].password, CompareOperator.EQ, "a,b\"c");
            assert_cmpstr (chrome.logins[0].site, CompareOperator.EQ, "site.example");

            var bitwarden = PasswordCsv.parse ("folder,type,name,login_uri,login_username,login_password\n"
                + ",login,Other,\"other.example,www.other.example\",pat,secret");
            assert_cmpstr (bitwarden.logins[0].site, CompareOperator.EQ, "other.example");

            var store = new CredentialStore (new MemoryItemStore ());
            store.save_password ("site.example", "sam", "kept");
            var summary = store.import (chrome.logins);
            assert_cmpint (summary.different, CompareOperator.EQ, 1);
            assert_cmpstr (store.passwords ()[0].password, CompareOperator.EQ, "kept");

            summary = store.import (bitwarden.logins);
            assert_cmpint (summary.added, CompareOperator.EQ, 1);
            summary = store.import (bitwarden.logins);
            assert_cmpint (summary.unchanged, CompareOperator.EQ, 1);
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }

        try {
            PasswordCsv.parse ("a,b\n1,2");
            Test.fail ();
        } catch (PasswordCsvError e) {
        }
    }

    private void test_rsa () {
        try {
            var key = rsa_key ();
            var signature = PasskeyCrypto.sign (key, "signed".data);
            assert_true (PasskeyCrypto.verify (PasskeyCrypto.public_key (key), "signed".data, signature, true));
            assert_false (PasskeyCrypto.verify (PasskeyCrypto.public_key (key), "other".data, signature, true));
        } catch (PasskeyError e) {
            Test.fail ();
        }

        assert_false (PasskeyCrypto.verify ("junk".data, "a".data, "b".data));

        try {
            PasskeyCrypto.sign ("nonsense".data, "x".data);
            Test.fail ();
        } catch (PasskeyError e) {
            assert_true (e is PasskeyError.UNSUPPORTED);
        }

        try {
            PasskeyCrypto.from_base64url ("not base64!");
            Test.fail ();
        } catch (PasskeyError e) {
            assert_true (e is PasskeyError.INVALID);
        }
    }

    private void refused (string origin, string creation_json) {
        try {
            new Passkeys.Creation (origin, creation_json);
            Test.message ("accepted %s", creation_json);
            Test.fail ();
        } catch (PasskeyError e) {
            // expected
        }
    }

    private void test_requests () {
        refused ("https://site.example", "[]");
        refused ("https://site.example", "nonsense");
        refused ("https://site.example", "{}");
        refused ("https://site.example", """{"challenge":"YQ"}""");
        refused ("https://other.example", CREATION);
        refused ("https://site.example", CREATION.replace ("-7", "-257"));

        try {
            var request = new Passkeys.Request ("https://site.example",
                """{"challenge":"YQ","allowCredentials":[{"id":"abc="}]}""");
            assert_cmpstr (request.rp_id, CompareOperator.EQ, "site.example");
            assert_true (request.allows ("abc"));
            assert_false (request.allows ("def"));

            var creation = new Passkeys.Creation ("https://site.example",
                """{"challenge":"YQ","user":{"id":"YQ"},"excludeCredentials":[{"id":"x"}]}""");
            assert_cmpint (creation.excluded ().length, CompareOperator.EQ, 1);
        } catch (PasskeyError e) {
            Test.fail ();
        }
    }

    private void test_store_passwords () {
        try {
            var items = new MemoryItemStore ();
            var store = new CredentialStore (items);
            var changes = 0;
            items.changed.connect (() => changes++);

            var id = store.save_password ("example.com", "sam", "one");
            assert_cmpint (store.lookup ("login.example.com").size, CompareOperator.EQ, 1);
            assert_cmpint (store.lookup ("example.org").size, CompareOperator.EQ, 0);
            assert_cmpstr (store.save_password ("example.com", "sam", "one"), CompareOperator.EQ, id);
            assert_cmpint (changes, CompareOperator.EQ, 1);

            var before = items.load ().items[0].modified_at;
            assert_cmpstr (store.save_password ("example.com", "sam", "two"), CompareOperator.EQ, id);
            var after = items.load ().items[0];
            assert_true (after.modified_at > before);
            assert_cmpstr (store.find ("example.com", "sam").password, CompareOperator.EQ, "two");
            // the old password is kept
            assert_true (after.item.to_json ().contains ("\"one\""));
            assert_null (store.find ("login.example.com", "sam"));

            for (int i = 0; i < 12; i++) {
                store.save_password ("example.com", "sam", "p%d".printf (i));
            }

            var history = items.load ().items[0].item.get ("extensions").elements[0].get ("passwords");
            assert_cmpint (history.elements.size, CompareOperator.EQ, 10);
            assert_cmpint (store.passwords ().size, CompareOperator.EQ, 1);
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_store_passkeys () {
        try {
            var items = new MemoryItemStore ();
            var store = new CredentialStore (items);
            var first = Passkeys.create (new Passkeys.Creation ("https://site.example", CREATION), null, true);
            var second = Passkeys.create (new Passkeys.Creation ("https://site.example", CREATION), null, true);

            store.add_passkey (first.credential, "Site");
            store.add_passkey (second.credential, "Site");

            var found = store.passkeys ("site.example");
            assert_cmpint (found.size, CompareOperator.EQ, 1);
            assert_cmpstr (found[0].credential_id, CompareOperator.EQ, second.credential.member_text ("credentialId"));
            // the replaced one is deleted on other devices too
            assert_cmpint (items.load ().deleted.size, CompareOperator.EQ, 1);
            assert_cmpint (store.passkeys ("other.example").size, CompareOperator.EQ, 0);
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_access_list () {
        try {
            var dir = DirUtils.make_tmp ("mauborgne-access-XXXXXX");
            var access = new AccessList (dir);
            var changes = 0;
            access.changed.connect (() => changes++);

            assert_false (access.allows ("org.example.App", Right.PASSKEYS));
            access.grant ("org.example.App", "Example", { Right.PASSKEYS });
            access.grant ("org.example.App", "Example", { Right.PASSKEYS, Right.PASSWORDS_READ });
            assert_true (access.allows ("org.example.App", Right.PASSKEYS));
            assert_false (access.allows ("org.example.App", Right.PASSWORDS_SAVE));
            assert_cmpint (access.grants ().get (0).rights.length, CompareOperator.EQ, 2);

            access.revoke ("org.example.App");
            access.revoke ("org.example.App");
            assert_cmpint (access.grants ().size, CompareOperator.EQ, 0);
            assert_cmpint (changes, CompareOperator.EQ, 3);

            for (int i = 0; i < 205; i++) {
                access.record ("Example", "lookup", "site%d.example".printf (i), i % 2 == 0);
            }

            var recent = access.recent ();
            assert_cmpint (recent.size, CompareOperator.EQ, 200);
            assert_cmpstr (recent[0].site, CompareOperator.EQ, "site204.example");
            assert_true (recent[0].allowed);

            // a damaged file grants nothing and is not fatal
            FileUtils.set_contents (Path.build_filename (dir, "access.ini"), "not a key file");
            FileUtils.set_contents (Path.build_filename (dir, "activity.json"), "{");
            assert_false (access.allows ("org.example.App", Right.PASSKEYS));
            assert_cmpint (access.recent ().size, CompareOperator.EQ, 0);
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }
}
