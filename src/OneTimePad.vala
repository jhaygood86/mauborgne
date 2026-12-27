public errordomain OneTimePadError {
    UNKNOWN_PAD_TYPE
}

public class OneTimePad : Object {

    private static Secret.Schema schema;

    public OneTimePadType pad_type { get; set; }
    public string issuer { get; set; }
    public string account_name { get; set; }
    public string account_name_display { get; set;}
    public string secret { get; set; }
    public OneTimePadAlgorithm algorithm { get; set; }
    public int digits { get; set; }
    public int64 counter { get; set; }
    public int period { get; set; }
    public string note { get; set; }

    /**
     * When this pad's data last changed (Unix milliseconds, UTC); 0 for pads from
     * before cloud sync existed. Cloud sync keeps the newer side of each pad.
     */
    public int64 modified_at { get; set; }

    /** The key that identifies this pad across devices: "{issuer}:{account}". */
    public string identity {
        owned get {
            return issuer + ":" + account_name;
        }
    }
    
    static construct {
        schema = new Secret.Schema ("io.github.jhaygood86.mauborgne", Secret.SchemaFlags.NONE,
                                    "issuer", Secret.SchemaAttributeType.STRING,
                                    "account_name", Secret.SchemaAttributeType.STRING);
    }
    
    public OneTimePad.from_secret_key(string secret_key_issuer, string secret_key_account, string secret_key_value, string secret_key_note) {
        algorithm = OneTimePadAlgorithm.SHA1;
        digits = 6;
        period = 30;
        
        pad_type = OneTimePadType.TOTP;
        issuer = secret_key_issuer;
        account_name = secret_key_account;
        account_name_display = secret_key_account;
        
        secret = secret_key_value;
        note = secret_key_note;
        
    }

    public OneTimePad.from_uri(string uri) throws GLib.UriError {
    
        algorithm = OneTimePadAlgorithm.SHA1;
        digits = 6;
        period = 30;
        note = "";
    
        var parsed_uri = GLib.Uri.parse(uri, UriFlags.PARSE_RELAXED);
        
        if (parsed_uri.get_scheme() == "otpauth") {
            var format = parsed_uri.get_host().down ();
            
            
            if (format == "totp") {
                pad_type = OneTimePadType.TOTP;
            }
            
            if (format == "hotp") {
                pad_type = OneTimePadType.HOTP;
            }
            
            account_name = parsed_uri.get_path();
            
            if(account_name.index_of("/") == 0){
                account_name = account_name.substring(1);
            }
            
            
            issuer = parsed_uri.get_user();
            
            
            var uri_params = Uri.parse_params(parsed_uri.get_query());
            
            if(uri_params.contains ("secret")){
                secret = uri_params["secret"];
            }
            
            if(uri_params.contains ("issuer")){
                issuer = uri_params["issuer"];
            }
 
            if(uri_params.contains ("algorithm")){
                var algorithm_value = uri_params["algorithm"];
                
                if(algorithm_value == "SHA1"){
                    algorithm = OneTimePadAlgorithm.SHA1;
                }
                
                if(algorithm_value == "SHA256"){
                    algorithm = OneTimePadAlgorithm.SHA256;
                }
                
                if(algorithm_value == "SHA512"){
                    algorithm = OneTimePadAlgorithm.SHA512;
                }
            }
            
            if(uri_params.contains ("digits")){
                var digits_value = uri_params["digits"];
                digits = int.parse(digits_value);
            }
            
            if(uri_params.contains ("counter")){
                var counter_value = uri_params["counter"];
                counter = int64.parse(counter_value);
            }
            
            if(uri_params.contains ("period")){
                var period_value = uri_params["period"];
                period = int.parse(period_value);
            }
            
            if(issuer == null && account_name.contains(":")) {
                var account_name_parts = account_name.split(":",2);
                issuer = account_name_parts[0];
                account_name = account_name_parts[1];
            }

            account_name = get_cleaned_account_name (issuer, account_name);
            account_name_display = account_name;
        }
    }
    
