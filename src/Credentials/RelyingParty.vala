/**
 * Which sites a caller may act for. Everything here fails closed. A port of RelyingParty.cs from the
 * Windows and Android apps (without Android's asset links).
 */
namespace RelyingParty {

    /** A plain host name: what may go in a URL and be compared as a domain. */
    public bool is_valid_id (string rp_id) {
        if (rp_id == "localhost") {
            return true;
        }

        if (rp_id.length == 0 || rp_id.length > 253 || rp_id.index_of_char ('.') < 0
            || !Regex.match_simple ("^[a-z0-9-]+(\\.[a-z0-9-]+)+$", rp_id)
            || Hostname.is_ip_address (rp_id)) {
            return false;
        }

        // a top-level label of digits only would be an address, not a name
        var labels = rp_id.split (".");

        return !Regex.match_simple ("^[0-9]+$", labels[labels.length - 1]);
    }

    /** Names like "co.uk" belong to nobody, so nothing may be shared across them. */
    public bool is_public_suffix (string host) {
        return Soup.tld_domain_is_public_suffix (host);
    }

    /**
     * The rpId a page may use: the requested one if the origin is that host or a subdomain of it, or
     * the origin's host if none was requested. Null if not allowed.
     */
    public string? for_origin (string origin, string? requested) {
        string? scheme, host;

        try {
            var uri = Uri.parse (origin, UriFlags.NONE);
            scheme = uri.get_scheme ();
            host = uri.get_host ();

            if (uri.get_userinfo () != null) {
                return null;
            }
        } catch (UriError e) {
            return null;
        }

        if (host == null || (scheme != "https" && host != "localhost")) {
            return null;
        }

        host = Hostname.to_ascii (host);

        if (host == null) {
            return null;
        }

        host = host.down ();
        var rp_id = requested ?? host;

        if (!is_valid_id (rp_id) || (rp_id != "localhost" && is_public_suffix (rp_id))) {
            return null;
        }

        return host == rp_id || host.has_suffix ("." + rp_id) ? rp_id : null;
    }

    /** The host of a site given as a URL or a bare name, or null if it is neither. */
    public string? host_of (string site) {
        var text = site.strip ();

        if (text.index_of ("://") < 0) {
            text = "https://" + text;
        }

        try {
            var host = Uri.parse (text, UriFlags.NONE).get_host ();

            if (host == null) {
                return null;
            }

            host = Hostname.to_ascii (host);

            return host != null && is_valid_id (host.down ()) ? host.down () : null;
        } catch (UriError e) {
            return null;
        }
    }

    /** Whether a password saved for `saved` is offered on `asked`: the same host, or a subdomain of it. */
    public bool covers (string saved, string asked) {
        var a = saved.has_prefix ("www.") ? saved.substring (4) : saved;
        var b = asked.has_prefix ("www.") ? asked.substring (4) : asked;

        return a == b || (b.has_suffix ("." + a) && !is_public_suffix (a));
    }
}
