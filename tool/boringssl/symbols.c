// The SDK looks up these functions in its selected TLS implementation.
#include <openssl/bio.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/pkcs12.h>
#include <openssl/ssl.h>
#include <stdint.h>
#include <string.h>

static const struct {
  const char *name;
  uintptr_t address;
} symbols[] = {
#define TLS_SYMBOL(f) {#f, (uintptr_t)&f}
    TLS_SYMBOL(BIO_ctrl),
    TLS_SYMBOL(BIO_free),
    TLS_SYMBOL(BIO_new),
    TLS_SYMBOL(BIO_new_mem_buf),
    TLS_SYMBOL(BIO_read),
    TLS_SYMBOL(BIO_s_mem),
    TLS_SYMBOL(BIO_write),
    TLS_SYMBOL(ERR_clear_error),
    TLS_SYMBOL(ERR_error_string_n),
    TLS_SYMBOL(ERR_get_error),
    TLS_SYMBOL(EVP_PKEY_free),
    TLS_SYMBOL(OPENSSL_sk_free),
    TLS_SYMBOL(OPENSSL_sk_num),
    TLS_SYMBOL(OPENSSL_sk_value),
    TLS_SYMBOL(PEM_read_bio_PrivateKey),
    TLS_SYMBOL(PKCS12_free),
    TLS_SYMBOL(PKCS12_parse),
    TLS_SYMBOL(SSL_CTX_add0_chain_cert),
    TLS_SYMBOL(SSL_CTX_add_client_CA),
    TLS_SYMBOL(SSL_CTX_free),
    TLS_SYMBOL(SSL_CTX_get_cert_store),
    TLS_SYMBOL(SSL_CTX_new),
    TLS_SYMBOL(SSL_CTX_set_alpn_select_cb),
    TLS_SYMBOL(SSL_CTX_set_cert_verify_callback),
    TLS_SYMBOL(SSL_CTX_set_default_verify_paths),
    TLS_SYMBOL(SSL_CTX_set_keylog_callback),
    TLS_SYMBOL(SSL_CTX_set_min_proto_version),
    TLS_SYMBOL(SSL_CTX_use_PrivateKey),
    TLS_SYMBOL(SSL_CTX_use_certificate),
    TLS_SYMBOL(SSL_do_handshake),
    TLS_SYMBOL(SSL_free),
    TLS_SYMBOL(SSL_get0_alpn_selected),
    TLS_SYMBOL(SSL_get0_param),
    TLS_SYMBOL(SSL_get_error),
    TLS_SYMBOL(SSL_get_ex_data_X509_STORE_CTX_idx),
    TLS_SYMBOL(SSL_new),
    TLS_SYMBOL(SSL_read),
    TLS_SYMBOL(SSL_select_next_proto),
    TLS_SYMBOL(SSL_set_accept_state),
    TLS_SYMBOL(SSL_set_alpn_protos),
    TLS_SYMBOL(SSL_set_bio),
    TLS_SYMBOL(SSL_set_connect_state),
    TLS_SYMBOL(SSL_set_renegotiate_mode),
    TLS_SYMBOL(SSL_set_tlsext_host_name),
    TLS_SYMBOL(SSL_set_verify),
    TLS_SYMBOL(SSL_write),
    TLS_SYMBOL(TLS_method),
    TLS_SYMBOL(X509_STORE_CTX_get0_cert),
    TLS_SYMBOL(X509_STORE_CTX_get0_untrusted),
    TLS_SYMBOL(X509_STORE_CTX_get_error),
    TLS_SYMBOL(X509_STORE_CTX_get_ex_data),
    TLS_SYMBOL(X509_STORE_add_cert),
    TLS_SYMBOL(X509_VERIFY_PARAM_set1_host),
    TLS_SYMBOL(X509_VERIFY_PARAM_set1_ip_asc),
    TLS_SYMBOL(X509_VERIFY_PARAM_set_flags),
    TLS_SYMBOL(X509_free),
    TLS_SYMBOL(X509_verify_cert),
    TLS_SYMBOL(X509_verify_cert_error_string),
    TLS_SYMBOL(d2i_AutoPrivateKey),
    TLS_SYMBOL(d2i_PKCS12),
    TLS_SYMBOL(d2i_PKCS8PrivateKey_bio),
    TLS_SYMBOL(d2i_X509),
    TLS_SYMBOL(d2i_X509_AUX),
    TLS_SYMBOL(i2d_PrivateKey),
    TLS_SYMBOL(i2d_X509),
#undef TLS_SYMBOL
};

uintptr_t dartc_boringssl_symbol(const char *name) {
  size_t low = 0, high = sizeof(symbols) / sizeof(symbols[0]);
  while (low < high) {
    size_t mid = low + (high - low) / 2;
    int order = strcmp(name, symbols[mid].name);
    if (order == 0) return symbols[mid].address;
    if (order < 0) high = mid;
    else low = mid + 1;
  }
  return 0;
}