    public OneTimePad.from_keyfile(KeyFile file) throws KeyFileError {
        pad_type = (OneTimePadType)file.get_integer("PadSettings","PadType");
        issuer = file.get_string("PadSettings","Issuer");
        account_name = file.get_string("PadSettings","AccountName");

        account_name = get_cleaned_account_name (issuer, account_name);

        if (file.has_key("PadSettings", "Secret")) {
            secret = file.get_string("PadSettings","Secret");
        }

        algorithm = (OneTimePadAlgorithm)file.get_integer("PadSettings","Algorithm");
        digits = file.get_integer("PadSettings","Digits");
        counter = file.get_int64("PadSettings","Counter");
        period = file.get_integer("PadSettings","Period");

        if (file.has_group ("Additional Data") && file.has_key ("Additional Data", "Note")) {
            note = file.get_string ("Additional Data", "Note");
        } else {
            note = "";
        }

        if (file.has_group ("Additional Data")) {
            if (file.has_key ("Additional Data", "Note")) {
                note = file.get_string ("Additional Data", "Note");
            } else {
                note = "";
            }

            if (file.has_key ("Additional Data", "Account Display Name")) {
                account_name_display = file.get_string ("Additional Data", "Account Display Name");
            } else {
                account_name_display = account_name;
            }

            if (file.has_key ("Additional Data", "Modified")) {
                modified_at = file.get_int64 ("Additional Data", "Modified");
            }
        } else {
            note = "";
            account_name_display = account_name;
        }
    }
    
    public OneTimePad.from_aegis_vault_entry (AegisVaultContent.AegisVaultEntry entry) throws OneTimePadError {

        AegisVaultContent.AegisVaultEntryInfo? info = null;

        // counter-based entries have no period; keep the usual default like a pad from a URI
        period = 30;

        if (entry is AegisVaultContent.AegisTotpVaultEntry) {
            AegisVaultContent.AegisTotpVaultEntry totp_entry = (AegisVaultContent.AegisTotpVaultEntry)entry;
            pad_type = OneTimePadType.TOTP;
            period = totp_entry.info.period;
            info = totp_entry.info;
        }

        if (entry is AegisVaultContent.AegisHotpVaultEntry) {
            AegisVaultContent.AegisHotpVaultEntry hotp_entry = (AegisVaultContent.AegisHotpVaultEntry)entry;
            pad_type = OneTimePadType.HOTP;
            counter = hotp_entry.info.counter;
            info = hotp_entry.info;
        }

        if (info == null) {
            throw new OneTimePadError.UNKNOWN_PAD_TYPE(_("Cannot determine passcode type"));
        }

        issuer = entry.issuer;
        account_name = entry.name;
        secret = info.secret;

        switch (info.algo) {
            case "SHA1":
                algorithm = OneTimePadAlgorithm.SHA1;
                break;
            case "SHA256":
                algorithm = OneTimePadAlgorithm.SHA256;
                break;
            case "SHA512":
                algorithm = OneTimePadAlgorithm.SHA512;
                break;
        }

        digits = info.digits;
        note = entry.note;

        account_name = get_cleaned_account_name (issuer, account_name);
        account_name_display = account_name;

        // sync extensions, only present in backups made by Mauborgne
        if (entry.display_name != null && entry.display_name != "") {
            account_name_display = entry.display_name;
        }

        modified_at = entry.modified;
    }

    /** A detached copy with the same identity and data (the secret is not copied). */
    public OneTimePad.clone_of (OneTimePad other) {
        issuer = other.issuer;
        account_name = other.account_name;
        copy_from (other);
    }

    public static int64 now_ms () {
        return GLib.get_real_time () / 1000;
    }

    /** Records that the pad's data changed just now. Each call moves the time forward, even within a millisecond. */
    public void touch () {
        modified_at = int64.max (now_ms (), modified_at + 1);
    }

    /** Copies everything except the identity (issuer and account name) from another pad. */
    public void copy_from (OneTimePad other) {
        pad_type = other.pad_type;
        account_name_display = other.account_name_display;
        algorithm = other.algorithm;
        digits = other.digits;
        counter = other.counter;
        period = other.period;
        note = other.note;
        modified_at = other.modified_at;
    }

    public KeyFile to_keyfile() {
        var file = new KeyFile ();
        file.set_integer("PadSettings","PadType",pad_type);
        file.set_string("PadSettings","Issuer",issuer);
        file.set_string("PadSettings","AccountName",account_name);
        file.set_integer("PadSettings","Algorithm",algorithm);
        file.set_integer("PadSettings","Digits",digits);
        file.set_int64("PadSettings","Counter",counter);
        file.set_integer("PadSettings","Period",period);
        
        file.set_string ("Additional Data", "Note", note);
        file.set_string ("Additional Data", "Account Display Name", account_name_display);
        file.set_int64 ("Additional Data", "Modified", modified_at);

        return file;
    }
    
