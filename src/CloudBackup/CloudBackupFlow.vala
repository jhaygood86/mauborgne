/**
 * Runs the Cloud Backup user flows: status, back up, restore, change password and delete,
 * and the sign-in that stands in front of all of them. All cryptography and networking lives in
 * CloudBackupService; this class only sequences dialogs around it and turns failures into
 * plain-language messages. A port of CloudBackupFlow.cs.
 */
public class CloudBackupFlow : Object {

    /** Restoring a backup older than the last one this device saw (beyond clock skew) asks first. */
    private const int64 REPLAY_TOLERANCE_SECONDS = 5 * 60;

    public Gtk.Window parent { get; construct; }
    public OneTimePadLibrary library { get; construct; }
    public CloudSettings settings { get; construct; }
    public LicenseService licenses { get; construct; }
    public CloudBackupService cloud { get; construct; }
    public CloudSyncService sync { get; construct; }
    public ItemStore items { get; construct; }

    /** Set when the user signed in while resolving a license problem, so the entry point can retry. */
    private bool signed_in = false;

    public CloudBackupFlow (Gtk.Window parent, OneTimePadLibrary library, Settings gsettings) {
        var settings = new GSettingsCloudSettings (gsettings);
        var licenses = new LicenseService (new WebViewAuthorizationBrowser (parent), new KeyringLicenseStore ());
        var cloud = new CloudBackupService (Mauborgne.OpaqueFactory.create (), licenses);
        var items = EncryptedItemStore.get_default ();
        var sync = new CloudSyncService (cloud, library, settings, new KeyringSyncPasswordStore (), items);

        Object (parent: parent, library: library, settings: settings, licenses: licenses, cloud: cloud, sync: sync, items: items);
    }

    /** With the services supplied, for tests. */
    public CloudBackupFlow.with_services (Gtk.Window parent, OneTimePadLibrary library, CloudSettings settings, LicenseService licenses,
                                          CloudBackupService cloud, CloudSyncService sync, ItemStore items) {
        Object (parent: parent, library: library, settings: settings, licenses: licenses, cloud: cloud, sync: sync, items: items);
    }

#if ORBYLIS
    public OrbylisAccounts accounts { get; set; default = new OnlineAccounts (); }

    /** Whether the account was already used for this request, so that a license that stays refused is not asked for forever. */
    private bool tried_account = false;

#endif
    public async void show () {
        var status = yield reach ();

        if (status == null) {
            return;
        }

        var menu = new CloudBackupMenuDialog (status, sync.status, sync.is_enabled);

        switch (yield menu.pick (parent)) {
            case CloudBackupChoice.BACK_UP:
                yield back_up (status);
                break;
            case CloudBackupChoice.RESTORE:
                yield restore ();
                break;
            case CloudBackupChoice.CHANGE_PASSWORD:
                yield change_password ();
                break;
            case CloudBackupChoice.DELETE:
                yield delete_backup ();
                break;
            case CloudBackupChoice.SYNC_NOW:
                yield sync_now ();
                break;
            case CloudBackupChoice.TURN_SYNC_ON:
                yield turn_sync_on ();
                break;
            case CloudBackupChoice.TURN_SYNC_OFF:
                sync.disable ();
                break;
            default:
                break;
        }
    }

    /**
     * For a person who already chose Cloud Backup: the account and license, then the cloud password, ending with sync
     * on. There is nothing to pick on the way. Returns when that is done or they give up.
     */
    public async void set_up () {
        var status = yield reach ();

        if (status == null) {
            return;
        }

        if (status.registered) {
            yield join_backup ();
        } else {
            yield start_backup ();
        }
    }

