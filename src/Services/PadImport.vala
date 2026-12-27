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
        var vault = yield AegisManager.import_from_json_file (file.get_path (), parent);

        if (vault == null) {
            return;
        }

        foreach (var entry in vault.entries) {
            try {
                yield OneTimePadLibrary.get_default ().add (new OneTimePad.from_aegis_vault_entry (entry));
            } catch (Error e) {
                warning ("Could not add a passcode: %s", e.message);
            }
        }
    }

    public async void choose_qr_code_file (Gtk.Window parent) {
        var file = yield choose_file (parent, _("Open QR Code Image File"));

        if (file != null) {
            yield from_qr_code_file (file);
        }
    }

    public async void from_qr_code_file (File file) {
        try {
            // the payload holds the secret: it is never printed or logged
            var payload = read_qr_code (file);

            if (payload.length > 0) {
                yield OneTimePadLibrary.get_default ().add (new OneTimePad.from_uri (payload));
            }
        } catch (Error e) {
            warning ("Could not add a passcode from the image: %s", e.message);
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
