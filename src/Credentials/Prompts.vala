/** What a permission dialog shows and what the person answered. */
public enum PromptKind {
    /** Hand out one password, or all of them. */
    PASSWORD,
    KEEP_IN_SYNC,
    SAVE,
    UPDATE,
    PASSKEY_SIGN_IN,
    PASSKEY_CREATE,
    /** Offers Cloud Backup while looking something up, saving, or keeping an app in sync. */
    CLOUD_LOOKUP,
    CLOUD_SAVE,
    CLOUD_SYNC
}

public enum Choice {
    DENY,
    ALLOW,
    ALWAYS,
    /** Save as a second login rather than replacing the password. */
    SAVE_NEW
}

public class PromptRequest : Object {
    public PromptKind kind { get; construct; }
    public string requester { get; set; default = ""; }
    /** The app ID or program path of the app that asks, "" when it cannot be known. */
    public string requester_id { get; set; default = ""; }
    /** False when the app cannot be checked, which the dialog has to say. */
    public bool identified { get; set; }
    public bool can_remember { get; set; }
    public string site { get; set; default = ""; }
    /** The origin the caller claims, for passkeys. */
    public string origin { get; set; default = ""; }
    public string username { get; set; default = ""; }
    public string old_password { get; set; default = ""; }
    public string new_password { get; set; default = ""; }
    /** User names to choose between. */
    public string[] accounts = {};
    /** The rights asked for, to keep in sync. */
    public string[] rights = {};

    /**
     * Cancelled when the app that asked goes away. Not an argument of ask (): GLib would then throw
     * the answer away once it is cancelled.
     */
    public Cancellable withdrawn = new Cancellable ();

    public PromptRequest (PromptKind kind) {
        Object (kind: kind);
    }

    public string title () {
        switch (kind) {
            case PromptKind.PASSWORD:
                return site == ""
                    ? _("%s wants all your passwords").printf (requester)
                    : _("%s wants your password for %s").printf (requester, site);
            case PromptKind.KEEP_IN_SYNC:
                return _("%s wants to stay in sync").printf (requester);
            case PromptKind.SAVE:
                return _("Save the password for %s?").printf (site);
            case PromptKind.UPDATE:
                return _("Update the password for %s?").printf (site);
            case PromptKind.PASSKEY_SIGN_IN:
                return _("Sign in to %s with a passkey?").printf (site);
            case PromptKind.CLOUD_LOOKUP:
            case PromptKind.CLOUD_SAVE:
            case PromptKind.CLOUD_SYNC:
                return _("Set up Cloud Backup?");
            default:
                return _("Create a passkey for %s?").printf (site);
        }
    }

    public string explanation () {
        var lines = new StringBuilder ();

        if (!identified) {
            lines.append (_("Mauborgne cannot check which app is asking. Only allow this if you just did something that needs it."));
        }

        if (origin != "") {
            lines.append_printf ("%s%s", lines.len > 0 ? "\n\n" : "",
                                 _("%s says it is acting for %s.").printf (requester, origin));
        }

        switch (kind) {
            case PromptKind.KEEP_IN_SYNC:
                lines.append_printf ("%s%s", lines.len > 0 ? "\n\n" : "",
                                     _("Without asking each time, it will be able to do what you tick. You can remove this in Connected Apps."));
                break;
            case PromptKind.SAVE:
                lines.append_printf ("%s%s", lines.len > 0 ? "\n\n" : "",
                                     _("%s wants to save a login.").printf (requester));
                break;
            case PromptKind.UPDATE:
                lines.append_printf ("%s%s", lines.len > 0 ? "\n\n" : "",
                                     _("%s has a different password. The old one is kept in the item's history.").printf (requester));
                break;
            case PromptKind.CLOUD_LOOKUP:
                lines.append_printf ("%s%s", lines.len > 0 ? "\n\n" : "",
                                     _("%s is looking for a sign-in that isn't on this computer. If it is in your Cloud Backup, you can restore it now.").printf (requester));
                break;
            case PromptKind.CLOUD_SAVE:
                lines.append_printf ("%s%s", lines.len > 0 ? "\n\n" : "",
                                     _("%s is saving a sign-in. With Cloud Backup on, it is kept safe and reaches your other devices.").printf (requester));
                break;
            case PromptKind.CLOUD_SYNC:
                lines.append_printf ("%s%s", lines.len > 0 ? "\n\n" : "",
                                     _("%s stays in step with Mauborgne. With Cloud Backup on, that includes what you saved on your other devices.").printf (requester));
                break;
            default:
                break;
        }

        return lines.str;
    }
}

public class PromptButton : Object {
    public string label { get; construct; }
    public Choice choice { get; construct; }
    public bool suggested { get; construct; }

    public PromptButton (string label, Choice choice, bool suggested = false) {
        Object (label: label, choice: choice, suggested: suggested);
    }

    /** The answers a dialog offers, refusal first. Closing the dialog refuses too. */
    public static PromptButton[] for_request (PromptRequest request) {
        PromptButton[] buttons = {};

        switch (request.kind) {
            case PromptKind.SAVE:
                buttons += new PromptButton (_("Don't Save"), Choice.DENY);
                if (request.can_remember) {
                    buttons += new PromptButton (_("Always Allow"), Choice.ALWAYS);
                }
                buttons += new PromptButton (_("Save"), Choice.ALLOW, true);
                break;
            case PromptKind.UPDATE:
                buttons += new PromptButton (_("Don't Save"), Choice.DENY);
                buttons += new PromptButton (_("Save as New"), Choice.SAVE_NEW);
                buttons += new PromptButton (_("Update"), Choice.ALLOW, true);
                break;
            case PromptKind.CLOUD_LOOKUP:
            case PromptKind.CLOUD_SAVE:
            case PromptKind.CLOUD_SYNC:
                buttons += new PromptButton (_("Not Now"), Choice.DENY);
                buttons += new PromptButton (_("Set Up…"), Choice.ALLOW, true);
                break;
            case PromptKind.KEEP_IN_SYNC:
                buttons += new PromptButton (_("Deny"), Choice.DENY);
                buttons += new PromptButton (_("Allow"), Choice.ALWAYS, true);
                break;
            case PromptKind.PASSKEY_CREATE:
                buttons += new PromptButton (_("Cancel"), Choice.DENY);
                buttons += new PromptButton (_("Create Passkey"), Choice.ALLOW, true);
                break;
            default:
                buttons += new PromptButton (_("Deny"), Choice.DENY);
                if (request.can_remember) {
                    buttons += new PromptButton (_("Always Allow"), Choice.ALWAYS);
                }
                buttons += new PromptButton (request.kind == PromptKind.PASSKEY_SIGN_IN ? _("Sign In") : _("Allow Once"),
                                             Choice.ALLOW, true);
                break;
        }

        return buttons;
    }
}

public class PromptReply : Object {
    public Choice choice { get; construct; }
    /** Index into the request's accounts. */
    public int account { get; construct; }
    public string[] rights = {};

    public PromptReply (Choice choice, int account = 0) {
        Object (choice: choice, account: account);
    }
}

public interface Prompter : Object {
    /** Shows the question. Cancelling request.withdrawn closes it, which is a refusal. */
    public abstract async PromptReply ask (PromptRequest request);
}
