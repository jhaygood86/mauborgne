/** The body of a permission dialog, the same in both builds: what is asked and what to choose. */
public class Mauborgne.ApprovalContent : Gtk.Box {

    public PromptRequest request { get; construct; }

    private Gtk.DropDown? accounts = null;
    private Gee.Map<string, Gtk.CheckButton> rights = new Gee.HashMap<string, Gtk.CheckButton> ();

    public ApprovalContent (PromptRequest request) {
        Object (request: request, orientation: Gtk.Orientation.VERTICAL, spacing: 12);
    }

    construct {
        var explanation = request.explanation ();

        if (explanation != "") {
            append (text (explanation));
        }

        if (request.accounts.length > 0) {
            var names = new Gtk.StringList (null);

            foreach (var account in request.accounts) {
                names.append (account != "" ? account : _("(no user name)"));
            }

            accounts = new Gtk.DropDown (names, null);
            field (_("Account"), accounts);
        }

        if (request.kind == PromptKind.SAVE || request.kind == PromptKind.UPDATE
            || request.kind == PromptKind.PASSKEY_CREATE) {
            field (_("User name"), text (request.username));
        }

        if (request.old_password != "") {
            field (_("Current password"), secret (request.old_password));
        }

        if (request.new_password != "") {
            field (request.old_password != "" ? _("New password") : _("Password"), secret (request.new_password));
        }

        foreach (var right in request.rights) {
            var check = new Gtk.CheckButton.with_label (Right.words (right)) {
                active = true
            };
            rights[right] = check;
            append (check);
        }
    }

    private static Gtk.Label text (string value) {
        // other programs chose some of this text: it is never markup
        return new Gtk.Label (value) {
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            max_width_chars = 44,
            xalign = 0
        };
    }

    private static Gtk.Widget secret (string value) {
        return new Gtk.PasswordEntry () {
            text = value,
            editable = false,
            show_peek_icon = true
        };
    }

    private void field (string label, Gtk.Widget widget) {
        var heading = text (label);
        heading.add_css_class ("heading");
        var group = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
        group.append (heading);
        group.append (widget);
        append (group);
    }

    public PromptReply reply (Choice choice) {
        var reply = new PromptReply (choice, accounts != null ? (int) accounts.selected : 0);
        string[] ticked = {};

        foreach (var entry in rights.entries) {
            if (entry.value.active) {
                ticked += entry.key;
            }
        }

        reply.rights = ticked;

        return reply;
    }
}
