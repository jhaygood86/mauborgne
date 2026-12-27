/** Cloud Backup for requests from other apps: in the main window when there is one, on its own when not. */
public class AppCloudGate : Object, CloudGate {

    private const int64 REFRESH_EVERY_US = 60 * TimeSpan.SECOND;
    private const uint REFRESH_WAIT_SECONDS = 10;

    public weak Gtk.Application application { get; construct; }
    private ItemStore items;
    private int64 refreshed = 0;

    public AppCloudGate (Gtk.Application application, ItemStore items) {
        Object (application: application);
        this.items = items;
    }

    public bool can_offer () {
        var settings = app_settings ();

        return settings != null
            && !settings.get_boolean ("cloud-offer-declined")
            && !settings.get_boolean ("cloud-sync-enabled")
            && settings.get_string ("cloud-last-backup-id") == ""
            && settings.get_string ("cloud-last-items-id") == "";
    }

    public void decline () {
        var settings = app_settings ();

        if (settings != null) {
            settings.set_boolean ("cloud-offer-declined", true);
        }
    }

    public async void set_up () {
        application.activate ();
        var window = application.active_window as Mauborgne.MainWindow;

        if (window != null) {
            yield window.cloud_flow.show ();
        }
    }

    public async void refresh () {
        if (!sync_on () || (refreshed != 0 && get_monotonic_time () - refreshed < REFRESH_EVERY_US)) {
            return;
        }

        refreshed = get_monotonic_time ();

        bool waiting = true;
        uint limit = 0;

        limit = Timeout.add_seconds (REFRESH_WAIT_SECONDS, () => {
            limit = 0;
            waiting = false;
            refresh.callback ();
            return Source.REMOVE;
        });

        sync.begin ((obj, res) => {
            sync.end (res);

            if (waiting) {
                waiting = false;
                Source.remove (limit);
                Idle.add (refresh.callback);
            }
        });

        yield;
    }

    public void push () {
        if (sync_on ()) {
            sync.begin ();
        }
    }

    private bool sync_on () {
        var settings = app_settings ();

        return settings != null && settings.get_boolean ("cloud-sync-enabled");
    }

    private Settings? app_settings () {
        var source = SettingsSchemaSource.get_default ();

        return source != null && source.lookup (application.application_id, true) != null
            ? new Settings (application.application_id)
            : null;
    }

    private async void sync () {
        var app = application;
        app.hold ();

        var window = app.active_window as Mauborgne.MainWindow;
        var service = window != null ? window.cloud_flow.sync : headless ();
        yield service.sync_now ();

        app.release ();
    }

    /* made for one sync at a time, so that it is gone before a window brings its own */
    private CloudSyncService headless () {
        var licenses = new LicenseService (new NoBrowser (), new KeyringLicenseStore ());
        var cloud = new CloudBackupService (Mauborgne.OpaqueFactory.create (), licenses);

        return new CloudSyncService (cloud, OneTimePadLibrary.get_default (), new GSettingsCloudSettings (app_settings ()),
                                     new KeyringSyncPasswordStore (), items);
    }

    /* a sync never signs in; with a license that has run out it pauses until a window can */
    private class NoBrowser : Object, AuthorizationBrowser {
        public async AuthorizationCallback authorize (BuildAuthorizeUrl build_url) throws Error {
            throw new LicenseSignInError.CANCELLED ("There is no window to sign in with");
        }
    }
}
