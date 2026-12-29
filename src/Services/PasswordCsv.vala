/** The password CSV that browsers and password managers export: Chrome, Firefox, Bitwarden and the like. */
public errordomain PasswordCsvError {
    UNRECOGNIZED
}

public class CsvLogin : Object {
    public string title { get; construct; }
    public string site { get; construct; }
    public string username { get; construct; }
    public string password { get; construct; }

    public CsvLogin (string title, string site, string username, string password) {
        Object (title: title, site: site, username: username, password: password);
    }
}

private class CsvRow {
    public string[] cells;

    public CsvRow (string[] cells) {
        this.cells = cells;
    }
}

public class PasswordCsv : Object {

    public Gee.List<CsvLogin> logins { get; private set; default = new Gee.ArrayList<CsvLogin> (); }

    /** Rows with no password or no website, which cannot be offered anywhere. */
    public int skipped { get; private set; }

    private static Gee.List<CsvRow> rows (string text) {
        var result = new Gee.ArrayList<CsvRow> ();
        string[] row = {};
        var field = new StringBuilder ();
        var quoted = false;
        unichar c;
        int index = 0;

        while (text.get_next_char (ref index, out c)) {
            if (quoted) {
                if (c != '"') {
                    field.append_unichar (c);
                } else if (text[index] == '"') {
                    field.append_c ('"');
                    index++;
                } else {
                    quoted = false;
                }
            } else if (c == '"' && field.len == 0) {
                quoted = true;
            } else if (c == ',') {
                row += field.str;
                field.truncate (0);
            } else if (c == '\n') {
                row += field.str;
                field.truncate (0);
                result.add (new CsvRow (row));
                row = {};
            } else if (c != '\r') {
                field.append_unichar (c);
            }
        }

        if (field.len > 0 || row.length > 0) {
            row += field.str;
            result.add (new CsvRow (row));
        }

        return result;
    }

    private static int column (string[] header, string[] names) {
        foreach (var name in names) {
            for (int i = 0; i < header.length; i++) {
                if (header[i].strip ().down () == name) {
                    return i;
                }
            }
        }

        return -1;
    }

    private static string cell (string[] row, int index) {
        return index >= 0 && index < row.length ? row[index] : "";
    }

    public static PasswordCsv parse (string document) throws PasswordCsvError {
        // spreadsheets write a byte order mark
        var text = document.has_prefix ("\xef\xbb\xbf") ? document.substring (3) : document;
        var lines = rows (text);

        if (!text.validate () || lines.size == 0) {
            throw new PasswordCsvError.UNRECOGNIZED (_("This is not a password file"));
        }

        var header = lines[0].cells;
        var url = column (header, { "url", "login_uri", "website" });
        var username = column (header, { "username", "login_username" });
        var password = column (header, { "password", "login_password" });
        var title = column (header, { "name", "title" });

        if (url < 0 || username < 0 || password < 0) {
            throw new PasswordCsvError.UNRECOGNIZED (_("The file needs url, username and password columns"));
        }

        var result = new PasswordCsv ();

        for (int i = 1; i < lines.size; i++) {
            var row = lines[i].cells;

            if (row.length == 1 && row[0] == "") {
                continue;
            }

            // Bitwarden puts several addresses in one cell
            var address = cell (row, url).split (",")[0];
            var host = address != null && !address.has_prefix ("android:") ? RelyingParty.host_of (address) : null;

            if (host == null || cell (row, password) == "") {
                result.skipped++;
                continue;
            }

            result.logins.add (new CsvLogin (cell (row, title), host, cell (row, username), cell (row, password)));
        }

        return result;
    }
}
