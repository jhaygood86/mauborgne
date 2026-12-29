public class EditDialog : Mauborgne.Dialog {

    public signal void save_requested (OneTimePad pad);

    public OneTimePad pad { get; construct; }

    private Gtk.Entry account_name_entry;
    private Gtk.Entry note_entry;
    private Gtk.SpinButton? counter_entry;

    public EditDialog (OneTimePad pad) {
        Object (pad: pad);
    }

    construct {
        title = _("Edit");
        default_width = 400;

        account_name_entry = new Gtk.Entry () {
            text = pad.account_name_display,
            activates_default = true
        };
        note_entry = new Gtk.Entry () {
            text = pad.note,
            activates_default = true
        };

        var column = add_column ();
        add_field (column, _("Account Name"), account_name_entry);
        add_field (column, _("Note"), note_entry);

        if (pad.pad_type == OneTimePadType.HOTP) {
            counter_entry = new Gtk.SpinButton.with_range (0, int64.MAX, 1) {
                value = pad.counter
            };
            add_field (column, _("Counter"), counter_entry);
        }

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        var save_button = add_button (_("Save"), Gtk.ResponseType.ACCEPT);
        save_button.add_css_class (Granite.CssClass.SUGGESTED);
        default_widget = save_button;

        response.connect ((id) => {
            if (id == Gtk.ResponseType.ACCEPT) {
                pad.account_name_display = account_name_entry.text;
                pad.note = note_entry.text;

                if (counter_entry != null) {
                    pad.counter = (int64) counter_entry.value;
                }

                save_requested (pad);
            }

            close ();
        });
    }
}