    /* Unlocks, signs in if it has to and asks how the backup stands; null if that did not work out. */
    private async CloudBackupStatus? reach () {
        CloudBackupStatus? status = null;

        // backing up and restoring both read what is saved here
        if (!(yield Vault.get_default ().unlock ())) {
            return null;
        }
#if ORBYLIS
        tried_account = false;
#endif

        do {
            signed_in = false;
            status = null;
            Error? failure = null;

            var busy = begin_busy (_("Contacting Cloud Backup…"));

            try {
                status = yield cloud.get_status ();
            } catch (Error e) {
                failure = e;
            }

            busy.done ();

            if (failure != null) {
                yield report (failure);
            }
        } while (status == null && signed_in); // a failed status because of the license: retry once signed in

        return status;
    }

    // ---- flows ---------------------------------------------------------------------------

    /* A new cloud password, and a first backup even if there is nothing to put in it yet. */
    private async void start_backup () {
        var dialog = new CloudPasswordDialog (CloudPasswordMode.CREATE, _("Create Cloud Password"), _("Turn On Sync"));

        while (yield dialog.wait_for_response (parent)) {
            var password = dialog.password;
            var busy = begin_busy (_("Encrypting and uploading…"));
            Error? failure = null;

            try {
                var snapshot = yield library.create_sync_snapshot ();
                var info = yield cloud.back_up (password, snapshot, items.load ());

                if (info.backup_id != null) {
                    remember (info.backup_id, info.updated_at);
                }

                settings.last_items_id = info.items_id;
                yield sync.enable (password, false);
            } catch (Error e) {
                failure = e;
            }

            busy.done ();

            if (failure is VaultError.DAMAGED) {
                dialog.force_close ();
                yield Mauborgne.CloudUi.show_message (parent, _("Cannot Back Up"),
                    _("Some of what is saved on this device can no longer be opened. Restore from your backup first, so it is not replaced."));
                return;
            }

            if (failure == null) {
                dialog.force_close ();
                return;
            }

            yield report (failure);
        }
    }

    /* The cloud password that is already there: sync merges the backup with what is here. */
    private async void join_backup () {
        var dialog = new CloudPasswordDialog (CloudPasswordMode.ENTER, _("Turn On Sync"), _("Turn On Sync"));

        while (yield dialog.wait_for_response (parent)) {
            var busy = begin_busy (_("Syncing…"));
            yield sync.enable (dialog.password);

            if (sync.status.state == SyncState.SYNCED) {
                var set_aside = false;

                // the password is right, so what can no longer be opened here makes way for the cloud copy
                try {
                    set_aside = items.set_aside_unreadable ();
                } catch (Error e) {
                    warning ("Could not set the stored items aside: %s", e.message);
                }

                if (set_aside) {
                    settings.last_items_id = null;
                    yield sync.sync_now ();
                }

                busy.done ();
                dialog.force_close ();

                if (set_aside) {
                    yield Mauborgne.CloudUi.show_message (parent, _("Sync Is On"),
                        _("The passwords and passkeys saved on this device before could not be opened. They were set aside, not deleted."));
                }

                return;
            }

            var failure = sync.failure;
            var text = sync.status.text;
            // "on" has to mean that it works
            sync.disable ();
            busy.done ();

            if (failure is CloudBackupError.WRONG_PASSWORD) {
                dialog.show_error (_("That cloud password is incorrect."));
            } else if (failure != null) {
                yield report (failure);
            } else {
                yield Mauborgne.CloudUi.show_message (parent, _("Sync"), text);
            }
        }
    }

