/*
 * A small Secret Service on the tests' private bus, so keyring code runs for real and never touches
 * the user's keyring. It offers only "plain" sessions and one unlocked collection.
 */
namespace MockSecrets {

    public struct WireSecret {
        public ObjectPath session;
        public uint8[] parameters;
        public uint8[] value;
        public string content_type;
    }

    [DBus (name = "org.freedesktop.Secret.Item")]
    public class Item : Object {
        private weak Service service;
        internal string path;
        internal uint registration;
        internal uint8[] secret;
        internal string content_type;

        public HashTable<string, string> attributes { owned get; set; }
        public string label { owned get; set; }
        public bool locked { get { return false; } }
        public uint64 created { get; private set; default = 1; }
        public uint64 modified { get; private set; default = 1; }

        internal Item (Service service) {
            this.service = service;
        }

        public ObjectPath delete () throws DBusError, IOError {
            service.remove (this);

            return new ObjectPath ("/");
        }

        public WireSecret get_secret (ObjectPath session) throws DBusError, IOError {
            return wire (session);
        }

        public void set_secret (WireSecret secret) throws DBusError, IOError {
            this.secret = secret.value;
        }

        internal WireSecret wire (ObjectPath session) {
            return WireSecret () { session = session, parameters = {}, value = secret, content_type = content_type };
        }
    }

    [DBus (name = "org.freedesktop.Secret.Collection")]
    public class Collection : Object {
        private weak Service service;

        public ObjectPath[] items { owned get { return service.paths (null); } }
        public string label { owned get { return "Login"; } }
        public bool locked { get { return false; } }
        public uint64 created { get { return 1; } }
        public uint64 modified { get { return 1; } }

        internal Collection (Service service) {
            this.service = service;
        }

        public void create_item (HashTable<string, Variant> properties, WireSecret secret, bool replace,
                                 out ObjectPath item, out ObjectPath prompt) throws DBusError, IOError {
            item = service.create (properties, secret, replace);
            prompt = new ObjectPath ("/");
        }

        public ObjectPath[] search_items (HashTable<string, string> attributes) throws DBusError, IOError {
            return service.paths (attributes);
        }
    }

    [DBus (name = "org.freedesktop.Secret.Service")]
    public class Service : Object {
        private DBusConnection connection;
        private Gee.List<Item> stored = new Gee.ArrayList<Item> ();
        private int next_id = 0;

        public ObjectPath[] collections { owned get { return { new ObjectPath ("/org/freedesktop/secrets/collection/login") }; } }

        internal Service (DBusConnection connection) {
            this.connection = connection;
        }

        public void open_session (string algorithm, Variant input, out Variant output, out ObjectPath result) throws DBusError, IOError {
            if (algorithm != "plain") {
                throw new DBusError.NOT_SUPPORTED ("Only plain sessions");
            }

            output = new Variant.string ("");
            result = new ObjectPath ("/org/freedesktop/secrets/session/1");
        }

        public void search_items (HashTable<string, string> attributes, out ObjectPath[] unlocked, out ObjectPath[] locked) throws DBusError, IOError {
            unlocked = paths (attributes);
            locked = {};
        }

        public void unlock (ObjectPath[] objects, out ObjectPath[] unlocked, out ObjectPath prompt) throws DBusError, IOError {
            unlocked = objects;
            prompt = new ObjectPath ("/");
        }

        public HashTable<ObjectPath, WireSecret?> get_secrets (ObjectPath[] items, ObjectPath session) throws DBusError, IOError {
            var result = new HashTable<ObjectPath, WireSecret?> (str_hash, str_equal);

            foreach (var item in stored) {
                foreach (var path in items) {
                    if (path == item.path) {
                        result.insert (path, item.wire (session));
                    }
                }
            }

            return result;
        }

        public ObjectPath read_alias (string name) throws DBusError, IOError {
            return new ObjectPath (name == "default" ? "/org/freedesktop/secrets/collection/login" : "/");
        }

        internal ObjectPath[] paths (HashTable<string, string>? wanted) {
            ObjectPath[] result = {};

            foreach (var item in stored) {
                var matches = true;

                if (wanted != null) {
                    wanted.foreach ((name, value) => {
                        matches = matches && item.attributes.lookup (name) == value;
                    });
                }

                if (matches) {
                    result += new ObjectPath (item.path);
                }
            }

            return result;
        }

