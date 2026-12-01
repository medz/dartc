// Compare the logged TLS 1.3 exporter master secret with the actual exporter
// of Apple's LibreSSL, which exposes RFC 8446 section 7.5 but no key logger.
#include <CommonCrypto/CommonDigest.h>
#include <CommonCrypto/CommonHMAC.h>

static void expand(const unsigned char *secret, size_t digest_len,
                   const char *label, const unsigned char *context,
                   size_t size, unsigned char *out) {
  unsigned char info[128] = {0, (unsigned char)size};
  size_t length = strlen(label);
  info[2] = (unsigned char)length;
  memcpy(info + 3, label, length);
  info[3 + length] = (unsigned char)digest_len;
  memcpy(info + 4 + length, context, digest_len);
  info[4 + length + digest_len] = 1;  // The first HKDF-Expand block.
  CCHmac(digest_len == 32 ? kCCHmacAlgSHA256 : kCCHmacAlgSHA384,
         secret, digest_len, info, 5 + length + digest_len, out);
}

static void check_exporter(void *library, void *ssl, const unsigned char *random) {
  int (*export_keys)(void *, unsigned char *, size_t, const char *, size_t,
                     const unsigned char *, size_t, int) =
      dlsym(library, "SSL_export_keying_material");
  unsigned char observed[32], secret[48], empty[48], derived[48], result[48];
  char random_hex[65], secret_hex[97];
  assert(export_keys);
  assert(export_keys(ssl, observed, 32, "dartc", 5, NULL, 0, 0) == 1);
  assert(scanf("EXPORTER_SECRET %64s %96s", random_hex, secret_hex) == 2);
  size_t size = strlen(secret_hex) / 2;
  assert(strlen(random_hex) == 64 && (size == 32 || size == 48));
  for (size_t i = 0; i < size; i++) {
    unsigned byte;
    assert(sscanf(secret_hex + i * 2, "%2x", &byte) == 1);
    secret[i] = (unsigned char)byte;
    if (i < 32) {
      assert(sscanf(random_hex + i * 2, "%2x", &byte) == 1);
      assert(random[i] == byte);
    }
  }
  if (size == 32)
    CC_SHA256("", 0, empty);
  else
    CC_SHA384("", 0, empty);
  expand(secret, size, "tls13 dartc", empty, size, derived);
  expand(derived, size, "tls13 exporter", empty, 32, result);
  assert(memcmp(observed, result, sizeof(observed)) == 0);
  printf("VERIFIED %s\n", random_hex);
}