    private async void back_up (CloudBackupStatus status) {
        var password = yield ask_password (
            status.registered ? CloudPasswordMode.ENTER : CloudPasswordMode.CREATE,
            status.registered ? _("Back Up") : _("Create Cloud Password"), _("Back Up"));

        if (password == null) {
            return;
        }

        SyncSnapshot snapshot;
        ItemSnapshot local_items;

        try {
            snapshot = yield library.create_sync_snapshot ();
            local_items = items.load ();
        } catch (VaultError.DAMAGED e) {
            yield Mauborgne.CloudUi.show_message (parent, _("Cannot Back Up"),
                _("Some of what is saved on this device can no longer be opened. Restore from your backup first, so it is not replaced."));
            return;
        } catch (Error e) {
            yield report (e);
            return;
        }

        if (snapshot.pads.size == 0 && local_items.items.size == 0) {
            yield Mauborgne.CloudUi.show_message (parent, _("Nothing to Back Up"), _("Add a passcode first."));
            return;
        }

        CloudBackupInfo info;
        var busy = begin_busy (_("Encrypting and uploading…"));

        try {
            info = yield cloud.back_up (password, snapshot, local_items);
        } catch (Error e) {
            busy.done ();
            yield report (e);
            return;
        }

        busy.done ();

        if (info.backup_id != null) {
            remember (info.backup_id, info.updated_at);
        }

        settings.last_items_id = info.items_id;

        var sync_note = yield turn_on_sync_after (password);

        yield Mauborgne.CloudUi.show_message (parent, _("Backed Up"),
            _("Backed up securely: %s.").printf (counted (snapshot.pads.size, local_items)) + sync_note);
    }

    private async void restore () {
        var password = yield ask_password (CloudPasswordMode.ENTER, _("Restore"), _("Restore"));

        if (password == null) {
            return;
        }

        CloudRestoreResult result;
        var download_busy = begin_busy (_("Downloading and decrypting…"));

        try {
            result = yield cloud.restore (password);
        } catch (Error e) {
            download_busy.done ();
            yield report (e);
            return;
        }

        download_busy.done ();

        if (looks_replayed (result) && !(yield Mauborgne.CloudUi.confirm (parent,
                _("Older Backup"),
                _("This backup is older than the last one this device saw. The server may have returned an outdated copy."),
                _("Restore Anyway")))) {
            return;
        }

        var busy = begin_busy (_("Restoring your passcodes…"));

        foreach (var sync_pad in result.snapshot.pads) {
            sync_pad.pad.secret = sync_pad.secret;
            yield library.add (sync_pad.pad);
        }

        var set_aside = false;

        try {
            set_aside = items.set_aside_unreadable ();
            items.apply (result.items);
        } catch (Error e) {
            busy.done ();
            yield report (e);
            return;
        }

        busy.done ();

        remember (result.backup_id, result.updated_at);
        settings.last_items_id = result.items_id;
        settings.last_items_updated_at = result.items_updated_at;

        var sync_note = yield turn_on_sync_after (password);

        if (set_aside) {
            sync_note += " " + _("The passwords and passkeys saved on this device before could not be opened. They were set aside, not deleted.");
        }

        yield Mauborgne.CloudUi.show_message (parent, _("Restored"),
            _("Restored from your backup: %s.").printf (counted (result.snapshot.pads.size, result.items)) + sync_note);
    }

    /** After a manual backup or restore the cloud and this device match, so sync starts from here. */
    private async string turn_on_sync_after (string password) {
        if (sync.is_enabled) {
            // keep the stored password in step (it may have been entered fresh)
            yield sync.enable (password, false);
            return "";
        }

        yield sync.enable (password, false);

        return " " + _("Automatic sync is on: changes now flow between your devices.");
    }

    private async void turn_sync_on () {
        var password = yield ask_password (CloudPasswordMode.ENTER, _("Turn On Sync"), _("Turn On"));

        if (password == null) {
            return;
        }

        var busy = begin_busy (_("Syncing…"));
        yield sync.enable (password);
        busy.done ();

        if (sync.status.state != SyncState.SYNCED) {
            yield Mauborgne.CloudUi.show_message (parent, _("Sync"), sync.status.text);
        }
    }

    private async void sync_now () {
        var busy = begin_busy (_("Syncing…"));
        var status = yield sync.sync_now ();
        busy.done ();

        yield Mauborgne.CloudUi.show_message (parent, _("Sync"), status.text);
    }

