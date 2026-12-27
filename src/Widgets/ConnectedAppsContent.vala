/** Which apps may use passwords and passkeys without asking, and what was asked recently. */
public class Mauborgne.ConnectedAppsContent : Gtk.Box {

    private const int SHOWN = 20;

    public AccessList access { get; construct; }
    public Trust trust { get; construct; }

    private Gtk.Label status;
    private Gtk.ListBox apps;
    private Gtk.ListBox activity;
    private ulong changed_id = 0;

    public ConnectedAppsContent (AccessList access, Trust trust) {
        Object (access: access, trust: trust, orientation: Gtk.Orientation.VERTICAL, spacing: 12);
    }

    construct {
        status = note ("");
        status.visible = false;
        append (status);

        apps = list (trust.can_remember
            ? _("No app may use your passwords or passkeys without asking.")
            : _("Every request is asked about, so no app is kept here."));
        activity = list (_("Nothing has asked yet."));

        if (trust.can_remember) {
            append (heading (_("Apps That Don't Need to Ask")));
            append (apps);
        } else {
            append (note (_("This computer cannot tell apps apart, so every request is asked about.")));
        }

        append (heading (_("Recent Requests")));
        append (new Gtk.ScrolledWindow () {
            child = activity,
            min_content_height = 200,
            hscrollbar_policy = Gtk.PolicyType.NEVER
        });

        changed_id = access.changed.connect (refresh);
        refresh ();
        check.begin ();
    }

    public override void dispose () {
        if (changed_id != 0) {
            access.disconnect (changed_id);
            changed_id = 0;
        }

        base.dispose ();
    }

    /** Says why other apps are being refused, if they are. */
    private async void check () {
        try {
            var session = yield Bus.get (BusType.SESSION);
            yield trust.identify (session, session.unique_name);
        } catch (CredentialError.UNAVAILABLE e) {
            status.label = _("Other apps cannot use your passwords: %s").printf (e.message);
            status.visible = true;
        } catch (Error e) {
            // this app is not one it has to identify
        }
    }

    private static Gtk.Label note (string value) {
        return new Gtk.Label (value) {
            wrap = true,
            max_width_chars = 44,
            xalign = 0
        };
    }

    private static Gtk.Label heading (string value) {
        var label = note (value);
        label.add_css_class ("heading");

        return label;
    }

    private static Gtk.ListBox list (string placeholder) {
        var box = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE
        };
        box.add_css_class ("boxed-list");
        var empty = note (placeholder);
        empty.margin_top = empty.margin_bottom = empty.margin_start = empty.margin_end = 12;
        box.set_placeholder (empty);

        return box;
    }

    private static Gtk.Box row (string title, string subtitle) {
        var labels = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
            hexpand = true
        };
        labels.append (note (title));
        var details = note (subtitle);
        details.add_css_class ("dim-label");
        labels.append (details);

        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 12,
            margin_end = 12
        };
        row.append (labels);

        return row;
    }

    private void refresh () {
        apps.remove_all ();
        activity.remove_all ();

        foreach (var grant in access.grants ()) {
            string[] words = {};

            foreach (var right in grant.rights) {
                words += Right.words (right);
            }

            var line = row (grant.name, string.joinv (", ", words));
            var remove = new Gtk.Button.with_label (_("Remove")) {
                valign = Gtk.Align.CENTER
            };
            var app_id = grant.app_id;
            remove.clicked.connect (() => {
                try {
                    access.revoke (app_id);
                } catch (Error e) {
                    warning ("Could not remove the permission: %s", e.message);
                }
            });
            line.prepend (AppIcon.image (grant.app_id, 32));
            line.append (remove);
            apps.append (line);
        }

        var shown = 0;

        foreach (var entry in access.recent ()) {
            if (shown++ == SHOWN) {
                break;
            }

            var when = new DateTime.from_unix_local (entry.time).format ("%x %X");
            var what = entry.site != "" ? "%s · %s".printf (entry.what, entry.site) : entry.what;
            activity.append (row ("%s — %s".printf (entry.who, what),
                                  "%s · %s".printf (when, entry.allowed ? _("Allowed") : _("Refused"))));
        }
    }
}
