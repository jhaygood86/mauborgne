/* Small dialogs the Cloud Backup flow needs, as Granite dialogs. */

namespace Mauborgne.CloudUi {

    private Granite.MessageDialog message_dialog (Gtk.Widget parent, string title, string body, string icon) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (title, body, icon, Gtk.ButtonsType.NONE) {
            modal = true,
            transient_for = (parent as Gtk.Window) ?? (parent.get_root () as Gtk.Window)
        };

        return dialog;
    }

    /** Shows the dialog and waits for its answer. */
    private async int ask (Gtk.Dialog dialog) {
        var answer = (int) Gtk.ResponseType.DELETE_EVENT;
        SourceFunc resume = ask.callback;

        var id = dialog.response.connect ((response) => {
            answer = response;
            Idle.add ((owned) resume);
        });

        dialog.present ();
        yield;

        dialog.disconnect (id);
        dialog.destroy ();

        return answer;
    }

    /** Shows a message with an OK button. */
    public async void show_message (Gtk.Widget parent, string title, string body) {
        var dialog = message_dialog (parent, title, body, "dialog-information");
        dialog.add_button (_("Close"), Gtk.ResponseType.ACCEPT);
        dialog.set_default_response (Gtk.ResponseType.ACCEPT);

        yield ask (dialog);
    }

    /** Asks for confirmation; true if the user chose the action. */
    public async bool confirm (Gtk.Widget parent, string title, string body, string action_label, bool destructive = false) {
        var dialog = message_dialog (parent, title, body, destructive ? "dialog-warning" : "dialog-question");
        dialog.add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var action = dialog.add_button (action_label, Gtk.ResponseType.ACCEPT);
        action.add_css_class (destructive ? Granite.CssClass.DESTRUCTIVE : Granite.CssClass.SUGGESTED);
        dialog.set_default_response (Gtk.ResponseType.CANCEL);

        return (yield ask (dialog)) == Gtk.ResponseType.ACCEPT;
    }

    public enum BackupOffer {
        NOT_NOW,
        EXPORT,
        CLOUD_BACKUP
    }

    /** Asked once, before what was already saved is locked to this computer. Closing it is "Not Now". */
    public async BackupOffer offer_backup (Gtk.Widget parent) {
        var dialog = message_dialog (parent, _("Back up before your passcodes are locked?"),
            _("Mauborgne now locks what it saves with a key that only this computer holds. If that key is lost, anything without a backup cannot be recovered. An export holds passcodes only; Cloud Backup holds passwords and passkeys too."),
            "dialog-password");
        dialog.add_button (_("Not Now"), Gtk.ResponseType.CANCEL);
        dialog.add_button (_("Export Passcodes…"), Gtk.ResponseType.APPLY);
        var cloud = dialog.add_button (_("Cloud Backup…"), Gtk.ResponseType.ACCEPT);
        cloud.add_css_class (Granite.CssClass.SUGGESTED);
        dialog.set_default_response (Gtk.ResponseType.ACCEPT);

        switch (yield ask (dialog)) {
            case Gtk.ResponseType.ACCEPT:
                return BackupOffer.CLOUD_BACKUP;
            case Gtk.ResponseType.APPLY:
                return BackupOffer.EXPORT;
            default:
                return BackupOffer.NOT_NOW;
        }
    }

    /** A progress dialog the user cannot dismiss; close it with done (). */
    public class BusyDialog : Mauborgne.Dialog {

        public string message { get; construct; }

        public BusyDialog (string title, string message) {
            Object (title: title, message: message);
        }

        construct {
            can_close = false;
            deletable = false;
            default_width = 360;

            var spinner = new Gtk.Spinner () {
                spinning = true,
                width_request = 32,
                height_request = 32,
                halign = Gtk.Align.CENTER
            };

            var label = new Gtk.Label (message) {
                wrap = true,
                justify = Gtk.Justification.CENTER
            };

            var column = add_column ();
            column.margin_top = 24;
            column.margin_bottom = 24;
            column.append (spinner);
            column.append (label);
        }

        public void show_over (Gtk.Widget parent) {
            present (parent);
        }

        public void done () {
            can_close = true;
            force_close ();
        }
    }

    /** A wait the user can give up on. */
    public class WaitDialog : Mauborgne.Dialog {

        public signal void cancelled ();

        public string message { get; construct; }

        private bool finished_work = false;

        public WaitDialog (string title, string message) {
            Object (title: title, message: message);
        }

        construct {
            deletable = false;
            default_width = 360;

            var spinner = new Gtk.Spinner () {
                spinning = true,
                width_request = 32,
                height_request = 32,
                halign = Gtk.Align.CENTER
            };

            var label = new Gtk.Label (message) {
                wrap = true,
                max_width_chars = 40,
                justify = Gtk.Justification.CENTER
            };

            var cancel = new Gtk.Button.with_label (_("Cancel")) {
                halign = Gtk.Align.END
            };
            cancel.clicked.connect (() => close ());

            var column = add_column ();
            column.margin_top = 24;
            column.append (spinner);
            column.append (label);
            column.append (cancel);

            closed.connect (() => {
                if (!finished_work) {
                    cancelled ();
                }
            });
        }

        public void done () {
            finished_work = true;
            force_close ();
        }
    }

    /** No Oculus Desktop account on this computer. True if the user wants to go and add one. */
    public async bool prompt_add_account (Gtk.Widget parent) {
        var dialog = message_dialog (parent,
            _("Add Your Oculus Desktop Account"),
            _("Cloud Backup signs in with your Oculus Desktop account. Add it in Online Accounts to continue."),
            "com.oculusdesktop.settings.onlineaccounts");
        dialog.add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        dialog.add_button (_("Online Accounts…"), Gtk.ResponseType.ACCEPT).add_css_class (Granite.CssClass.SUGGESTED);
        dialog.set_default_response (Gtk.ResponseType.ACCEPT);

        return (yield ask (dialog)) == Gtk.ResponseType.ACCEPT;
    }

    /** "No subscription found" after a sign-in. True if the user wants to sign up. */
    public async bool prompt_no_subscription (Gtk.Widget parent, string? why = null) {
        var dialog = message_dialog (parent,
            _("No Subscription Found"),
            why != null ? why + " " + _("You can sign up for one now.")
                : _("This account doesn't have a Cloud Backup subscription yet. You can sign up for one now."),
            "dialog-information");
        dialog.add_button (_("Close"), Gtk.ResponseType.CANCEL);
        dialog.add_button (_("Sign Up…"), Gtk.ResponseType.ACCEPT).add_css_class (Granite.CssClass.SUGGESTED);
        dialog.set_default_response (Gtk.ResponseType.ACCEPT);

        return (yield ask (dialog)) == Gtk.ResponseType.ACCEPT;
    }
}