    private async void change_password () {
        var dialog = new CloudPasswordDialog (CloudPasswordMode.CHANGE, _("Change Cloud Password"), _("Change Password"));

        if (!(yield dialog.wait_for_response (parent))) {
            return;
        }

        var old_password = dialog.password;
        var new_password = dialog.new_password;
        dialog.force_close ();

        var busy = begin_busy (_("Changing password…"));

        try {
            yield cloud.change_password (old_password, new_password);
        } catch (Error e) {
            busy.done ();
            yield report (e);
            return;
        }

        busy.done ();

        if (sync.is_enabled) {
            // sync logs in with the stored password, which is now out of date
            sync.disable ();
        }

        yield Mauborgne.CloudUi.show_message (parent, _("Password Changed"),
            _("Your backup is now protected by the new cloud password. Turn automatic sync back on to use it."));
    }

    private async void delete_backup () {
        if (!(yield Mauborgne.CloudUi.confirm (parent,
                _("Delete Cloud Backup?"),
                _("This permanently deletes your backup and cloud password from the server. Passcodes on this device are not affected."),
                _("Delete"), true))) {
            return;
        }

        var password = yield ask_password (CloudPasswordMode.ENTER, _("Delete Cloud Backup"), _("Delete"));

        if (password == null) {
            return;
        }

        var busy = begin_busy (_("Deleting…"));

        try {
            yield cloud.delete_backup (password);
        } catch (Error e) {
            busy.done ();
            yield report (e);
            return;
        }

        busy.done ();

        sync.disable ();
        settings.last_backup_id = null;
        settings.last_backup_updated_at = 0;
        // the local copy of the items is kept
        settings.last_items_id = null;
        settings.last_items_updated_at = 0;

        yield Mauborgne.CloudUi.show_message (parent, _("Deleted"), _("Your cloud backup has been deleted."));
    }

    // ---- license sign-in -----------------------------------------------------------------

    internal string signup_url { get; set; default = Mauborgne.CloudBackupLinks.SIGNUP_URL; }

    /** Opens the sign-up page inside the app. */
    public async void open_signup () {
        var dialog = new WebPageDialog (_("Sign Up for Cloud Backup"), signup_url);
        SourceFunc resume = open_signup.callback;
        var finished = false;

        dialog.closed.connect (() => {
            if (!finished) {
                finished = true;
                resume ();
            }
        });

        dialog.present (parent);
        yield;
    }

#if ORBYLIS
    /**
     * Gets a license through the Orbylis Desktop account, falling back to the Portal's own sign-in when the account cannot
     * be used. True if a license was obtained.
     */
    internal async bool sign_in () {
        var cancellable = new Cancellable ();
        var exchange = new OrbylisSignIn (accounts, licenses, new WebViewRegistration (parent));
        Error? failure = null;

        var wait = show_wait (cancellable);
        var id = exchange.registering.connect ((shown) => {
            if (shown) {
                wait.done ();
            } else {
                wait = show_wait (cancellable);
            }
        });

        try {
            yield exchange.run (cancellable);
        } catch (Error e) {
            failure = e;
        }

        exchange.disconnect (id);
        wait.done ();

        if (failure == null) {
            return true;
        }

        // GLib reports a cancelled call as its own error, whatever the call threw
        if (cancellable.is_cancelled () || failure is LicenseSignInError.CANCELLED) {
            return false;
        }

        if (failure is OrbylisSignInError.NO_ACCOUNT) {
            if (!(yield Mauborgne.CloudUi.prompt_add_account (parent))) {
                return false;
            }

            try {
                yield accounts.open_settings (parent);
            } catch (Error e) {
                warning ("Could not open Online Accounts: %s", e.message);
                yield Mauborgne.CloudUi.show_message (parent, _("Online Accounts"),
                    _("Open System Settings, choose Online Accounts and add an Orbylis Desktop account."));
            }

            if (!(yield wait_for_account ())) {
                return false;
            }

            parent.present ();
            return yield sign_in ();
        }

        if (failure is OrbylisSignInError.USE_PORTAL) {
            debug ("Signing in on the Portal instead: %s", failure.message);
            return yield portal_sign_in ();
        }

        warning ("Sign-in with the Orbylis account failed: %s", failure.message);

        if (failure is OrbylisSignInError.TRY_LATER) {
            yield Mauborgne.CloudUi.show_message (parent, _("Can’t Sign In Right Now"), _("Please try again later."));
        } else if (exchange.needs_license) {
            if (yield Mauborgne.CloudUi.prompt_no_subscription (parent, refusal_text (failure.message))) {
                yield open_signup ();
                return yield sign_in ();
            }
        } else if (failure is OrbylisSignInError.REFUSED) {
            yield Mauborgne.CloudUi.show_message (parent, _("No Cloud Backup License"), refusal_text (failure.message));
        } else {
            yield Mauborgne.CloudUi.show_message (parent, _("Sign-In Failed"), _("We couldn’t complete sign-in. Please try again."));
        }

        return false;
    }

