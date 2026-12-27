/* The vault: what is sealed, what stays readable, and that nothing is written in the open or lost while locked. */
namespace VaultTests {

    public void register () {
        Test.add_func ("/vault/no_vault", test_no_vault);
        Test.add_func ("/vault/seal_and_open", test_seal_and_open);
        Test.add_func ("/vault/asking", test_asking);
        Test.add_func ("/vault/passcodes_and_migration", test_passcodes);
        Test.add_func ("/vault/system_service", test_service);
        Test.add_func ("/vault/lost_key", test_lost_key);
        Test.add_func ("/vault/backup_offer", test_backup_offer);
    }

    private void test_backup_offer () {
        var library = OneTimePadLibrary.get_default ();
        var items = new EncryptedItemStore (Path.build_filename (Environment.get_user_data_dir (), "offer.bin"),
                                            new MemoryKey ());

        // nothing to seal without a key
        assert_false (VaultMigration.backup_due (new Vault (), library, items));

        // the fixtures' passcode is there to lose: due until it has been answered
        var vault = open_vault ();
        assert_true (VaultMigration.backup_due (vault, library, items));
        assert_true (VaultMigration.backup_due (vault, library, items));
        vault.backup_offered = true;
        assert_false (VaultMigration.backup_due (vault, library, items));
    }

    private class FakeKeys : Object, VaultKeys {
        public string silent = "ok";
        public string asked = "ok";
        public int asks = 0;
        public uint8 fill = 7;

        private string answer (string given, void* key) {
            if (given == "ok") {
                Memory.set (key, fill, Vault.KEY_SIZE);
            }

            return given;
        }

        public string get_silently (void* key) {
            return answer (silent, key);
        }

        public async string get_asking (void* key) {
            asks++;
            Idle.add (get_asking.callback);
            yield;

            return answer (asked, key);
        }
    }

    private bool unlock (Vault vault) {
        var result = false;
        var waiter = new TestSupport.Waiter ();
        vault.unlock.begin ((obj, res) => {
            result = vault.unlock.end (res);
            waiter.done ();
        });
        waiter.wait ();

        return result;
    }

    private Vault open_vault (VaultState? state = null) {
        var vault = new Vault (new FakeKeys (), state);
        vault.open_silently ();

        return vault;
    }

