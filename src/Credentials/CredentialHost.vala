/**
 * Puts the D-Bus API on the session bus under its own name, for the running app. D-Bus starts the app
 * for it, without a window, when something calls.
 */
public class CredentialHost : Object {

    private CredentialService service;
    private uint registration = 0;
    private uint name_id = 0;
    private DBusConnection connection;
    private bool asked_background = false;

    public CredentialHost (GLib.Application application, DBusConnection connection, Prompter prompter,
                           ItemStore items, Trust? trust = null, CloudGate? cloud = null) throws Error {
        this.connection = connection;

        var chosen = trust;

        if (chosen == null) {
#if ORBYLIS
            chosen = new AppServicesTrust ();
#else
            chosen = new PolkitTrust ();
#endif
        }

        service = new CredentialService (new CredentialStore (items), chosen, prompter, new AccessList ());
        service.cloud = cloud;
        service.started.connect (() => {
            application.hold ();
            ask_to_run_in_background ();
        });
        service.finished.connect (() => application.release ());
        registration = service.register (connection);
        name_id = Bus.own_name_on_connection (connection, CredentialService.BUS_NAME, BusNameOwnerFlags.NONE);

        items.synced.connect (() => service.notify_changed ());
        items.changed.connect (() => {
            // with no window there is no sync service to notice: the next one that runs picks this up
            var source = SettingsSchemaSource.get_default ();

            if (source != null && source.lookup (application.application_id, true) != null) {
                var settings = new Settings (application.application_id);

                if (settings.get_boolean ("cloud-sync-enabled")) {
                    settings.set_boolean ("cloud-sync-dirty", true);
                }
            }

            service.notify_changed ();
        });
    }

    /*
     * D-Bus starts the app without a window, which the desktop warns about unless the app has asked the
     * background portal. Asking is enough: it is allowed and remembered without a dialog. Once, and
     * only when another app calls, and never to start at sign-in.
     */
    private void ask_to_run_in_background () {
        if (asked_background) {
            return;
        }

        asked_background = true;

        var options = new VariantBuilder (new VariantType ("a{sv}"));
        options.add ("{sv}", "reason", new Variant.string (_("Answer apps that ask for a password or passkey")));
        options.add ("{sv}", "autostart", new Variant.boolean (false));

        connection.call.begin ("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
                               "org.freedesktop.portal.Background", "RequestBackground",
                               new Variant ("(sa{sv})", "", options), new VariantType ("(o)"),
                               DBusCallFlags.NONE, -1, null, (obj, res) => {
            try {
                connection.call.end (res);
            } catch (Error e) {
                // no such portal here: the request is answered all the same
                debug ("Could not ask to run in the background: %s", e.message);
            }
        });
    }

    public void close () {
        if (registration != 0) {
            connection.unregister_object (registration);
            registration = 0;
            Bus.unown_name (name_id);
        }
    }
}