/** Asks for the cloud password, following the password policy for new passwords. */
public class CloudPasswordDialog : PasswordPromptDialog {

    public CloudPasswordMode mode { get; construct; }

    protected Gtk.PasswordEntry new_password_entry;
    protected Gtk.PasswordEntry confirm_password_entry;

    public CloudPasswordDialog (CloudPasswordMode mode, string heading, string action_label) {
        Object (
            mode: mode,
            heading: heading,
            body: mode == CloudPasswordMode.CREATE
                ? _("Choose a cloud password. If you forget it, the backup cannot be recovered.")
                : mode == CloudPasswordMode.CHANGE
                    ? _("Enter your current cloud password, then choose a new one.")
                    : _("Enter your cloud password."),
            action_label: action_label
        );
    }

    construct {
        if (mode == CloudPasswordMode.CHANGE) {
            password_entry.placeholder_text = _("Current password");
        }

        if (mode != CloudPasswordMode.ENTER) {
            // in CREATE the first entry already is the new password
            new_password_entry = mode == CloudPasswordMode.CHANGE ? new_entry (_("New password")) : null;
            confirm_password_entry = new_entry (_("Confirm password"));
            confirm_password_entry.activate.connect (() => password_entry.activate ());
        }
    }

    private Gtk.PasswordEntry new_entry (string placeholder) {
        var entry = new Gtk.PasswordEntry () {
            show_peek_icon = true,
            placeholder_text = placeholder,
            hexpand = true
        };

        entries_box.append (entry);

        return entry;
    }

    /** The password to choose (create) or to change to (change). */
    public string new_password {
        owned get {
            return mode == CloudPasswordMode.CHANGE ? new_password_entry.text : password_entry.text;
        }
    }

    protected override string? validate () {
        switch (mode) {
            case CloudPasswordMode.CREATE:
                return Mauborgne.CloudPasswordPolicy.validate_new (password_entry.text, confirm_password_entry.text);
            case CloudPasswordMode.CHANGE:
                return Mauborgne.CloudPasswordPolicy.validate_existing (password_entry.text)
                    ?? Mauborgne.CloudPasswordPolicy.validate_new (new_password_entry.text, confirm_password_entry.text);
            default:
                return Mauborgne.CloudPasswordPolicy.validate_existing (password_entry.text);
        }
    }
}

