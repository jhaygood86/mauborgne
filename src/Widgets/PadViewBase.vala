/**
 * What the passcode page does, whatever it looks like: show the current code and the time left,
 * and keep a copied code current on the clipboard. Each build's OneTimePadView draws around it.
 */
public abstract class PadViewBase : Gtk.Box {

    public signal void add_code_from_screenshot_clicked ();
    public signal void add_code_from_aegis_clicked ();
    public signal void add_code_from_qr_code_image_clicked ();
    public signal void add_code_from_setup_key_clicked ();

    public signal void code_retrieved ();
    public signal void delete_requested (OneTimePad pad);
    public signal void undo_delete_requested ();
    public signal void save_requested (OneTimePad pad);

    public signal void export_pad_as_aegis (OneTimePad pad);
    public signal void export_all_pads_as_aegis ();

    public OneTimePad? pad { get; set; }
    public bool has_pad { get; set; default = false; }

    protected Gtk.Label title_label;
    protected Gtk.Label subtitle_label;
    protected Gtk.Label note_label;
    protected Gtk.ProgressBar code_remaining_progress;
    /** The code and its countdown. */
    protected Gtk.Box code_view;

    private Gee.List<OneTimePadClipboardOwner> clipboard_owners;

    // the code as generated, without the display grouping
    private string current_code = "";

    construct {
        orientation = Gtk.Orientation.VERTICAL;

        clipboard_owners = new Gee.ArrayList<OneTimePadClipboardOwner> ();

        title_label = new Gtk.Label (_("Passcode")) {
            justify = Gtk.Justification.LEFT,
            hexpand = true
        };
        title_label.add_css_class ("title-1");

        subtitle_label = new Gtk.Label (null) {
            justify = Gtk.Justification.CENTER,
            hexpand = true,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD,
            selectable = false
        };
        subtitle_label.add_css_class ("pst-code");

        note_label = new Gtk.Label (null) {
            justify = Gtk.Justification.CENTER,
            hexpand = true,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD
        };

        code_remaining_progress = new Gtk.ProgressBar () {
            show_text = true
        };
        code_remaining_progress.add_css_class ("remaining-time");

        code_view = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
            valign = Gtk.Align.CENTER,
            vexpand = true
        };
        code_view.append (title_label);
        code_view.append (subtitle_label);
        code_view.append (note_label);
        code_view.append (code_remaining_progress);

        notify["pad"].connect (() => on_pad_set ());

        Vault.get_default ().opened.connect (() => {
            if (pad != null) {
                set_otp_code_label ();
            }
        });

        OneTimePadLibrary.get_default ().issuer_display_name_changed.connect (() => {
            if (pad != null) {
                show_issuer (OneTimePadLibrary.get_default ().get_issuer_display_name (pad.issuer));
            }
        });
    }

    /** No passcode is selected. */
    protected abstract void show_welcome ();
    protected abstract void show_code ();
    protected abstract void show_issuer (string name);

    /** The pad was edited: show it again. */
    protected void refresh () {
        on_pad_set ();
    }

    private void on_pad_set () {
        has_pad = pad != null;

        if (pad == null) {
            show_welcome ();
            return;
        }

        var library = OneTimePadLibrary.get_default ();

        pad.bind_property ("account-name-display", title_label, "label", BindingFlags.SYNC_CREATE);

        show_issuer (library.get_issuer_display_name (pad.issuer));
        note_label.label = pad.note;
        note_label.visible = pad.note.length > 0;

        show_code ();
        set_otp_code_label ();
        // picking a passcode is asking for its code
        Vault.get_default ().unlock.begin ();

        var current_pad = pad;

        if (pad.pad_type == OneTimePadType.TOTP) {
            code_remaining_progress.visible = true;

            Timeout.add (1000, () => {
                if (current_pad == pad) {
                    set_otp_code_label ();
                    set_remaining_time ();
                    return true;
                }

                return false;
            });

            set_remaining_time ();
        } else {
            code_remaining_progress.visible = false;
        }
    }

    // the code turns peach when it is about to change
    private const int EXPIRING_SECONDS = 5;

    /** Splits a code into readable groups: "123456" becomes "123 456". */
    internal static string group_code (string code) {
        var length = code.length;

        if (length < 6 || length > 10) {
            return code;
        }

        // even lengths split in half, odd lengths put the shorter group first
        var first = length / 2;

        return code.substring (0, first) + " " + code.substring (first);
    }

    private void set_otp_code_label () {
        get_otp_code.begin((obj,res) => {
            var code = get_otp_code.end (res);
            current_code = code ?? "";
            subtitle_label.label = group_code (current_code);
        });
    }

    private async string? get_otp_code() {
        var code = yield pad.get_otp_code ();

        if (pad != null) {
            code_retrieved ();
            return code;
        }

        return null;
    }

    private void set_remaining_time() {
        var remaining_time = pad.get_remaining_time();

        code_remaining_progress.text = ngettext ("Code changes in %d second", "Code changes in %d seconds", remaining_time).printf (remaining_time);

        if (remaining_time <= EXPIRING_SECONDS) {
            subtitle_label.add_css_class ("pst-code-expiring");
        } else {
            subtitle_label.remove_css_class ("pst-code-expiring");
        }

        var ratio = ((double)remaining_time) / ((double)pad.period);
        code_remaining_progress.set_fraction(ratio);
    }

    protected void copy_code_to_clipboard () {
        if (Vault.get_default ().locked) {
            Vault.get_default ().unlock.begin ();
            return;
        }

        var owner = new OneTimePadClipboardOwner (pad, current_code);
        clipboard_owners.add (owner);

        owner.cancelled.connect(() => {
           clipboard_owners.remove (owner);
        });

        get_clipboard ().set_content (owner);
    }

    private class OneTimePadClipboardOwner : Gdk.ContentProvider {

        public string code { get; private set; }

        public signal void cancelled ();

        private OneTimePad pad;
        private uint timer = -1;

        public OneTimePadClipboardOwner (OneTimePad pad, string initial_code) {
            this.pad = pad;
            this.code = initial_code;

            if (pad.pad_type == OneTimePadType.TOTP) {
                set_current_code.begin ();

                timer = Timeout.add(1000,() => {
                    set_current_code.begin ();
                    return true;
                });
            }
        }

        public override Gdk.ContentFormats ref_formats () {
            return new Gdk.ContentFormats.for_gtype (typeof (string));
        }

        public override bool get_value (ref Value value) throws Error {
            if (value.holds (typeof (string))) {
                value.set_string (code);
                return true;
            }

            return false;
        }

        // called when another clipboard owner replaces this one
        public override void detach_clipboard (Gdk.Clipboard clipboard) {
            cancel ();
        }

        private async void set_current_code() {
            code = yield pad.get_otp_code ();
        }

        public void cancel () {
            if (timer > -1) {
                Source.remove (timer);
                timer = -1;
            }

            cancelled ();
        }
    }
}
