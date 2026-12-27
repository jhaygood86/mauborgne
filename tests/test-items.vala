/* Items: the crypto format, the CXF document, merging and the local store. */
namespace ItemTests {

    // Produced by the C# reference (CloudBackupCrypto and ItemSnapshot): export_key is the bytes
    // 0..63, the master key 100..131, the credential id "cred-test".
    private const string ITEMS_ID = "AAAAAAAAAAAAAAAAAAAAAA";
    private const string VECTOR_WRAP_KEY = "dIP6PVOncgpLj3W7axTgpxhtjHT4ZZNpGMMT5ODgU3E=";
    private const string VECTOR_MASTER_BLOB = "1FaLX+AtlrXGEOsYTKi+wTP4Dis/x85xIpliIFLXPFNUD/CYXwRfVC6mcS8UX86fkBEWwNvfvrtbF79G";
    private const string VECTOR_ITEMS = "GMjOVWstHEWcacKsh1lF1vFi5Jqma2/CfCE406nlLrw+Ya8n2TzYgui6u6KvpSllEpKXj23n62NDM4piqIjHJRhA6m7pbC+qpI4CJSJvN+27gUX50ItTLXEuQTR+g2RVhASOWW8vTTQuJ1RQ7nF/jdTVwJzI0Ltjcyj4nghkkZXtfLQ4NacIrhSxjbHfRD+4Dslg4kfGYz+2b7hDIWveJWjaYRLpVQeut10rLxhCEomBRtQ7+O/aM7RTIo3lrSDjOEzvrr0L53P5ZNae3KWQgGtMHjeQV52yAIGIdfHKNWxDh3lw2E3uPFfIPQigBDAFNckJ3gFDX5b+rhOKyt2GTAK+4PFn1r3fJoKP8rwANws/PEnWx9KY2iZ8iNNaeszKWi+yHG4VzDnUgykbUUDNaSyQXsSTNb9rUiii/Kf6B2LGbkfH/lHQoNRum88TftO+pmK47tujq1ooGhnTOxKuF/1Gux3QuFWxWrwWFNOd4er6sIL0CssJfkybGp0a0mOU/K7Q0TSMdraISuTZsNUdR24BVHrtm8DRxvmeeNxnhjhB/AwAS6Xfbvomd/kdUSvNYVgyfaJfT9JRkpPvOhuLT4YGvJO68JMk/4ZfkYW5A1m0cmGpogjfY8reEDBs8faDLAAtzaYd5XWIde9CY4gP6myhibAG2vIHOkr4D6MxL1zoIuNixKZ9jud+GUbxMUD4GkH3U0ENvTFiJA05EwPguTWINxuYxYy96VTO/a4dLvgXdd7r5D5arKewsVyffs4mGV1n17yrl3yyJrV2XjS5AsmmV6UU";
    private const string VECTOR_WRAPPED_KEY = "cedOibYuZLtIF+/VXWFzTWNS+S2MWk7k0nFATOLZxX2M4zt3/brGz/HDVDfnaSoBnqiWHmwVVebeDn1GDN9WegKADIOig4V7qaCDkf6HQQnjviBpjEqzhn4Gieg=";

    private uint8[] counting (int from, int length) {
        var bytes = new uint8[length];

        for (int i = 0; i < length; i++) {
            bytes[i] = (uint8) (from + i);
        }

        return bytes;
    }

    private class MemoryKey : Object, ItemStoreKey {
        public uint8[]? key = null;

        public uint8[]? load () throws Error {
            return key;
        }

        public void save (uint8[] value) throws Error {
            key = value;
        }
    }

