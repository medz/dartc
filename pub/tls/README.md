# tls

> [!WARNING]
> This is a development preview. It cannot open a connection: there is no
> handshake, no check of certificates and no public library yet. **Nobody
> outside the project has audited this code.** Do not protect anything with it.

The package is to be TLS 1.3 and 1.2 for Dart programs, in Dart alone. It loads
no library of the system, so a program will behave the same everywhere. It is
for programs that the Dart SDK or [dartc](https://github.com/medz/dartc)
compiles, not for the web.

So far it holds some of the algorithms that TLS 1.3 needs:

| Algorithm | Library |
| --- | --- |
| SHA-256, SHA-384, SHA-512 | `src/hash.dart` |
| HMAC, HKDF | `src/hmac.dart` |
| ChaCha20-Poly1305 | `src/chacha20_poly1305.dart` |
| AES-128-GCM, AES-256-GCM | `src/aes_gcm.dart` |
| X25519 | `src/x25519.dart` |
| P-256 for keys and signatures, P-384 for signatures | `src/curve.dart` |
| RSA signatures of PKCS #1 v1.5 and PSS | `src/rsa.dart` |

They are not public. They exist for TLS, and are no library of cryptography for
other uses.

[SECURITY.md](SECURITY.md) says what the code promises about secrets.

## Tests

`dart test` runs the vectors of the standards and those of
[Wycheproof](https://github.com/C2SP/wycheproof), which the first run fetches at
a fixed commit. `test/tls_test.dart` at the root of the repository compiles the
same tests with dartc, and watches the compiled algorithms use secrets.

[`benchmark/speed.dart`](benchmark/speed.dart) prints how fast each algorithm
is. Compile it with either compiler, and compare with `openssl speed`.
