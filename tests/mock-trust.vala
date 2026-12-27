/* Stand-ins for polkit and oculus-app-services on the tests' private bus, which also serves as the system bus. */
namespace MockPolkit {

    public struct Action {
        public string id;
        public string description;
        public string message;
        public string vendor;
        public string vendor_url;
        public string icon;
        public uint32 any;
        public uint32 inactive;
        public uint32 active;
        public HashTable<string, string> annotations;
    }

    public struct Subject {
        public string kind;
        public HashTable<string, Variant> details;
    }

    public struct Result {
        public bool authorized;
        public bool challenge;
        public HashTable<string, string> details;
    }

    [DBus (name = "org.freedesktop.PolicyKit1.Authority")]
    public class Exported : Object {
        internal weak Authority owner;

        public Action[] enumerate_actions (string locale) throws DBusError, IOError {
            Action[] actions = {};

            if (owner.registered) {
                actions += Action () {
                    id = PolkitTrust.ACTION, description = "", message = "", vendor = "", vendor_url = "", icon = "",
                    annotations = new HashTable<string, string> (str_hash, str_equal)
                };
            }

            return actions;
        }

        public Result check_authorization (Subject subject, string action_id, HashTable<string, string> details,
                                           uint32 flags, string cancellation_id) throws DBusError, IOError {
            owner.checked_action = action_id;
            owner.checked_flags = flags;

            return Result () {
                authorized = owner.allow && subject.kind == "system-bus-name", challenge = false,
                details = new HashTable<string, string> (str_hash, str_equal)
            };
        }
    }

    public class Authority : Object {
        public bool registered = false;
        public bool allow = true;
        public string checked_action = "";
        public uint32 checked_flags = 0;

        private DBusConnection? connection = null;
        private uint registration = 0;
        private uint name = 0;
        private Exported exported = new Exported ();

        public async void start () throws Error {
            exported.owner = this;
            connection = yield Bus.get (BusType.SYSTEM);
            registration = connection.register_object ("/org/freedesktop/PolicyKit1/Authority", exported);
            name = Bus.own_name_on_connection (connection, "org.freedesktop.PolicyKit1", BusNameOwnerFlags.NONE,
                                               () => start.callback ());
            yield;
        }

        public void stop () {
            connection.unregister_object (registration);
            Bus.unown_name (name);
        }
    }
}

namespace MockAppServices {

    [DBus (name = "com.oculusdesktop.AppServices.Error")]
    public errordomain ServiceError {
        NOT_ALLOWED
    }

    [DBus (name = "com.oculusdesktop.AppFeatures")]
    public class Exported : Object {
        internal weak Service owner;

        public void identify_caller (UnixInputStream process, out string app_id, out string name) throws ServiceError, IOError {
            owner.check ();
            owner.pid = process_of (process.fd);
            app_id = owner.answer;
            name = owner.answer != "" ? "Client" : "";
        }

        public bool verify_user () throws ServiceError, DBusError, IOError {
            owner.check ();

            return true;
        }

        /* The process a pidfd stands for */
        private static int process_of (int fd) {
            try {
                string info;
                FileUtils.get_contents ("/proc/self/fdinfo/%d".printf (fd), out info);

                foreach (var line in info.split ("\n")) {
                    if (line.has_prefix ("Pid:")) {
                        return int.parse (line.substring (4).strip ());
                    }
                }
            } catch (FileError e) {
                warning ("%s", e.message);
            }

            return 0;
        }
    }

    public class Service : Object {
        public string answer = "org.example.Client";
        public bool refuse = false;
        public int pid = 0;

        private DBusConnection? connection = null;
        private uint registration = 0;
        private uint name = 0;
        private Exported exported = new Exported ();

        internal void check () throws ServiceError {
            if (refuse) {
                throw new ServiceError.NOT_ALLOWED ("Mauborgne is not allowed to");
            }
        }

        public async void start () throws Error {
            exported.owner = this;
            connection = yield Bus.get (BusType.SYSTEM);
            registration = connection.register_object ("/com/oculusdesktop/AppFeatures", exported);
            name = Bus.own_name_on_connection (connection, "com.oculusdesktop.AppFeatures", BusNameOwnerFlags.NONE,
                                               () => start.callback ());
            yield;
        }

        public void stop () {
            connection.unregister_object (registration);
            Bus.unown_name (name);
        }
    }
}