    private StoredItem item (string id, int64 modified, string title = "title", string account = "a") {
        try {
            var json = JsonValue.parse ("{\"id\":\"%s\",\"title\":\"%s\"}".printf (id, title));

            return new StoredItem (StoredItem.key_for (json), account, modified, {}, json);
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    private ItemSnapshot snapshot (StoredItem[] items) {
        var result = new ItemSnapshot ();

        foreach (var stored in items) {
            result.items.add (stored);
        }

        return result;
    }

    public void register () {
        Test.add_func ("/items/vector_from_the_reference", test_vector);
        Test.add_func ("/items/tampering_is_rejected", test_tampering);
        Test.add_func ("/items/unknown_members_survive", test_round_trip);
        Test.add_func ("/items/unsupported_documents", test_unsupported);
        Test.add_func ("/items/json_values", test_json);
        Test.add_func ("/items/merge", test_merge);
        Test.add_func ("/items/tombstones", test_tombstones);
        Test.add_func ("/items/tombstones_alone", test_tombstones_alone);
        Test.add_func ("/items/encrypted_store", test_store);
        Test.add_func ("/items/keyring_key", test_keyring_key);
        Test.add_func ("/items/counted_for_messages", test_counted);
    }

    private void test_vector () {
        var wrap_key = Mauborgne.CloudCrypto.derive_items_wrap_key (counting (0, 64));
        assert_cmpstr (Base64.encode (wrap_key), CompareOperator.EQ, VECTOR_WRAP_KEY);

        var master = Mauborgne.CloudCrypto.unwrap_items_master_key (wrap_key, Base64.decode (VECTOR_MASTER_BLOB), "cred-test");
        assert_nonnull (master);
        assert_cmpstr (Base64.encode (master), CompareOperator.EQ, Base64.encode (counting (100, 32)));

        var document = Mauborgne.CloudCrypto.open_items (master, VECTOR_ITEMS, Base64.decode (VECTOR_WRAPPED_KEY), "cred-test", ITEMS_ID);
        assert_nonnull (document);

        try {
            var opened = ItemSnapshot.from_cxf (document);

            assert_cmpint (opened.items.size, CompareOperator.EQ, 1);
            assert_cmpstr (opened.items[0].key, CompareOperator.EQ, "passkey:example.com:Y3JlZA");
            assert_cmpstr (opened.items[0].account_id, CompareOperator.EQ, "acct");
            assert_true (opened.items[0].modified_at == 1700000000123);
            assert_cmpstr (opened.items[0].pad_keys[0], CompareOperator.EQ, "Example:alice");
            assert_true (opened.deleted["item:gone"] == 1799999999000);

            // numbers come back digit for digit
            var written = opened.to_cxf (1);
            assert_true (written.contains ("12345678901234567890"));
            assert_true (written.contains ("1.50"));
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_tampering () {
        var master = Mauborgne.CloudCrypto.new_backup_key ();
        var sealed_items = Mauborgne.CloudCrypto.seal_items (master, "{\"a\":1}", "cred", ITEMS_ID);
        var other = Mauborgne.CloudCrypto.seal_items (master, "{\"a\":2}", "cred", ITEMS_ID);

        assert_cmpstr (Mauborgne.CloudCrypto.open_items (master, sealed_items.items, sealed_items.wrapped_key, "cred", ITEMS_ID),
                       CompareOperator.EQ, "{\"a\":1}");

        // another account, another upload, another key, swapped or altered blobs
        assert_null (Mauborgne.CloudCrypto.open_items (master, sealed_items.items, sealed_items.wrapped_key, "other", ITEMS_ID));
        assert_null (Mauborgne.CloudCrypto.open_items (master, sealed_items.items, sealed_items.wrapped_key, "cred", "other"));
        assert_null (Mauborgne.CloudCrypto.open_items (Mauborgne.CloudCrypto.new_backup_key (), sealed_items.items,
                                                       sealed_items.wrapped_key, "cred", ITEMS_ID));
        assert_null (Mauborgne.CloudCrypto.open_items (master, other.items, sealed_items.wrapped_key, "cred", ITEMS_ID));

        var altered = sealed_items.wrapped_key;
        altered[altered.length - 1] ^= 1;
        assert_null (Mauborgne.CloudCrypto.open_items (master, sealed_items.items, altered, "cred", ITEMS_ID));

        assert_null (Mauborgne.CloudCrypto.open (master, { 1, 2, 3 }, "x".data));
        assert_null (Mauborgne.CloudCrypto.unwrap_items_master_key (master, { 1, 2, 3 }, "cred"));

        // the nonce is the only thing that differs between two seals of the same text
        var nonce = counting (0, 12);
        var first = Mauborgne.CloudCrypto.seal (master, "same".data, "aad".data, nonce);
        assert_cmpstr (Base64.encode (first), CompareOperator.EQ,
                       Base64.encode (Mauborgne.CloudCrypto.seal (master, "same".data, "aad".data, nonce)));
    }

    private const string RICH = """{"version":{"major":1,"minor":3},"exporterRpId":"elsewhere","timestamp":5,"accounts":[
        {"id":"a","username":"u","email":"e","fullName":"Somebody","collections":[{"id":"c","title":"Work","items":[{"item":"one"}]}],
         "extensions":[{"name":"other.example/x","keep":[null,true,false,-0.5e+10,"\u00e9\ud83d\ude00\n\t\"\\/"]}],
         "items":[{"id":"one","title":"T","future":{"deep":[1,2]},"credentials":[{"type":"something-new","value":"v"}]}]}]}""";

    private void test_round_trip () {
        try {
            var first = ItemSnapshot.from_cxf (RICH);
            var written = first.to_cxf (100);
            var second = ItemSnapshot.from_cxf (written);

            assert_true (first.equivalent_to (second));
            assert_true (second.equivalent_to (first));
            assert_cmpstr (second.to_cxf (100), CompareOperator.EQ, written);

            assert_true (written.contains ("something-new"));
            assert_true (written.contains ("other.example/x"));
            assert_true (written.contains ("-0.5e+10"));
            assert_true (written.contains ("Somebody"));
            assert_true (written.contains ("\"Work\""));

            // an empty extensions array is not left behind
            var plain = ItemSnapshot.from_cxf (snapshot ({ item ("one", 1) }).to_cxf (1));
            assert_null (plain.accounts[0].account.get ("extensions"));
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_unsupported () {
        string[] documents = {
            "not json",
            "[]",
            """{"accounts":[]}""",
            """{"version":{"major":2},"accounts":[]}""",
            """{"version":{"major":1},"accounts":{}}""",
            """{"version":{"major":1},"accounts":[1]}""",
            """{"version":{"major":1},"accounts":[{"items":[]}]}""",
            """{"version":{"major":1},"accounts":[{"id":"a"},{"id":"a"}]}""",
            """{"version":{"major":1},"accounts":[{"id":"a","items":[1]}]}""",
            """{"version":{"major":1},"accounts":[{"id":"a","items":[{"id":"x"},{"id":"x"}]}]}"""
        };

        foreach (var document in documents) {
            try {
                ItemSnapshot.from_cxf (document);
                Test.message ("accepted: %s", document);
                Test.fail ();
            } catch (CxfError e) {
                assert_true (e is CxfError.UNSUPPORTED);
            }
        }
    }

    private void test_json () {
        string[] good = {
            "null", "true", "false", "0", "-12", "3.25", "1e9", "\"\"", "[]", "{}", "[1,[2,{\"a\":[]}]]", " { \"a\" : 1 } "
        };
        string[] bad = {
            "", "nul", "01", "1.", "+1", "\"", "\"\\x\"", "[1,]", "{\"a\"}", "{a:1}", "{} {}", "[", "\"\n\""
        };

        foreach (var text in good) {
            try {
                var value = JsonValue.parse (text);
                assert_true (value.equals (JsonValue.parse (value.to_json ())));
                assert_true (value.equals (value.copy ()));
            } catch (JsonValueError e) {
                Test.message ("rejected: %s", text);
                Test.fail ();
            }
        }

        foreach (var text in bad) {
            try {
                JsonValue.parse (text);
                Test.message ("accepted: %s", text);
                Test.fail ();
            } catch (JsonValueError e) {
            }
        }
    }

    private void test_merge () {
        var local = snapshot ({ item ("same", 5, "local"), item ("older", 1, "local"), item ("mine", 1) });
        var remote = snapshot ({ item ("same", 5, "remote"), item ("older", 2, "remote"), item ("theirs", 1) });

        try {
            local.accounts.add (new StoredAccount ("a", 1, JsonValue.parse ("""{"id":"a","username":"local"}""")));
            local.accounts.add (new StoredAccount ("b", 5, JsonValue.parse ("""{"id":"b","username":"local"}""")));
            remote.accounts.add (new StoredAccount ("a", 2, JsonValue.parse ("""{"id":"a","username":"remote"}""")));
            remote.accounts.add (new StoredAccount ("b", 5, JsonValue.parse ("""{"id":"b","username":"remote"}""")));
            remote.accounts.add (new StoredAccount ("c", 0, JsonValue.parse ("""{"id":"c"}""")));
        } catch (Error e) {
            Test.fail ();
        }

        var merged = ItemSnapshot.merge (local, remote, 1000);
        var titles = new StringBuilder ();

        foreach (var stored in merged.items) {
            titles.append ("%s=%s;".printf (stored.item.member_text ("id"), stored.item.member_text ("title")));
        }

        assert_cmpstr (titles.str, CompareOperator.EQ, "same=local;older=remote;mine=title;theirs=title;");
        assert_cmpint (merged.accounts.size, CompareOperator.EQ, 3);
        assert_cmpstr (merged.accounts[0].account.member_text ("username"), CompareOperator.EQ, "remote");
        assert_cmpstr (merged.accounts[1].account.member_text ("username"), CompareOperator.EQ, "local");
        assert_false (merged.equivalent_to (local));
        assert_true (merged.equivalent_to (ItemSnapshot.merge (merged, remote, 1000)));
    }

    private void test_tombstones () {
        var now = (int64) 200 * 24 * 3600 * 1000;
        var recent = now - 1000;
        var local = snapshot ({ item ("deleted-there", recent - 10), item ("edited-after", recent + 10) });
        var remote = new ItemSnapshot ();
        remote.deleted["item:deleted-there"] = recent;
        remote.deleted["item:edited-after"] = recent;
        remote.deleted["item:ancient"] = 1;

        var merged = ItemSnapshot.merge (local, remote, now);

        assert_cmpint (merged.items.size, CompareOperator.EQ, 1);
        assert_cmpstr (merged.items[0].key, CompareOperator.EQ, "item:edited-after");
        assert_cmpint (merged.deleted.size, CompareOperator.EQ, 1);
        assert_true (merged.deleted["item:deleted-there"] == recent);
    }

    private void test_tombstones_alone () {
        var only = new ItemSnapshot ();
        assert_true (only.is_empty);
        only.deleted["item:x"] = 7;
        assert_false (only.is_empty);

        try {
            var back = ItemSnapshot.from_cxf (only.to_cxf (1));

            assert_cmpint (back.accounts.size, CompareOperator.EQ, 1);
            assert_cmpint (back.items.size, CompareOperator.EQ, 0);
            assert_true (back.deleted["item:x"] == 7);
        } catch (Error e) {
            Test.fail ();
        }
    }

    private void test_store () {
        try {
            var dir = DirUtils.make_tmp ("mauborgne-items-XXXXXX");
            var path = Path.build_filename (dir, "items.bin");
            var key = new MemoryKey ();
            var store = new EncryptedItemStore (path, key);

            assert_true (store.load ().is_empty);
            store.save (snapshot ({ item ("one", 1, "very secret title") }));

            uint8[] on_disk;
            FileUtils.get_data (path, out on_disk);
            var haystack = Base64.encode (on_disk);
            assert_false (haystack.contains (Base64.encode ("very secret".data).substring (0, 12)));

            assert_cmpint (store.load ().items.size, CompareOperator.EQ, 1);

            // applying keeps what is newer here
            store.apply (snapshot ({ item ("one", 0, "stale"), item ("two", 1) }));
            var loaded = store.load ();
            assert_cmpint (loaded.items.size, CompareOperator.EQ, 2);
            assert_cmpstr (loaded.items[0].item.member_text ("title"), CompareOperator.EQ, "very secret title");

            // without its key, or altered, the file is neither read nor replaced
            var good = key.key;
            key.key = null;
            assert_true (refuses (store));

            try {
                store.save (new ItemSnapshot ());
                Test.fail ();
            } catch (ItemStoreError e) {
            }

            key.key = Mauborgne.CloudCrypto.new_backup_key ();
            assert_true (refuses (store));
            key.key = good;
            assert_cmpint (store.load ().items.size, CompareOperator.EQ, 2);

            var memory = new MemoryItemStore ();
            assert_true (memory.load ().is_empty);
            memory.apply (loaded);
            assert_cmpint (memory.load ().items.size, CompareOperator.EQ, 2);
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private bool refuses (ItemStore store) {
        try {
            store.load ();
            return false;
        } catch (Error e) {
            return true;
        }
    }

    private void test_keyring_key () {
        try {
            var key = new KeyringItemStoreKey ();
            var value = Mauborgne.CloudCrypto.new_backup_key ();
            key.save (value);
            assert_cmpstr (Base64.encode (key.load ()), CompareOperator.EQ, Base64.encode (value));
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_counted () {
        try {
            var items = ItemSnapshot.from_cxf ("""{"version":{"major":1},"accounts":[{"id":"a","items":[
                {"id":"1","credentials":[{"type":"passkey","rpId":"a","credentialId":"b"}]},
                {"id":"2","credentials":[{"type":"basic-auth"}]},
                {"id":"3","credentials":[{"type":"totp"}]},
                {"id":"4"}]}]}""");

            assert_cmpstr (CloudBackupFlow.counted (3, items), CompareOperator.EQ, "3 passcodes, 1 passkey and 2 other items");
            assert_cmpstr (CloudBackupFlow.counted (1, new ItemSnapshot ()), CompareOperator.EQ, "1 passcode");
            assert_cmpstr (CloudBackupFlow.counted (0, new ItemSnapshot ()), CompareOperator.EQ, "0 passcodes");
            assert_cmpstr (CloudBackupFlow.counted (0, items), CompareOperator.EQ, "1 passkey and 2 other items");
        } catch (Error e) {
            Test.fail ();
        }
    }
}