    /* Until the account is added, so that the person does not have to start over. */
    private async bool wait_for_account () {
        var cancellable = new Cancellable ();
        var wait = new Mauborgne.CloudUi.WaitDialog (_("Cloud Backup"),
            _("Add your Orbylis Desktop account in Online Accounts. Setup carries on by itself once it is there."));
        wait.cancelled.connect (() => cancellable.cancel ());
        wait.present (parent);
        var added = false;

        try {
            yield accounts.wait_for_account (cancellable);
            added = !cancellable.is_cancelled ();
        } catch (Error e) {
            if (!cancellable.is_cancelled ()) {
                warning ("Could not wait for an account: %s", e.message);
            }
        }

        wait.done ();

        return added;
    }

    private Mauborgne.CloudUi.WaitDialog show_wait (Cancellable cancellable) {
        var wait = new Mauborgne.CloudUi.WaitDialog (_("Cloud Backup"),
            _("Signing in with your Orbylis Desktop account. If a window asks you to allow Mauborgne, answer it there."));
        wait.cancelled.connect (() => cancellable.cancel ());
        wait.present (parent);

        return wait;
    }

    internal static string refusal_text (string reason) {
        switch (reason) {
            case "registration_required":
                return _("Your registration is not finished yet.");
            case "license_required":
                return _("Your account has no Cloud Backup license.");
            case "terms_required":
                return _("The terms have not been accepted yet.");
            default:
                return reason;
        }
    }

