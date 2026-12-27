/* Getting passcodes in, the same whatever the window looks like. */
namespace Mauborgne.PadImport {

    private async File? choose_file (Gtk.Window parent, string title) {
        var dialog = new Gtk.FileDialog () {
            title = title
        };

        try {
            return yield dialog.open (parent, null);
        } catch (Error e) {
            // dismissed by the user
            return null;
        }
    }

    public async void choose_aegis_file (Gtk.Window parent) {
        var file = yield choose_file (parent, _("Open Aegis Vault File"));

        if (file != null) {
            yield from_aegis_file (parent, file);
        }
    }

    public async void from_aegis_file (Gtk.Window parent, File file) {
        AegisVaultContent? vault = null;

        try {
            vault = yield AegisManager.import_from_json_file (file.get_path (), parent);
        } catch (Error e) {
            warning ("Could not read the Aegis vault: %s", e.message);
            yield Mauborgne.CloudUi.show_message (parent, _("Couldn’t Import the Vault"),
                _("The file could not be read. Choose a JSON vault exported by Aegis."));
            return;
        }

        if (vault == null) {
            return;
        }

        var failed = 0;

        foreach (var entry in vault.entries) {
            try {
                yield OneTimePadLibrary.get_default ().add (new OneTimePad.from_aegis_vault_entry (entry));
            } catch (Error e) {
                warning ("Could not add a passcode: %s", e.message);
                failed++;
            }
        }

        if (failed > 0) {
            yield Mauborgne.CloudUi.show_message (parent, _("Some Passcodes Weren’t Imported"),
                ngettext ("%d entry in the vault is of a kind Mauborgne can’t use.",
                          "%d entries in the vault are of a kind Mauborgne can’t use.", failed).printf (failed));
        }
    }

    public async void choose_qr_code_file (Gtk.Window parent) {
        var file = yield choose_file (parent, _("Open QR Code Image File"));

        if (file != null) {
            yield from_qr_code_file (file, parent);
        }
    }

    /** Failures are shown over parent, if there is one. */
    public async void from_qr_code_file (File file, Gtk.Window? parent = null) {
        var added = false;

        try {
            // the payload holds the secret: it is never printed or logged
            var payload = read_qr_code (file);

            if (payload.length > 0) {
                yield OneTimePadLibrary.get_default ().add (new OneTimePad.from_uri (payload));
                added = true;
            }
        } catch (Error e) {
            warning ("Could not add a passcode from the image: %s", e.message);
        }

        if (!added && parent != null) {
            yield Mauborgne.CloudUi.show_message (parent, _("Couldn’t Add the Passcode"),
                _("No passcode QR code was found in the image. Choose a sharp picture of the whole code."));
        }
    }

    public string read_qr_code (File file) throws Error {
        // GTK reads PNG, JPEG and TIFF itself and hands anything else to the system's image loaders
        var downloader = new Gdk.TextureDownloader (Gdk.Texture.from_file (file));
        downloader.set_format (Gdk.MemoryFormat.R8G8B8A8);

        size_t stride;
        var bytes = downloader.download_bytes (out stride);
        var texture = downloader.get_texture ();
        var pixbuf = new Gdk.Pixbuf.from_bytes (bytes, Gdk.Colorspace.RGB, true, 8,
                                                texture.width, texture.height, (int) stride);

        return QrHelpers.get_payload_from_pixbuf (pixbuf);
    }
}
