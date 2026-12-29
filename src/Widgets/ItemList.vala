/** The sidebar list of passkeys or passwords, and of everything that matches a search. */
public class Mauborgne.ItemList : Gtk.Box {

    /** A PasswordEntry, a PasskeyEntry or a OneTimePad. */
    public signal void chosen (Object entry);

    private Gtk.ListBox list;
    private Gtk.Label empty;
    private bool filling = false;

    construct {
        orientation = Gtk.Orientation.VERTICAL;

        list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.SINGLE
        };
        list.add_css_class ("navigation-sidebar");
        list.add_css_class ("pst-items");
        list.row_selected.connect ((row) => {
            if (row != null && !filling) {
                chosen (row.get_data<Object> ("entry"));
            }
        });

        list.row_activated.connect ((row) => chosen (row.get_data<Object> ("entry")));

        empty = new Gtk.Label ("") {
            wrap = true,
            margin_top = 24,
            margin_start = 12,
            margin_end = 12,
            justify = Gtk.Justification.CENTER
        };

        var column = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        column.append (empty);
        column.append (list);

        append (new Gtk.ScrolledWindow () {
            child = column,
            vexpand = true,
            hscrollbar_policy = Gtk.PolicyType.NEVER
        });
    }

    /** What tells two entries apart, across reloads. */
    public static string id_of (Object entry) {
        if (entry is PasswordEntry) {
            var password = (PasswordEntry) entry;
            return "password\n%s\n%d".printf (password.key, password.position);
        }

        if (entry is PasskeyEntry) {
            return "passkey\n" + ((PasskeyEntry) entry).credential_id;
        }

        return "passcode\n" + ((OneTimePad) entry).identity;
    }

    public static string title_of (Object entry) {
        if (entry is PasswordEntry) {
            return ((PasswordEntry) entry).title;
        }

        if (entry is PasskeyEntry) {
            return ((PasskeyEntry) entry).rp_id;
        }

        var pad = (OneTimePad) entry;
        var issuer = OneTimePadLibrary.get_default ().get_issuer_display_name (pad.issuer);

        return issuer != "" ? issuer : pad.account_name_display;
    }

    public static string subtitle_of (Object entry) {
        if (entry is PasswordEntry) {
            return ((PasswordEntry) entry).username;
        }

        if (entry is PasskeyEntry) {
            var passkey = (PasskeyEntry) entry;
            return passkey.username != "" ? passkey.username : passkey.display_name;
        }

        return ((OneTimePad) entry).account_name_display;
    }

    /** By title then user name, keeping only what matches the query. */
    public static Gee.List<Object> matching (Gee.Collection<Object> entries, string query) {
        var wanted = query.strip ().casefold ();
        var result = new Gee.ArrayList<Object> ();

        foreach (var entry in entries) {
            if (wanted == "" || title_of (entry).casefold ().contains (wanted)
                || subtitle_of (entry).casefold ().contains (wanted)) {
                result.add (entry);
            }
        }

        result.sort ((a, b) => {
            var order = title_of (a).casefold ().collate (title_of (b).casefold ());
            return order != 0 ? order : subtitle_of (a).casefold ().collate (subtitle_of (b).casefold ());
        });

        return result;
    }

    /** Fills the list with one group, or several under their headings. */
    public void fill (string[] headings, Gee.List<Gee.List<Object>> groups, string? selected, string nothing) {
        filling = true;
        list.remove_all ();
        var count = 0;

        for (int i = 0; i < groups.size; i++) {
            if (headings.length > 0 && groups[i].size > 0) {
                var heading = new Gtk.Label (headings[i]) {
                    xalign = 0,
                    margin_top = 6,
                    margin_start = 6
                };
                heading.add_css_class ("heading");
                list.append (new Gtk.ListBoxRow () {
                    child = heading,
                    selectable = false,
                    activatable = false
                });
            }

            foreach (var entry in groups[i]) {
                var row = make_row (entry);
                list.append (row);
                count++;

                if (id_of (entry) == selected) {
                    list.select_row (row);
                }
            }
        }

        empty.label = nothing;
        empty.visible = count == 0;
        filling = false;
    }

    private static string short_name (string title) {
        if (!RelyingParty.is_valid_id (title)) {
            return title;
        }

        string[] labels = title.split (".");
        var first = labels[0] == "www" && labels.length > 2 ? 1 : 0;
        string name = labels[first];

        return name;
    }

    private Gtk.ListBoxRow make_row (Object entry) {
        var title = title_of (entry);
        // a website is known by its name, not by its ".com"
        var avatar = new Gtk.Label (IssuerAvatar.initials (short_name (title))) {
            valign = Gtk.Align.CENTER
        };
        avatar.add_css_class ("pst-avatar");
        avatar.add_css_class ("pst-avatar-%d".printf (IssuerAvatar.color_index (title)));

        var labels = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        labels.append (new Gtk.Label (title) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END
        });
        var subtitle = new Gtk.Label (subtitle_of (entry)) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END
        };
        subtitle.add_css_class ("caption");
        labels.append (subtitle);

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 4,
            margin_bottom = 4
        };
        box.append (avatar);
        box.append (labels);

        var row = new Gtk.ListBoxRow () {
            child = box
        };
        row.set_data<Object> ("entry", entry);

        return row;
    }
}