    private async bool portal_sign_in () {
#else
    /** Runs the sign-in. True if a license was obtained. */
    private async bool sign_in () {
#endif
        string? failure = null;
        var no_entitlement = false;

        try {
            yield licenses.sign_in ();
            return true;
        } catch (Error e) {
            if (e is LicenseSignInError.CANCELLED) {
                return false; // the user knows
            }

            no_entitlement = e is LicenseSignInError.NO_ENTITLEMENT;
            failure = e.message;
        }

        if (no_entitlement) {
            if (yield Mauborgne.CloudUi.prompt_no_subscription (parent)) {
                yield open_signup ();
            }
        } else {
            warning ("Sign-in failed: %s", failure);
            yield Mauborgne.CloudUi.show_message (parent, _("Sign-In Failed"), _("We couldn’t complete sign-in. Please try again."));
        }

        return false;
    }

    // ---- helpers -------------------------------------------------------------------------

    private async string? ask_password (CloudPasswordMode mode, string heading, string action_label) {
        var dialog = new CloudPasswordDialog (mode, heading, action_label);

        if (!(yield dialog.wait_for_response (parent))) {
            return null;
        }

        var password = dialog.password;
        dialog.force_close ();

        return password;
    }

    /** "3 passcodes, 2 passkeys and 40 other items", leaving out what there is none of. */
    public static string counted (int passcodes, ItemSnapshot items) {
        var passkeys = 0;
        var others = 0;

        foreach (var stored in items.items) {
            var credentials = stored.item.get ("credentials");
            var passkey = false;
            var totp = false;

            if (credentials != null) {
                foreach (var credential in credentials.elements) {
                    passkey = passkey || credential.member_text ("type") == "passkey";
                    totp = totp || credential.member_text ("type") == "totp";
                }
            }

            if (passkey) {
                passkeys++;
            } else if (!totp) {
                others++;
            }
        }

        string[] parts = {};

        if (passcodes > 0 || (passkeys == 0 && others == 0)) {
            parts += ngettext ("%d passcode", "%d passcodes", passcodes).printf (passcodes);
        }

        if (passkeys > 0) {
            parts += ngettext ("%d passkey", "%d passkeys", passkeys).printf (passkeys);
        }

        if (others > 0) {
            parts += ngettext ("%d other item", "%d other items", others).printf (others);
        }

        if (parts.length == 1) {
            return parts[0];
        }

        return parts.length == 2
            ? _("%s and %s").printf (parts[0], parts[1])
            : _("%s, %s and %s").printf (parts[0], parts[1], parts[2]);
    }

    private bool looks_replayed (CloudRestoreResult result) {
        return settings.last_backup_updated_at > 0
            && result.updated_at < settings.last_backup_updated_at - REPLAY_TOLERANCE_SECONDS;
    }

    private void remember (string backup_id, int64 updated_at) {
        settings.last_backup_id = backup_id;
        settings.last_backup_updated_at = updated_at;
    }

    private Mauborgne.CloudUi.BusyDialog begin_busy (string busy_text) {
        var busy = new Mauborgne.CloudUi.BusyDialog (_("Cloud Backup"), busy_text);
        busy.show_over (parent);

        return busy;
    }

    private async void report (Error e) {
        if (Mauborgne.CloudBackupErrors.should_offer_signup (e)) {
#if ORBYLIS
            // no question first: the Orbylis Desktop account on this computer is the sign-in
            if (!tried_account) {
                tried_account = true;
                signed_in = yield sign_in ();
            } else if (yield Mauborgne.CloudUi.prompt_no_subscription (parent, _("Your account has no Cloud Backup license."))) {
                yield open_signup ();
                signed_in = yield sign_in ();
            }
#else
            switch (yield Mauborgne.CloudUi.prompt_sign_in (parent, e is CloudBackupError.LICENSE_EXPIRED)) {
                case Mauborgne.CloudUi.SignInChoice.SIGN_IN:
                    signed_in = yield sign_in ();
                    break;
                case Mauborgne.CloudUi.SignInChoice.SIGN_UP:
                    yield open_signup ();
                    break;
                default:
                    break;
            }
#endif

            return;
        }

        string title, message;

        if (e is CloudBackupError.WRONG_PASSWORD) {
            title = _("Wrong Cloud Password");
            message = _("That cloud password is incorrect.");
        } else if (e is CloudBackupError.NOT_REGISTERED) {
            title = _("No Cloud Backup");
            message = _("You haven't set up Cloud Backup yet. Back up first.");
        } else if (e is CloudBackupError.NO_BACKUP) {
            title = _("No Backup Found");
            message = _("There is no backup stored yet.");
        } else if (e is CloudBackupError.TOO_MANY_ATTEMPTS) {
            title = _("Too many attempts");
            message = _("Please wait a few minutes before trying again.");
        } else if (e is CloudBackupError.TAMPERED) {
            title = _("Backup could not be verified");
            message = _("The downloaded backup failed an integrity check, so it was not restored. Try again, and contact support if it persists.");
        } else if (e is CloudBackupError.NETWORK) {
            title = _("Can't reach Cloud Backup");
            message = _("Check your internet connection and try again.");
        } else if (e is CloudBackupError.UNAVAILABLE) {
            title = _("Cloud Backup unavailable");
            message = _("Cloud Backup isn't available in this build of the app.");
        } else {
            warning ("Cloud Backup error: %s", e.message);
            title = _("Cloud Backup error");
            message = _("Something went wrong talking to Cloud Backup. Please try again.");
        }

        yield Mauborgne.CloudUi.show_message (parent, title, message);
    }
}
