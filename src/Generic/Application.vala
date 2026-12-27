/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2021 Justin Haygood <jhaygood86@gmail.com>
 */

public class MauborgneApp : Adw.Application {

    public MauborgneApp () {
        Object (
            application_id: "io.github.jhaygood86.mauborgne",
            flags: ApplicationFlags.DEFAULT_FLAGS
        );
    }

    private CredentialHost? credentials = null;
    private Mauborgne.DarkStyle dark_style;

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

    protected override void startup () {
        base.startup ();

        var display = Gdk.Display.get_default ();

        Gtk.IconTheme.get_for_display (display).add_resource_path ("/io/github/jhaygood86/mauborgne/");

        var css_provider = new Gtk.CssProvider ();
        css_provider.load_from_resource ("/io/github/jhaygood86/mauborgne/application.css");
        Gtk.StyleContext.add_provider_for_display (display, css_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

        // libadwaita follows the system's light or dark preference; the brand palette follows libadwaita
        dark_style = new Mauborgne.DarkStyle (display, "/io/github/jhaygood86/mauborgne/application-dark.css",
                                              Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        var style = Adw.StyleManager.get_default ();
        style.notify["dark"].connect (() => dark_style.dark = style.dark);
        dark_style.dark = style.dark;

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
    }

    protected override void activate () {
        var main_window = active_window;

        if (main_window == null) {
            main_window = new Mauborgne.MainWindow (this);
        }

        main_window.present ();
    }
}
