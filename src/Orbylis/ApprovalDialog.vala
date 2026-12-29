/** A permission question as a Granite dialog. */
public class Mauborgne.ApprovalDialog : Mauborgne.Dialog {

    public signal void answered (PromptReply reply);

    private ApprovalContent content;
    private bool sent = false;

    public ApprovalDialog (PromptRequest request) {
        content = new ApprovalContent (request);

        var column = add_column ();

        if (request.requester_id != "") {
            var icon = AppIcon.image (request.requester_id, 64);
            icon.halign = Gtk.Align.START;
            column.append (icon);
        }

        column.append (new Granite.HeaderLabel (request.title ()));
        column.append (content);
        title = _("Permission Request");
        resizable = false;

        foreach (var button in PromptButton.for_request (request)) {
            var widget = add_button (button.label, (int) button.choice);

            if (button.suggested) {
                widget.add_css_class (Granite.CssClass.SUGGESTED);
            }

            // Enter never hands anything out by accident
            if (button.choice == Choice.DENY) {
                default_widget = widget;
                focus_widget = widget;
            }
        }

        response.connect ((id) => {
            if (id >= 0) {
                answer ((Choice) id);
                force_close ();
            }
        });
        closed.connect (() => answer (Choice.DENY));
    }

    private void answer (Choice choice) {
        if (!sent) {
            sent = true;
            answered (content.reply (choice));
        }
    }
}

public class Mauborgne.DialogPrompter : Object, Prompter {

    public weak Gtk.Application application { get; construct; }

    public DialogPrompter (Gtk.Application application) {
        Object (application: application);
    }

    public async PromptReply ask (PromptRequest request) {
        var dialog = new ApprovalDialog (request);
        PromptReply? reply = null;

        dialog.answered.connect ((given) => {
            reply = given;
            Idle.add (ask.callback);
        });

        var cancelled = request.withdrawn.cancelled.connect (() => dialog.force_close ());
        dialog.present (application.active_window);
        yield;
        request.withdrawn.disconnect (cancelled);

        return reply;
    }
}

public class Mauborgne.ConnectedAppsDialog : Mauborgne.Dialog {

    public ConnectedAppsDialog (AccessList access, Trust trust) {
        title = _("Connected Apps");
        default_width = 480;
        default_height = 520;
        add_column ().append (new ConnectedAppsContent (access, trust));
        add_button (_("Close"), Gtk.ResponseType.CLOSE);
        response.connect (() => close ());
    }
}
