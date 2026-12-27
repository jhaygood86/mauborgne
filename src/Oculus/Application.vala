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

    construct {
        // started by D-Bus for another app, stay a while for its next request
        inactivity_timeout = 30000;
    }

    protected override bool dbus_register (DBusConnection connection, string object_path) throws Error {
        base.dbus_register (connection, object_path);
        credentials = new CredentialHost (this, connection, new Mauborgne.DialogPrompter (this),
                                          EncryptedItemStore.get_default ());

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

        Granite.init ();

        // the brand theme is light only, like the Windows and Android apps
        var gtk_settings = Gtk.Settings.get_default ();
        gtk_settings.gtk_interface_color_scheme = Gtk.InterfaceColorScheme.LIGHT;
        gtk_settings.notify["gtk-interface-color-scheme"].connect (() => {
            if (gtk_settings.gtk_interface_color_scheme != Gtk.InterfaceColorScheme.LIGHT) {
                gtk_settings.gtk_interface_color_scheme = Gtk.InterfaceColorScheme.LIGHT;
            }
        });

        var display = Gdk.Display.get_default ();

        Gtk.IconTheme.get_for_display (display).add_resource_path ("/io/github/jhaygood86/mauborgne/");

        var css_provider = new Gtk.CssProvider ();
        css_provider.load_from_resource ("/io/github/jhaygood86/mauborgne/application-oculus.css");
        // one above the application's: Marble.Brand adds its colour at that level later, and would otherwise take the
        // header bars' shading with it
        Gtk.StyleContext.add_provider_for_display (display, css_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1);

        var quit_action = new SimpleAction ("quit", null);
        quit_action.activate.connect (() => quit ());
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
    }
}
