/* The few GnuTLS calls passkeys need; the gnutls.vapi shipped with Vala does not bind them. */
[CCode (cheader_filename = "gnutls/gnutls.h,gnutls/x509.h,gnutls/abstract.h")]
namespace Gtls {
    [CCode (cname = "GNUTLS_DIG_SHA256")]
    public const int SHA256;
    [CCode (cname = "GNUTLS_PK_ECDSA")]
    public const int PK_ECDSA;
    [CCode (cname = "GNUTLS_PK_RSA")]
    public const int PK_RSA;
    [CCode (cname = "GNUTLS_SIGN_ECDSA_SHA256")]
    public const int SIGN_ECDSA_SHA256;
    [CCode (cname = "GNUTLS_SIGN_RSA_SHA256")]
    public const int SIGN_RSA_SHA256;
    [CCode (cname = "GNUTLS_X509_FMT_DER")]
    public const int FMT_DER;
    [CCode (cname = "GNUTLS_PRIVKEY_IMPORT_COPY")]
    public const uint IMPORT_COPY;
    [CCode (cname = "GNUTLS_PKCS_PLAIN")]
    public const int PKCS_PLAIN;
    [CCode (cname = "GNUTLS_CURVE_TO_BITS (GNUTLS_ECC_CURVE_SECP256R1)")]
    public const uint P256_BITS;

    [CCode (cname = "gnutls_datum_t", has_type_id = false, destroy_function = "")]
    public struct Datum {
        public uint8* data;
        public uint size;
    }

    [CCode (cname = "gnutls_free")]
    public void free (void* data);

    [Compact]
    [CCode (cname = "struct gnutls_x509_privkey_int", free_function = "gnutls_x509_privkey_deinit", has_type_id = false)]
    public class X509PrivateKey {
        [CCode (cname = "gnutls_x509_privkey_init")]
        public static int create (out X509PrivateKey key);
        [CCode (cname = "gnutls_x509_privkey_generate")]
        public int generate (int algorithm, uint bits, uint flags);
        [CCode (cname = "gnutls_x509_privkey_export2_pkcs8")]
        public int export_pkcs8 (int format, void* password, uint flags, out Datum result);
        [CCode (cname = "gnutls_x509_privkey_import_pkcs8")]
        public int import_pkcs8 (ref Datum data, int format, void* password, uint flags);
    }

    [Compact]
    [CCode (cname = "struct gnutls_privkey_st", free_function = "gnutls_privkey_deinit", has_type_id = false)]
    public class PrivateKey {
        [CCode (cname = "gnutls_privkey_init")]
        public static int create (out PrivateKey key);
        [CCode (cname = "gnutls_privkey_import_x509")]
        public int import_x509 (X509PrivateKey key, uint flags);
        [CCode (cname = "gnutls_privkey_sign_data")]
        public int sign (int digest, uint flags, ref Datum data, out Datum signature);
        [CCode (cname = "gnutls_privkey_get_pk_algorithm")]
        public int algorithm (uint* bits);
    }

    [Compact]
    [CCode (cname = "struct gnutls_pubkey_st", free_function = "gnutls_pubkey_deinit", has_type_id = false)]
    public class PublicKey {
        [CCode (cname = "gnutls_pubkey_init")]
        public static int create (out PublicKey key);
        [CCode (cname = "gnutls_pubkey_import_privkey")]
        public int import_private (PrivateKey key, uint usage, uint flags);
        [CCode (cname = "gnutls_pubkey_import")]
        public int import (ref Datum data, int format);
        [CCode (cname = "gnutls_pubkey_export2")]
        public int export (int format, out Datum result);
        [CCode (cname = "gnutls_pubkey_verify_data2")]
        public int verify (int algorithm, uint flags, ref Datum data, ref Datum signature);
    }
}
