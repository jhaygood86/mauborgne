/** The icon of an app that asks for something, found by its app ID or, for a program of the system, its path. */
namespace Mauborgne.AppIcon {
    public const string FALLBACK = "application-x-executable";

    /**
     * Where Flatpak exports the icons of installed apps. The Orbylis manifest gives the sandbox these and the apps
     * they link into, read only.
     */
    public string[] export_folders () {
        return {
            "/var/lib/flatpak/exports/share/icons",
            Path.build_filename (Environment.get_home_dir (), ".local/share/flatpak/exports/share/icons")
        };
    }

    public string name_for (Gtk.IconTheme theme, string app_id) {
        if (app_id == Caller.PASSKEY_SERVICE && theme.has_icon ("dialog-password")) {
            return "dialog-password";
        }

        var name = app_id.has_prefix ("/") ? Path.get_basename (app_id) : app_id;

        return theme.has_icon (name) ? name : FALLBACK;
    }

    public Gtk.Image image (string app_id, int size) {
        var theme = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ());

        foreach (var folder in export_folders ()) {
            if (!(folder in theme.get_search_path ())) {
                theme.add_search_path (folder);
            }
        }

        return new Gtk.Image.from_icon_name (name_for (theme, app_id)) {
            pixel_size = size
        };
    }
}