        internal ObjectPath create (HashTable<string, Variant> properties, WireSecret secret, bool replace) throws IOError {
            var attributes = new HashTable<string, string> (str_hash, str_equal);
            var given = properties.lookup ("org.freedesktop.Secret.Item.Attributes");

            if (given != null) {
                var iterator = given.iterator ();
                string name, value;

                while (iterator.next ("{ss}", out name, out value)) {
                    attributes.insert (name, value);
                }
            }

            Item? item = null;

            if (replace) {
                foreach (var candidate in stored) {
                    if (candidate.attributes.size () == attributes.size ()) {
                        var same = true;
                        attributes.foreach ((name, value) => {
                            same = same && candidate.attributes.lookup (name) == value;
                        });

                        if (same) {
                            item = candidate;
                        }
                    }
                }
            }

            if (item == null) {
                item = new Item (this);
                item.path = "/org/freedesktop/secrets/collection/login/%d".printf (++next_id);
                item.registration = connection.register_object (item.path, item);
                stored.add (item);
            }

            var label = properties.lookup ("org.freedesktop.Secret.Item.Label");
            item.label = label != null ? label.get_string () : "";
            item.attributes = attributes;
            item.secret = secret.value;
            item.content_type = secret.content_type;

            return new ObjectPath (item.path);
        }

        internal void remove (Item item) {
            connection.unregister_object (item.registration);
            stored.remove (item);
        }
    }

    /** Just enough of the settings portal for Granite to read the colour scheme without complaint. */
    [DBus (name = "org.freedesktop.portal.Settings")]
    public class PortalSettings : Object {
        [DBus (name = "version")]
        public uint32 portal_version { get { return 2; } }

        public signal void setting_changed (string ns, string key, Variant value);

        private Variant value_of (string ns, string key) throws DBusError {
            if (ns == "org.freedesktop.appearance" && key == "accent-color") {
                return new Variant ("(ddd)", -1.0, -1.0, -1.0);
            }

            if (ns == "org.freedesktop.appearance" && key == "color-scheme") {
                return new Variant.uint32 (0);
            }

            throw new DBusError.FAILED ("no such setting");
        }

        public Variant read (string ns, string key) throws DBusError, IOError {
            return new Variant.variant (value_of (ns, key));
        }

        public Variant read_one (string ns, string key) throws DBusError, IOError {
            return value_of (ns, key);
        }

        public HashTable<string, HashTable<string, Variant>> read_all (string[] namespaces) throws DBusError, IOError {
            return new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
        }
    }

    /** The background portal, which only counts what it is asked. */
    [DBus (name = "org.freedesktop.portal.Background")]
    public class PortalBackground : Object {
        [DBus (visible = false)]
        public static int requests = 0;
        [DBus (visible = false)]
        public static bool autostart_refused = false;

        public ObjectPath request_background (string parent_window, HashTable<string, Variant> options)
        throws DBusError, IOError {
            var autostart = options.lookup ("autostart");
            autostart_refused = autostart != null && !autostart.get_boolean () && options.lookup ("reason") != null;
            AtomicInt.inc (ref requests);

            return new ObjectPath ("/org/freedesktop/portal/desktop/request/mock");
        }
    }

    /** Serves on its own thread, because the code under test makes blocking calls. */
    public void start (string address) {
        var ready = new AsyncQueue<bool> ();

        new Thread<void> ("mock-secrets", () => {
            var context = new MainContext ();
            context.push_thread_default ();

            try {
                var connection = new DBusConnection.for_address_sync (address,
                    DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
                var service = new Service (connection);
                var collection = new Collection (service);

                connection.register_object ("/org/freedesktop/secrets", service);
                connection.register_object ("/org/freedesktop/secrets/collection/login", collection);
                connection.register_object ("/org/freedesktop/secrets/aliases/default", collection);
                connection.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", "org.freedesktop.secrets", (uint32) 0), null, DBusCallFlags.NONE, -1);
                connection.register_object ("/org/freedesktop/portal/desktop", new PortalSettings ());
                connection.register_object ("/org/freedesktop/portal/desktop", new PortalBackground ());
                connection.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", "org.freedesktop.portal.Desktop", (uint32) 0), null, DBusCallFlags.NONE, -1);
                ready.push (true);

                new MainLoop (context).run ();
            } catch (Error e) {
                error ("could not start the mock Secret Service: %s", e.message);
            }
        });

        ready.pop ();
    }
}