/** One thing the Cloud Backup dialog can do. */
public class CloudMenuRow : Gtk.ListBoxRow {

    public string title { get; construct; }
    public string? subtitle { get; construct; }

    public signal void chosen ();

    public CloudMenuRow (string title, string? subtitle) {
        Object (title: title, subtitle: subtitle);
    }

    construct {
        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
            hexpand = true,
            valign = Gtk.Align.CENTER
        };
        text.append (new Gtk.Label (title) {
            xalign = 0,
            wrap = true
        });

        if (subtitle != null) {
            var small = new Gtk.Label (subtitle) {
                xalign = 0,
                wrap = true
            };
            small.add_css_class (Granite.CssClass.DIM);
            small.add_css_class (Granite.CssClass.SMALL);
            text.append (small);
        }

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 9,
            margin_end = 9
        };
        box.append (text);
        box.append (new Gtk.Image.from_icon_name ("go-next-symbolic"));

        child = box;
    }
}

/** Cloud Backup home: the status and the things you can do. */
public class CloudBackupMenuDialog : Mauborgne.Dialog {

    public CloudBackupStatus backup_status { get; construct; }
    public SyncStatus sync_status { get; construct; }
    public bool sync_enabled { get; construct; }

    private CloudBackupChoice choice = CloudBackupChoice.NONE;

    public CloudBackupMenuDialog (CloudBackupStatus backup_status, SyncStatus sync_status, bool sync_enabled) {
        Object (title: _("Cloud Backup"), backup_status: backup_status, sync_status: sync_status, sync_enabled: sync_enabled);
    }

    construct {
        default_width = 420;

        var status_text = backup_status.backup_exists
            // the newer of the vault and the items
            ? _("Last backup: %s").printf (new DateTime.from_unix_utc (
                int64.max (backup_status.updated_at, backup_status.items_updated_at)).to_local ().format ("%c"))
            : _("No backup yet");

        var column = add_column ();
        column.append (new Granite.HeaderLabel (status_text) {
            secondary_text = sync_status.text
        });

        var actions = new_list ();
        actions.append (create_row (_("Back Up Now"), _("Encrypt your passcodes and upload them"), CloudBackupChoice.BACK_UP));

        if (backup_status.backup_exists) {
            actions.append (create_row (_("Restore From Backup…"), _("Add the passcodes from your backup to this device"), CloudBackupChoice.RESTORE));
        }

        if (sync_enabled) {
            actions.append (create_row (_("Sync Now"), null, CloudBackupChoice.SYNC_NOW));
            actions.append (create_row (_("Turn Off Automatic Sync"), null, CloudBackupChoice.TURN_SYNC_OFF));
        } else if (backup_status.registered) {
            actions.append (create_row (_("Turn On Automatic Sync…"), _("Keep your devices in step"), CloudBackupChoice.TURN_SYNC_ON));
        }

        column.append (actions);

        if (backup_status.registered) {
            var account = new_list ();
            account.append (create_row (_("Change Cloud Password…"), null, CloudBackupChoice.CHANGE_PASSWORD));
            account.append (create_row (_("Delete Cloud Backup…"), _("Permanently deletes your backup from the server"), CloudBackupChoice.DELETE));
            column.append (account);
        }

        var warning = new Gtk.Label (_("If you forget the cloud password, the backup cannot be recovered.")) {
            wrap = true,
            max_width_chars = 40,
            xalign = 0
        };
        warning.add_css_class (Granite.CssClass.DIM);
        warning.add_css_class (Granite.CssClass.SMALL);
        column.append (warning);
    }

    private Gtk.ListBox new_list () {
        var list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            show_separators = true
        };
        list.add_css_class (Granite.CssClass.CARD);
        list.row_activated.connect ((row) => ((CloudMenuRow) row).chosen ());

        return list;
    }

    private CloudMenuRow create_row (string title, string? subtitle, CloudBackupChoice row_choice) {
        var row = new CloudMenuRow (title, subtitle);
        row.chosen.connect (() => {
            choice = row_choice;
            close ();
        });

        return row;
    }

    /** Shows the dialog and returns what the user picked, or NONE if they closed it. */
    public async CloudBackupChoice pick (Gtk.Widget parent) {
        SourceFunc resume = pick.callback;
        var finished = false;

        closed.connect (() => {
            if (!finished) {
                finished = true;
                Idle.add ((owned) resume);
            }
        });

        present (parent);
        yield;

        return choice;
    }
}
