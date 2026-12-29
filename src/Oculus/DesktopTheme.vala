/**
 * The desktop's theme: "watson", "stained-glass" or "tokyo". Read through the settings portal, as Marble does, and
 * followed as it changes. A desktop without the setting is Watson.
 */
public class Mauborgne.DesktopTheme : Object {

    public const string WATSON = "watson";
    public const string STAINED_GLASS = "stained-glass";
    public const string TOKYO = "tokyo";

    private const string NAMESPACE = "io.elementary.settings-daemon.interface";

    private static DesktopTheme? shared = null;
    private DBusProxy? portal = null;

    public string name { get; set; default = WATSON; }

    public static DesktopTheme get_default () {
        if (shared == null) {
            shared = new DesktopTheme ();
        }

        return shared;
    }

    /** What the elementary stylesheet of a theme is named after its accent. */
    public static string suffix (string theme) {
        switch (theme) {
        case STAINED_GLASS:
            return "-glass";
        case TOKYO:
            return "-tokyo";
        default:
            return "";
        }
    }

    construct {
        try {
            portal = new DBusProxy.for_bus_sync (
                BusType.SESSION, DBusProxyFlags.DO_NOT_LOAD_PROPERTIES, null, "org.freedesktop.portal.Desktop",
                "/org/freedesktop/portal/desktop", "org.freedesktop.portal.Settings");
            portal.g_signal.connect (setting_changed);
            var reply = portal.call_sync ("Read", new Variant ("(ss)", NAMESPACE, "theme"), DBusCallFlags.NONE, 1000);
            follow (reply.get_child_value (0));
        } catch (Error e) {
            debug ("No theme setting to follow: %s", e.message);
        }
    }

    /* Read wraps the value twice, the signal once */
    private void follow (Variant value) {
        var inner = value;

        while (inner.is_of_type (VariantType.VARIANT)) {
            inner = inner.get_variant ();
        }

        if (inner.is_of_type (VariantType.STRING)) {
            name = inner.get_string ();
        }
    }

    private void setting_changed (string? sender, string signal_name, Variant parameters) {
        if (signal_name == "SettingChanged" && parameters.get_child_value (0).get_string () == NAMESPACE
            && parameters.get_child_value (1).get_string () == "theme") {
            follow (parameters.get_child_value (2));
        }
    }
}
