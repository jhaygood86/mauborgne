/** A permission question as a libadwaita dialog. */
public class Mauborgne.ApprovalDialog : Adw.AlertDialog {

    private ApprovalContent content;

    public ApprovalDialog (PromptRequest request) {
        Object (heading: request.title ());

        content = new ApprovalContent (request);
        extra_child = content;

        foreach (var button in PromptButton.for_request (request)) {
            var id = ((int) button.choice).to_string ();
            add_response (id, button.label);

            if (button.suggested) {
                set_response_appearance (id, Adw.ResponseAppearance.SUGGESTED);
            }
        }

        // Enter and Escape never hand anything out by accident
        default_response = ((int) Choice.DENY).to_string ();
        close_response = default_response;
    }

    public PromptReply reply (string response) {
        return content.reply ((Choice) int.parse (response));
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

        dialog.response.connect ((id) => {
            reply = dialog.reply (id);
            Idle.add (ask.callback);
        });

        var cancelled = request.withdrawn.cancelled.connect (() => dialog.close ());
        dialog.present (application.active_window);
        yield;
        request.withdrawn.disconnect (cancelled);

        return reply;
    }
}

public class Mauborgne.ConnectedAppsDialog : Adw.Dialog {

    public ConnectedAppsDialog (AccessList access, Trust trust) {
        Object (title: _("Connected Apps"), content_width: 480, content_height: 520);

        var content = new ConnectedAppsContent (access, trust) {
            margin_top = 12,
            margin_bottom = 18,
            margin_start = 18,
            margin_end = 18
        };
        var view = new Adw.ToolbarView ();
        view.add_top_bar (new Adw.HeaderBar ());
        view.content = content;
        child = view;
    }
}
