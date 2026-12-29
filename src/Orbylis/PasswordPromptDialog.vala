/**
 * Base for the password dialogs. The dialog stays open after the user submits so the caller can
 * report an error and wait again; the caller closes it with force_close () once it is done.
 */
public abstract class PasswordPromptDialog : Mauborgne.Dialog {

    public signal void submitted ();

    public string heading { get; construct; }
    public string body { get; construct; }
    public string action_label { get; construct; }

    public string password {
        get {
            return password_entry.text;
        }
    }

    protected Gtk.PasswordEntry password_entry;
    protected Gtk.Box entries_box;

    private Gtk.Label feedback_label;
    private bool presented = false;

    construct {
        title = heading;
        default_width = 420;

        password_entry = new Gtk.PasswordEntry () {
            show_peek_icon = true,
            placeholder_text = _("Password"),
            hexpand = true
        };
        password_entry.activate.connect (submit);

        entries_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        entries_box.append (password_entry);

        feedback_label = new Gtk.Label (null) {
            wrap = true,
            max_width_chars = 40,
            xalign = 0,
            visible = false
        };
        feedback_label.add_css_class (Granite.CssClass.ERROR);

        var body_label = new Gtk.Label (body) {
            wrap = true,
            max_width_chars = 40,
            xalign = 0
        };

        var column = add_column ();
        column.append (new Granite.HeaderLabel (heading));
        column.append (body_label);
        column.append (entries_box);
        column.append (feedback_label);

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var action_button = add_button (action_label, Gtk.ResponseType.ACCEPT);
        action_button.add_css_class (Granite.CssClass.SUGGESTED);
        default_widget = action_button;
        focus_widget = password_entry;

        response.connect ((id) => {
            if (id == Gtk.ResponseType.ACCEPT) {
                submit ();
            } else if (id == Gtk.ResponseType.CANCEL) {
                close ();
            }
        });
    }

    /** Returns an error message if the input is not acceptable, otherwise null. */
    protected virtual string? validate () {
        return null;
    }

    public void show_error (string error) {
        password_entry.add_css_class (Granite.CssClass.ERROR);
        feedback_label.label = error;
        feedback_label.visible = true;
    }

    public void clear_error () {
        password_entry.remove_css_class (Granite.CssClass.ERROR);
        feedback_label.visible = false;
    }

    private void submit () {
        clear_error ();

        var error = validate ();

        if (error != null) {
            show_error (error);
            return;
        }

        submitted ();
    }

    /** Presents the dialog if needed and waits; true if submitted, false if dismissed. */
    public async bool wait_for_response (Gtk.Widget parent) {
        if (!presented) {
            presented = true;
            present (parent);
        }

        var accepted = false;

        var submitted_id = submitted.connect (() => {
            accepted = true;
            wait_for_response.callback ();
        });

        var closed_id = closed.connect (() => {
            accepted = false;
            wait_for_response.callback ();
        });

        yield;

        disconnect (submitted_id);
        disconnect (closed_id);

        return accepted;
    }
}