    public async string to_uri () throws Error {
        var secret_value = yield lookup_secret ();

        return build_uri (secret_value);
    }

    internal string build_uri (string secret_value) {
        var sb = new StringBuilder ();
        sb.append("otpauth://");

        switch(pad_type) {
            case TOTP:
                sb.append("totp");
                break;
            case HOTP:
                sb.append("hotp");
                break;
        }

        sb.append("/");
        sb.append(Uri.escape_string(issuer));
        sb.append(":");
        sb.append(Uri.escape_string(account_name));

        sb.append("?secret=");
        sb.append(secret_value);

        sb.append("&issuer=");
        sb.append(Uri.escape_string(issuer));

        if(algorithm != OneTimePadAlgorithm.SHA1){
            sb.append("&algorithm=");

            switch(algorithm) {
                case SHA1:
                    sb.append("SHA1");
                    break;
                case SHA256:
                    sb.append("SHA256");
                    break;
                case SHA512:
                    sb.append("SHA512");
                    break;
            }
        }

        if (digits != 6) {
            sb.append("&digits=");
            sb.append_printf("%d",digits);
        }

        if(pad_type == OneTimePadType.HOTP){
            sb.append("&counter=");
            sb.append_printf("%lld",counter + 1);
        }

        if(pad_type == OneTimePadType.TOTP && period != 30){
            sb.append("&period=");
            sb.append_printf("%d",period);
        }

        return (string)sb.data;
    }

    public async AegisVaultContent.AegisVaultEntry to_aegis_vault_entry () throws Error {
        var secret_value = yield lookup_secret ();

        return build_aegis_vault_entry (secret_value);
    }

    internal AegisVaultContent.AegisVaultEntry build_aegis_vault_entry (string secret_value) {
        AegisVaultContent.AegisVaultEntry? entry = null;
        AegisVaultContent.AegisVaultEntryInfo? info = null;

        if (pad_type == OneTimePadType.TOTP) {
            var totp_entry = new AegisVaultContent.AegisTotpVaultEntry ();
            entry = totp_entry;
            totp_entry.info = new AegisVaultContent.AegisTotpVaultEntryInfo ();
            info = totp_entry.info;

            totp_entry.info.period = period;
        }

        if (pad_type == OneTimePadType.HOTP) {
            var hotp_entry = new AegisVaultContent.AegisHotpVaultEntry ();
            entry = hotp_entry;
            hotp_entry.info = new AegisVaultContent.AegisHotpVaultEntryInfo ();
            info = hotp_entry.info;

            hotp_entry.info.counter = counter;
        }

        entry.uuid = GLib.Uuid.string_random();
        entry.name = account_name;
        entry.issuer = issuer;
        entry.note = note;
        entry.modified = modified_at;
        entry.display_name = account_name_display;

        info.secret = secret_value;

        switch (algorithm) {
            case OneTimePadAlgorithm.SHA1:
                info.algo = "SHA1";
                break;
            case OneTimePadAlgorithm.SHA256:
                info.algo = "SHA256";
                break;
            case OneTimePadAlgorithm.SHA512:
                info.algo = "SHA512";
                break;
        }

        info.digits = digits;

        return entry;
    }

    public Variant to_variant_identifier () {
        return new Variant("(ss)", issuer, account_name);
    }

    public string get_file_name() {
        return issuer + "_" + account_name + ".txt";
    }
    
    public string get_file_name_with_issuer_in_account_name () {
        return issuer + "_" + issuer + ":" + account_name + ".txt";
    }

    public async string get_otp_code () {
        string? secret_value = null;

        try {
            yield save_secret ();
            secret_value = yield lookup_secret ();
        } catch (VaultError.LOCKED e) {
            return _("Locked");
        } catch (VaultError.DAMAGED e) {
            // not "delete it": a deletion would sync to the backup that can bring it back
            return _("Cannot be opened. Restore from Cloud Backup");
        } catch (Error e) {
            warning ("Could not read a passcode's secret: %s", e.message);
        }

        if (secret_value == null) {
            return _("Invalid Secret. Please delete and re-import");
        }

        return generate_code (secret_value) ?? "";
    }

