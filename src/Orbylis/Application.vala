/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2021 Justin Haygood <jhaygood86@gmail.com>
 */

public class MauborgneApp : Gtk.Application {

    public MauborgneApp () {
        Object (
            application_id: "io.github.jhaygood86.mauborgne",
            flags: ApplicationFlags.DEFAULT_FLAGS
        );
    }

    private CredentialHost? credentials = null;
    private Gtk.CssProvider? dark_stylesheet = null;
    private Gtk.CssProvider[] brand_styles = {};

    private void update_style () {
        use_stylesheet ();
        use_brand_style ();
    }

    /** The brand's own styles for the theme and the light or dark preference, later ones winning. */
    private void use_brand_style () {
        var display = Gdk.Display.get_default ();
        var theme = Mauborgne.DesktopTheme.get_default ().name;
        var dark = Gtk.Settings.get_default ().gtk_interface_color_scheme == Gtk.InterfaceColorScheme.DARK;
        var colours = theme == Mauborgne.DesktopTheme.TOKYO ? "orbylis-tokyo" : "orbylis-watson";
        string[] sheets = { "orbylis", colours };

        if (dark) {
            sheets += colours + "-dark";
        }

        if (theme == Mauborgne.DesktopTheme.STAINED_GLASS) {
            sheets += "orbylis-glass";
        }

        foreach (var provider in brand_styles) {
            Gtk.StyleContext.remove_provider_for_display (display, provider);
        }

        brand_styles = {};

        foreach (var sheet in sheets) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_resource ("/io/github/jhaygood86/mauborgne/application-%s.css".printf (sheet));
            // one above the application's: Marble.Brand adds its colour at that level later, and would otherwise take
            // the header bars' shading with it
            Gtk.StyleContext.add_provider_for_display (display, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
            brand_styles += provider;
        }
    }

    construct {
        // started by D-Bus for another app, stay a while for its next request
        inactivity_timeout = 30000;
    }

    protected override bool dbus_register (DBusConnection connection, string object_path) throws Error {
        base.dbus_register (connection, object_path);
        credentials = new CredentialHost (this, connection, new Mauborgne.DialogPrompter (this),
                                          EncryptedItemStore.get_default (), null,
                                          new AppCloudGate (this, EncryptedItemStore.get_default ()));

        return true;
    }

    protected override void dbus_unregister (DBusConnection connection, string object_path) {
        if (credentials != null) {
            credentials.close ();
            credentials = null;
        }

        base.dbus_unregister (connection, object_path);
    }

    private void use_stylesheet () {
        var name = stylesheet_for (Granite.Settings.get_default ().accent_color,
                                   Mauborgne.DesktopTheme.get_default ().name);
        Gtk.Settings.get_default ().gtk_theme_name = name;

        // GTK only picks a theme's dark half from a deprecated setting, so lay it over the light one ourselves
        var display = Gdk.Display.get_default ();

        if (dark_stylesheet != null) {
            Gtk.StyleContext.remove_provider_for_display (display, dark_stylesheet);
            dark_stylesheet = null;
        }

        if (Gtk.Settings.get_default ().gtk_interface_color_scheme == Gtk.InterfaceColorScheme.DARK) {
            dark_stylesheet = new Gtk.CssProvider ();
            dark_stylesheet.load_named (name, "dark");
            Gtk.StyleContext.add_provider_for_display (display, dark_stylesheet, Gtk.STYLE_PROVIDER_PRIORITY_SETTINGS);
        }
    }

    // The elementary stylesheet of the desktop's theme whose accent is nearest to the person's, as Orbylis Mail picks it
    internal static string stylesheet_for (Gdk.RGBA? accent, string theme = Mauborgne.DesktopTheme.WATSON) {
        const string[] NAMES = { "blueberry", "strawberry", "orange", "banana", "lime", "mint",
                                 "grape", "bubblegum", "cocoa", "slate", "latte" };
        const uint32[] COLORS = { 0x3689e6, 0xed5353, 0xffa154, 0xf9c440, 0x68b723, 0x28bca3,
                                  0xa56de2, 0xde3e80, 0x8a715e, 0x667885, 0xe7c591 };
        int best = 0;
        double best_distance = double.MAX;

        for (int i = 0; accent != null && i < NAMES.length; i++) {
            double red = accent.red * 255 - ((COLORS[i] >> 16) & 0xff);
            double green = accent.green * 255 - ((COLORS[i] >> 8) & 0xff);
            double blue = accent.blue * 255 - (COLORS[i] & 0xff);
            double distance = red * red + green * green + blue * blue;

            if (distance < best_distance) {
                best_distance = distance;
                best = i;
            }
        }

        return "io.elementary.stylesheet." + NAMES[best] + Mauborgne.DesktopTheme.suffix (theme);
    }

    private bool offering_backup = false;

    /* What was already saved is sealed only after a backup has been offered, which takes a window to ask in. */
    private async void seal_saved () {
        if (offering_backup) {
            return;
        }

        var vault = Vault.get_default ();
        var library = OneTimePadLibrary.get_default ();

        if (VaultMigration.backup_due (vault, library, EncryptedItemStore.get_default ())) {
            Mauborgne.MainWindow? window = null;

            foreach (var open_window in get_windows ()) {
                window = window ?? open_window as Mauborgne.MainWindow;
            }

            if (window == null) {
                return;
            }

            offering_backup = true;
            var choice = yield Mauborgne.CloudUi.offer_backup (window);
            vault.backup_offered = true;

            if (choice == Mauborgne.CloudUi.BackupOffer.CLOUD_BACKUP) {
                yield window.cloud_flow.show ();
            } else if (choice == Mauborgne.CloudUi.BackupOffer.EXPORT) {
                yield library.export_all (window);
            }

            offering_backup = false;
        }

        yield VaultMigration.run (Vault.get_default (), OneTimePadLibrary.get_default (), new KeyringItemStoreKey (),
                                  new KeyringSyncPasswordStore ());
    }

    protected override void startup () {
        base.startup ();

        Granite.init ();

        // Granite.init swaps the elementary stylesheet for an empty one; widgets get their shape and padding from it, so
        // update_style puts it back
        Granite.Settings.get_default ().notify["accent-color"].connect (use_stylesheet);

        var display = Gdk.Display.get_default ();

        Gtk.IconTheme.get_for_display (display).add_resource_path ("/io/github/jhaygood86/mauborgne/");

        // Granite keeps this in step with the system's light or dark preference
        var gtk_settings = Gtk.Settings.get_default ();
        gtk_settings.notify["gtk-interface-color-scheme"].connect (update_style);
        Mauborgne.DesktopTheme.get_default ().notify["name"].connect (update_style);
        update_style ();

        // what was saved before the vault is sealed once its key is here
        Vault.get_default ().opened.connect (() => seal_saved.begin ());
        seal_saved.begin ();

        var quit_action = new SimpleAction ("quit", null);
        // closing the windows first lets them finish what they were doing
        quit_action.activate.connect (() => {
            foreach (var window in get_windows ().copy ()) {
                window.close ();
            }

            quit ();
        });
        add_action (quit_action);

        set_accels_for_action ("app.quit", { "<Control>q" });
        set_accels_for_action ("window.close", { "<Control>w" });
        set_accels_for_action ("win.add-setup-key", { "<Control>n" });
    }

    protected override void activate () {
        var main_window = active_window;

        if (main_window == null) {
            main_window = new Mauborgne.MainWindow (this);
        }

        main_window.present ();
        seal_saved.begin ();
    }
}