    private void test_no_vault () {
        try {
            var keys = new FakeKeys ();
            keys.silent = "unavailable";
            var vault = new Vault (keys);
            vault.open_silently ();

            // no TPM, or the Generic edition: as it was
            assert_false (vault.has_key);
            assert_false (vault.locked);
            assert_false (vault.wants_unlock);
            assert_cmpstr (vault.seal ("secret"), CompareOperator.EQ, "secret");
            assert_cmpstr (vault.open ("secret"), CompareOperator.EQ, "secret");
            assert_true (unlock (vault));
            assert_cmpint (keys.asks, CompareOperator.EQ, 0);
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_seal_and_open () {
        try {
            var state = new MemoryVaultState ();
            var vault = open_vault (state);
            var stored = vault.seal ("secret");
            assert_true (Vault.is_sealed (stored));
            assert_false (stored.contains ("secret"));
            assert_true (state.sealed_before);
            assert_cmpstr (vault.open (stored), CompareOperator.EQ, "secret");
            assert_cmpstr (vault.open ("older"), CompareOperator.EQ, "older");

            // altered, or another key: refused
            var other_keys = new FakeKeys ();
            other_keys.fill = 8;
            var other = new Vault (other_keys, state);
            other.open_silently ();

            try {
                other.open (stored);
                Test.fail ();
            } catch (VaultError.DAMAGED e) {
            }

            // with the key gone nothing is read, and nothing is written in the open
            var shut = new Vault (null, state);
            assert_true (shut.locked);
            assert_false (unlock (shut));

            try {
                shut.open (stored);
                Test.fail ();
            } catch (VaultError.LOCKED e) {
            }

            try {
                shut.seal ("new");
                Test.fail ();
            } catch (VaultError.LOCKED e) {
            }
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }

    private void test_asking () {
        // signed in without a password: nothing is sealed yet, and asking is what lets it be
        var keys = new FakeKeys ();
        keys.silent = "locked";
        keys.asked = "denied";
        var vault = new Vault (keys);
        var opened = 0;
        vault.opened.connect (() => opened++);
        vault.open_silently ();
        assert_false (vault.locked);
        assert_true (vault.wants_unlock);
        assert_true (unlock (vault));
        assert_false (vault.has_key);
        assert_cmpstr (vault.answer, CompareOperator.EQ, "denied");

        // two at once ask once
        var again = new FakeKeys ();
        again.silent = "locked";
        var state = new MemoryVaultState ();
        state.sealed_before = true;
        var sealed_vault = new Vault (again, state);
        sealed_vault.open_silently ();
        sealed_vault.opened.connect (() => opened++);
        var answers = 0;
        var waiter = new TestSupport.Waiter ();

        for (int i = 0; i < 2; i++) {
            sealed_vault.unlock.begin ((obj, res) => {
                assert_true (sealed_vault.unlock.end (res));

                if (++answers == 2) {
                    waiter.done ();
                }
            });
        }

        waiter.wait ();
        assert_cmpint (again.asks, CompareOperator.EQ, 1);
        assert_cmpint (opened, CompareOperator.EQ, 1);
        assert_false (sealed_vault.locked);
    }

    private class MemoryKey : Object, ItemStoreKey {
        public uint8[]? key = { 1, 2, 3 };
        public int saves = 0;

        public uint8[]? load () throws Error {
            return key;
        }

        public void save (uint8[] value) throws Error {
            saves++;
        }
    }

    private void finish (TestSupport.Waiter waiter) {
        waiter.wait ();
    }

    private void test_passcodes () {
        var schema = new Secret.Schema ("io.github.jhaygood86.mauborgne", Secret.SchemaFlags.NONE,
                                        "issuer", Secret.SchemaAttributeType.STRING,
                                        "account_name", Secret.SchemaAttributeType.STRING);
        var library = OneTimePadLibrary.get_default ();
        var pad = TestSupport.make_pad (OneTimePadType.TOTP, "Vault", "migrate");
        pad.secret = TestSupport.SHA1_SECRET;

        try {
            var waiter = new TestSupport.Waiter ();
            library.add.begin (pad, (obj, res) => waiter.done ());
            finish (waiter);
            assert_cmpstr (Secret.password_lookup_sync (schema, null, "issuer", "Vault", "account_name", "migrate"),
                           CompareOperator.EQ, TestSupport.SHA1_SECRET);

            // saved before there was a vault: sealed once the key is here, and still the same code
            var state = new MemoryVaultState ();
            var vault = open_vault (state);
            Vault.set_default (vault);
            var items = new MemoryKey ();
            var sync = new MemorySyncPasswordStore ();
            sync.save ("cloud password");

            var later = TestSupport.make_pad (OneTimePadType.TOTP, "Vault", "later");
            later.secret = TestSupport.SHA1_SECRET;
            Vault.set_default (new Vault ());
            waiter = new TestSupport.Waiter ();
            library.add.begin (later, (obj, res) => waiter.done ());
            finish (waiter);
            Vault.set_default (vault);
            waiter = new TestSupport.Waiter ();
            pad.seal_stored_secret.begin ((obj, res) => waiter.done ());
            finish (waiter);

            waiter = new TestSupport.Waiter ();
            VaultMigration.run.begin (vault, library, items, sync, (obj, res) => waiter.done ());
            finish (waiter);
            var stored = Secret.password_lookup_sync (schema, null, "issuer", "Vault", "account_name", "migrate");
            assert_true (Vault.is_sealed (stored));
            assert_cmpstr (vault.open (stored), CompareOperator.EQ, TestSupport.SHA1_SECRET);
            assert_cmpint (items.saves, CompareOperator.EQ, 1);
            var second = Secret.password_lookup_sync (schema, null, "issuer", "Vault", "account_name", "later");
            assert_cmpstr (vault.open (second), CompareOperator.EQ, TestSupport.SHA1_SECRET);

            // and run again, nothing changes
            waiter = new TestSupport.Waiter ();
            VaultMigration.run.begin (vault, library, items, sync, (obj, res) => waiter.done ());
            finish (waiter);
            assert_cmpstr (Secret.password_lookup_sync (schema, null, "issuer", "Vault", "account_name", "migrate"),
                           CompareOperator.EQ, stored);

            // locked: no code, no snapshot that would look like the passcode is gone, and no new passcode
            Vault.set_default (new Vault (null, state));
            var code = "";
            waiter = new TestSupport.Waiter ();
            pad.get_otp_code.begin ((obj, res) => {
                code = pad.get_otp_code.end (res);
                waiter.done ();
            });
            finish (waiter);
            assert_cmpstr (code, CompareOperator.EQ, "Locked");

            waiter = new TestSupport.Waiter ();
            library.create_sync_snapshot.begin ((obj, res) => {
                try {
                    library.create_sync_snapshot.end (res);
                    Test.fail ();
                } catch (Error e) {
                    assert_true (e is VaultError.LOCKED);
                }

                waiter.done ();
            });
            finish (waiter);

            var refused = TestSupport.make_pad (OneTimePadType.TOTP, "Vault", "refused");
            refused.secret = TestSupport.SHA1_SECRET;
            waiter = new TestSupport.Waiter ();
            library.add.begin (refused, (obj, res) => waiter.done ());
            finish (waiter);
            assert_null (library.get_pad ("Vault", "refused"));
            assert_null (Secret.password_lookup_sync (schema, null, "issuer", "Vault", "account_name", "refused"));

            // the sync password is sealed in the keyring too, and unreadable while locked
            var passwords = new KeyringSyncPasswordStore ();
            Vault.set_default (vault);
            passwords.save ("cloud password");
            assert_cmpstr (passwords.load (), CompareOperator.EQ, "cloud password");
            var key_store = new KeyringItemStoreKey ();
            key_store.save ({ 4, 5, 6 });
            assert_cmpint (key_store.load ()[2], CompareOperator.EQ, 6);
            passwords.clear ();
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }

        Vault.set_default (null);
        var waiter = new TestSupport.Waiter ();
        library.remove.begin (pad, (obj, res) => waiter.done ());
        finish (waiter);
        var other = library.get_pad ("Vault", "later");

        if (other != null) {
            waiter = new TestSupport.Waiter ();
            library.remove.begin (other, (obj, res) => waiter.done ());
            finish (waiter);
        }
    }

    private void test_lost_key () {
        try {
            var path = Path.build_filename (DirUtils.make_tmp ("mauborgne-lost-XXXXXX"), "items.bin");
            var state = new MemoryVaultState ();
            Vault.set_default (open_vault (state));
            var store = new EncryptedItemStore (path);
            // the keyring is shared by the tests: start without a key
            new KeyringItemStoreKey ().set_aside ();
            store.save (new ItemSnapshot ());
            assert_false (store.set_aside_unreadable ());
            uint8[] before;
            FileUtils.get_data (path, out before);

            // locked is not lost: nothing moves
            Vault.set_default (new Vault (null, state));

            try {
                store.set_aside_unreadable ();
                Test.fail ();
            } catch (VaultError.LOCKED e) {
            }

            assert_true (FileUtils.test (path, FileTest.EXISTS));

            // another key, as after a reinstall
            var keys = new FakeKeys ();
            keys.fill = 8;
            var vault = new Vault (keys, state);
            vault.open_silently ();
            Vault.set_default (vault);

            try {
                store.load ();
                Test.fail ();
            } catch (VaultError.DAMAGED e) {
            }

            assert_true (store.set_aside_unreadable ());
            assert_false (FileUtils.test (path, FileTest.EXISTS));
            store.save (new ItemSnapshot ());
            store.load ();

            // the old file is still there, as it was
            var found = false;
            var folder = Dir.open (Path.get_dirname (path));
            unowned string? name;

            while ((name = folder.read_name ()) != null) {
                if (name.has_prefix ("items.bin.unreadable-")) {
                    uint8[] kept;
                    FileUtils.get_data (Path.build_filename (Path.get_dirname (path), name), out kept);
                    found = kept.length == before.length && Memory.cmp (kept, before, kept.length) == 0;
                }
            }

            assert_true (found);

            // a key left without its file does not block the next save either
            FileUtils.unlink (path);
            var third_keys = new FakeKeys ();
            third_keys.fill = 9;
            var third = new Vault (third_keys, state);
            third.open_silently ();
            Vault.set_default (third);
            assert_false (store.set_aside_unreadable ());
            store.save (new ItemSnapshot ());

            // the cloud password reads as unknown, and can be saved again
            var passwords = new KeyringSyncPasswordStore ();
            Vault.set_default (vault);
            passwords.save ("cloud password");
            Vault.set_default (third);
            assert_null (passwords.load ());
            passwords.save ("cloud password");
            assert_cmpstr (passwords.load (), CompareOperator.EQ, "cloud password");
            passwords.clear ();

            // a passcode: a backup refuses, sync leaves it out, and adding it again brings it back
            var library = OneTimePadLibrary.get_default ();
            var pad = TestSupport.make_pad (OneTimePadType.TOTP, "Vault", "lost");
            pad.secret = TestSupport.SHA1_SECRET;
            Vault.set_default (vault);
            var waiter = new TestSupport.Waiter ();
            library.add.begin (pad, (obj, res) => waiter.done ());
            waiter.wait ();
            Vault.set_default (third);

            var code = "";
            waiter = new TestSupport.Waiter ();
            pad.get_otp_code.begin ((obj, res) => {
                code = pad.get_otp_code.end (res);
                waiter.done ();
            });
            waiter.wait ();
            assert_true (code.contains ("Restore"));

            waiter = new TestSupport.Waiter ();
            library.create_sync_snapshot.begin ((obj, res) => {
                try {
                    library.create_sync_snapshot.end (res);
                    Test.fail ();
                } catch (Error e) {
                    assert_true (e is VaultError.DAMAGED);
                }

                waiter.done ();
            });
            waiter.wait ();

            waiter = new TestSupport.Waiter ();
            library.create_mergeable_snapshot.begin ((obj, res) => {
                try {
                    foreach (var sync_pad in library.create_mergeable_snapshot.end (res).pads) {
                        assert_cmpstr (sync_pad.pad.account_name, CompareOperator.NE, "lost");
                    }
                } catch (Error e) {
                    Test.fail ();
                }

                waiter.done ();
            });
            waiter.wait ();

            var again = TestSupport.make_pad (OneTimePadType.TOTP, "Vault", "lost");
            again.secret = TestSupport.SHA1_SECRET;
            waiter = new TestSupport.Waiter ();
            library.add.begin (again, (obj, res) => waiter.done ());
            waiter.wait ();
            string? secret = null;
            waiter = new TestSupport.Waiter ();
            again.lookup_secret.begin ((obj, res) => {
                try {
                    secret = again.lookup_secret.end (res);
                } catch (Error e) {
                    Test.fail ();
                }

                waiter.done ();
            });
            waiter.wait ();
            assert_cmpstr (secret, CompareOperator.EQ, TestSupport.SHA1_SECRET);
            waiter = new TestSupport.Waiter ();
            library.remove.begin (again, (obj, res) => waiter.done ());
            waiter.wait ();
            new KeyringItemStoreKey ().set_aside ();
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }

        Vault.set_default (null);
    }

    /* oculus-app-services, as far as the key goes */
    [DBus (name = "com.oculusdesktop.AppFeatures")]
    private class FakeService : Object {
        public string answer = "ok";

        public async string get_vault_key (UnixInputStream process, uint64 address, bool may_prompt) throws Error {
            assert_true (process.fd >= 0);

            if (answer == "refuse") {
                throw new IOError.PERMISSION_DENIED ("not allowed");
            }

            if (answer == "ok") {
                Memory.set ((void*) (ulong) address, 9, Vault.KEY_SIZE);
            }

            return answer;
        }
    }

    private void test_service () {
        try {
            var bus = Bus.get_sync (BusType.SESSION);
            var service = new FakeService ();
            var registration = bus.register_object ("/com/oculusdesktop/AppFeatures", service);
            var owner = Bus.own_name_on_connection (bus, "com.oculusdesktop.AppFeatures", BusNameOwnerFlags.NONE);
            var client = new DBusConnection.for_address_sync (
                Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
            var keys = new AppServicesVaultKeys (client);
            var buffer = new uint8[Vault.KEY_SIZE];

            foreach (var answer in new string[] { "ok", "denied" }) {
                service.answer = answer;
                var given = "";
                var waiter = new TestSupport.Waiter ();
                keys.get_asking.begin (buffer, (obj, res) => {
                    given = keys.get_asking.end (res);
                    waiter.done ();
                });
                waiter.wait ();
                assert_cmpstr (given, CompareOperator.EQ, answer);
            }

            assert_cmpint (buffer[31], CompareOperator.EQ, 9);

            bus.unregister_object (registration);
            Bus.unown_name (owner);

            // no such service: an older system
            var waiter = new TestSupport.Waiter ();
            var spun = false;
            Timeout.add (200, () => {
                spun = true;
                waiter.done ();
                return Source.REMOVE;
            });
            waiter.wait ();
            assert_true (spun);
            assert_cmpstr (keys.get_silently (buffer), CompareOperator.EQ, "unavailable");
        } catch (Error e) {
            Test.message ("%s", e.message);
            Test.fail ();
        }
    }
}
