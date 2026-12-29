/**
 * What apps may do without asking (Orbylis only), and a log of recent requests. Neither holds a secret.
 */
namespace Right {
    public const string PASSWORDS_READ = "passwords-read";
    public const string PASSWORDS_SAVE = "passwords-save";
    public const string PASSKEYS = "passkeys";

    public const string[] ALL = { PASSWORDS_READ, PASSWORDS_SAVE, PASSKEYS };

    public string words (string right) {
        switch (right) {
            case PASSWORDS_READ:
                return _("Read your passwords");
            case PASSWORDS_SAVE:
                return _("Save new passwords");
            default:
                return _("Use and create passkeys");
        }
    }
}

public class Grant : Object {
    public string app_id { get; construct; }
    public string name { get; construct; }
    public string[] rights;

    public Grant (string app_id, string name, owned string[] rights) {
        Object (app_id: app_id, name: name);
        this.rights = (owned) rights;
    }
}

public class Activity : Object {
    public int64 time { get; construct; }
    public string who { get; construct; }
    public string what { get; construct; }
    public string site { get; construct; }
    public bool allowed { get; construct; }

    public Activity (int64 time, string who, string what, string site, bool allowed) {
        Object (time: time, who: who, what: what, site: site, allowed: allowed);
    }
}

public class AccessList : Object {

    private const int LOG_LIMIT = 200;

    private string grants_path;
    private string log_path;

    public signal void changed ();

    public AccessList (string? directory = null) {
        var folder = directory ?? Environment.get_user_data_dir ();
        DirUtils.create_with_parents (folder, 0700);
        grants_path = Path.build_filename (folder, "access.ini");
        log_path = Path.build_filename (folder, "activity.json");
    }

    private KeyFile read () {
        var file = new KeyFile ();

        try {
            file.load_from_file (grants_path, KeyFileFlags.NONE);
        } catch (Error e) {
            // missing or unreadable is nothing granted
            return new KeyFile ();
        }

        return file;
    }

    public bool allows (string app_id, string right) {
        try {
            return right in read ().get_string_list (app_id, "rights");
        } catch (KeyFileError e) {
            return false;
        }
    }

    public Gee.List<Grant> grants () {
        var result = new Gee.ArrayList<Grant> ();
        var file = read ();

        foreach (var app_id in file.get_groups ()) {
            try {
                result.add (new Grant (app_id, file.get_string (app_id, "name"), file.get_string_list (app_id, "rights")));
            } catch (KeyFileError e) {
                warning ("Ignoring a damaged permission for %s", app_id);
            }
        }

        return result;
    }

    public void grant (string app_id, string name, string[] rights) throws Error {
        var file = read ();
        string[] held = {};

        try {
            held = file.get_string_list (app_id, "rights");
        } catch (KeyFileError e) {
            // nothing yet
        }

        foreach (var right in rights) {
            if (!(right in held)) {
                held += right;
            }
        }

        file.set_string (app_id, "name", name);
        file.set_string_list (app_id, "rights", held);
        file.save_to_file (grants_path);
        changed ();
    }

    public void revoke (string app_id) throws Error {
        var file = read ();

        if (file.has_group (app_id)) {
            file.remove_group (app_id);
            file.save_to_file (grants_path);
            changed ();
        }
    }

    private JsonValue read_log () {
        try {
            string text;
            FileUtils.get_contents (log_path, out text);
            var log = JsonValue.parse (text);

            if (log.kind == JsonValue.Kind.ARRAY) {
                return log;
            }
        } catch (Error e) {
            // missing or damaged: start again
        }

        return new JsonValue.array ();
    }

    public void record (string who, string what, string site, bool allowed) {
        var log = read_log ();
        var entry = new JsonValue.object ();
        entry.set ("time", new JsonValue.from_int (new DateTime.now_utc ().to_unix ()));
        entry.set ("who", new JsonValue.from_string (who));
        entry.set ("what", new JsonValue.from_string (what));
        entry.set ("site", new JsonValue.from_string (site));
        entry.set ("allowed", new JsonValue.from_bool (allowed));
        log.elements.add (entry);

        while (log.elements.size > LOG_LIMIT) {
            log.elements.remove_at (0);
        }

        try {
            FileUtils.set_contents_full (log_path, log.to_json (), -1, FileSetContentsFlags.CONSISTENT, 0600);
        } catch (FileError e) {
            warning ("Could not write the activity log: %s", e.message);
        }

        changed ();
    }

    /** Newest first. */
    public Gee.List<Activity> recent () {
        var result = new Gee.ArrayList<Activity> ();

        var log = read_log ();

        foreach (var entry in log.elements) {
            var allowed = entry.get ("allowed");
            result.insert (0, new Activity (entry.member_int ("time"), entry.member_text ("who") ?? "",
                                            entry.member_text ("what") ?? "", entry.member_text ("site") ?? "",
                                            allowed != null && allowed.to_json () == "true"));
        }

        return result;
    }
}