    /**
     * Generates the current code for the given base32 secret. TOTP codes use
     * the current time unless unix_time is given; HOTP codes advance the counter.
     */
    internal string? generate_code (string secret_value, int64 unix_time = -1) {
        Cotp.Error error = Cotp.Error.NO_ERROR;
        string? code = null;

        switch(pad_type) {
            case TOTP:
                if (unix_time >= 0) {
                    code = Cotp.get_totp_at(secret_value, (long) unix_time, digits, period, get_cotp_algorithm(algorithm), out error);
                } else {
                    code = Cotp.get_totp(secret_value, digits, period, get_cotp_algorithm(algorithm), out error);
                }
                break;
            case HOTP:
                code = Cotp.get_hotp(secret_value, (long) (++counter), digits, get_cotp_algorithm(algorithm), out error);
                touch ();
                break;
        }

        if (code == null) {
        }

        return code;
    }
    
    public int get_remaining_time () {
        var current_date_time = new DateTime.now_utc();
        var time = current_date_time.to_unix();
        
        var base_period = (time / period);
        var next_time = (base_period + 1) * period;
        
        return (int)(next_time - time);
    }
    
    public async bool clear_secret () {
        var attributes = get_secret_attributes ();

        return yield Secret.password_clearv (schema, attributes, null);
    }

    /** Keeps a new secret in the keyring. It stays here, and nothing changes, if the vault is locked. */
    public async void save_secret () throws Error {
        if (secret == null) {
            return;
        }

        var stored = Vault.get_default ().seal (secret);

        if ((yield lookup_stored_secret ()) != null) {
            yield clear_secret ();
        }

        yield store_secret (stored);
        secret = null;
    }

    /** Seals a secret saved before there was a vault. */
    public async void seal_stored_secret () throws Error {
        var vault = Vault.get_default ();
        var plain = yield lookup_stored_secret ();

        if (plain == null || Vault.is_sealed (plain)) {
            return;
        }

        var stored = vault.seal (plain);

        yield store_secret (stored);

        if ((yield lookup_stored_secret ()) != stored) {
            yield store_secret (plain);
            throw new VaultError.DAMAGED ("The keyring did not keep the sealed secret");
        }
    }

    private static Cotp.Algorithm get_cotp_algorithm(OneTimePadAlgorithm algorithm) {
        switch (algorithm) {
            case OneTimePadAlgorithm.SHA1:
                return Cotp.Algorithm.SHA1;
            case OneTimePadAlgorithm.SHA256:
                return Cotp.Algorithm.SHA256;
            case OneTimePadAlgorithm.SHA512:
                return Cotp.Algorithm.SHA512;
        }
        
        return 0;
    }

    private async void store_secret(string secret_value) throws Error {

        var attributes = get_secret_attributes ();

        var secret_label = issuer + ": " + account_name;

        yield Secret.password_storev(schema, attributes, Secret.COLLECTION_DEFAULT, secret_label, secret_value, null);
    }

    /** The secret, or null if the keyring has none. Throws while the vault is locked. */
    internal async string? lookup_secret () throws Error {
        var stored = yield lookup_stored_secret ();

        return stored == null ? null : Vault.get_default ().open (stored);
    }

    /* as the keyring holds it, which may be sealed */
    private async string? lookup_stored_secret () throws Error {
        var attributes = get_secret_attributes ();

        var secret_value = yield Secret.password_lookupv(schema, attributes, null);

        if (secret_value == null) {
            var attributes_with_issuer_in_account_name = get_secret_attributes (true);
            secret_value = yield Secret.password_lookupv(schema, attributes_with_issuer_in_account_name, null);

            if (secret_value != null) {
                yield store_secret (secret_value);
                yield Secret.password_clearv (schema, attributes_with_issuer_in_account_name, null);
            }
        }

        return secret_value;
    }

    private GLib.HashTable<string,string> get_secret_attributes (bool use_issuer_in_account_name = false) {

        var account_name_for_lookup = account_name;

        if (use_issuer_in_account_name) {
            account_name_for_lookup = issuer + ":" + account_name;
        }

        var attributes = new GLib.HashTable<string,string> (str_hash, str_equal);
        attributes["issuer"] = issuer;
        attributes["account_name"] = account_name_for_lookup;

        return attributes;
    }

    private string get_cleaned_account_name(string issuer, string account_name) {

        var prefix = issuer + ":";
        var prefix_length = prefix.char_count ();

        if(account_name.has_prefix(prefix)) {
            return account_name.substring(prefix_length);
        }

        return account_name;
    }
}

public enum OneTimePadType {
    TOTP = 0,
    HOTP = 1
}

public enum OneTimePadAlgorithm {
    SHA1 = 0,
    SHA256 = 1,
    SHA512 = 2
}
