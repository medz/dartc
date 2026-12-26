# tls

> [!WARNING]
> This is a development preview. **Nobody outside the project has audited this
> code.** Do not protect anything with it.

The client of TLS 1.3 and 1.2 for Dart programs, in Dart alone, so that a program
speaks TLS the same way everywhere. Only on macOS, iOS and Windows it calls the
system, to ask whom that trusts. It is for programs that the Dart SDK or [dartc](https://github.com/medz/dartc) compiles,
not for the web.

```dart
import 'package:tls/io.dart';

final socket = await TlsSocket.connect('example.com', 443);
```

A `TlsSocket` is a `Socket` of `dart:io`. `HttpClient` uses it too, except
through a proxy:

```dart
final client = HttpClient()
  ..connectionFactory = (url, proxyHost, proxyPort) => url.isScheme('https')
      ? TlsSocket.startConnect(url.host, url.port)
      : Socket.startConnect(proxyHost ?? url.host, proxyPort ?? url.port);
```

- `TlsSocket.secure` goes on with TLS over a connection that exists, also one
  that began in another protocol.
- Without `roots`, the client trusts whom the system trusts.
  [SECURITY.md](SECURITY.md#certificates) says what differs between systems.
  `TlsRoots.pem` reads other roots, which are judged alike on every system.
- A server that asks for a certificate gets that of `identity`, once the client
  trusts the server. `TlsIdentity.pem` reads it with its private key, which is of
  RSA, P-256 or P-384, and `TlsIdentity.pkcs12` reads a `.p12` or `.pfx` file. A
  password can protect either. The modulus of a key of RSA has an even number of
  bits, as that of all common ones.
- `package:tls/tls.dart` has the client without `dart:io`. It takes the bytes
  that arrive and gives those to send.

There is no server, no resumption of sessions and no early data yet.

## Inside

These are the algorithms that TLS needs:

| Algorithm | Library |
| --- | --- |
| SHA-256, SHA-384, SHA-512 | `src/hash.dart` |
| HMAC, HKDF | `src/hmac.dart` |
| ChaCha20-Poly1305 | `src/chacha20_poly1305.dart` |
| AES-128-GCM, AES-256-GCM | `src/aes_gcm.dart` |
| X25519 | `src/x25519.dart` |
| P-256 and P-384 for keys and signatures | `src/curve.dart` |
| RSA signatures of PKCS #1 v1.5 and PSS | `src/rsa.dart` |

Files with a password also need SHA-1, MD5, AES, DES and RC2, in
`src/password.dart` and `src/block_cipher.dart`. No connection uses these.

None of them is public. They exist for TLS, and are no library of cryptography for
other uses.

It also decides whether the certificate of a server is to be trusted, in
`src/trust.dart`. That follows [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280)
for the chain and [RFC 9525](https://www.rfc-editor.org/rfc/rfc9525) for the name
of the server. The caller brings the roots. `src/system_roots.dart` reads those
of Linux and Android. macOS, iOS and Windows do not tell theirs, so
`src/system_trust.dart` asks them about the certificate.

`src/client.dart` is the client, of TLS 1.3 as
[RFC 9846](https://www.rfc-editor.org/rfc/rfc9846) describes it, and of TLS 1.2
as [RFC 9325](https://www.rfc-editor.org/rfc/rfc9325) recommends it. It does not
touch the network, and stops before it says anything to a server whose
certificate nobody has judged. `src/socket.dart` joins it to a socket.

[SECURITY.md](SECURITY.md) says what the code promises about secrets.

## Tests

`dart test` runs the vectors of the standards, those of
[Wycheproof](https://github.com/C2SP/wycheproof), and the chains of
[x509-limbo](https://github.com/C2SP/x509-limbo), and files of
[BoringSSL](https://boringssl.googlesource.com/boringssl). The first run fetches
the last three, each at a fixed commit. `test/limbo_test.dart` lists the chains that are
judged otherwise here, and why. `test/tls_test.dart` at the root of the
repository compiles the same tests with dartc, and watches the compiled
algorithms use secrets.

`test/openssl_test.dart` talks to the server of OpenSSL, with each suite, group
and kind of key, and needs the `openssl` command. `dart test -P servers` asks real
servers in the Internet. `test/system_trust_test.dart` needs macOS or Windows.

`dart test -P bogo` lets the client talk to the servers of BoGo, the tests of
[BoringSSL](https://boringssl.googlesource.com/boringssl), most of which do
something wrong. It needs Git and Go. `test/bogo/bogo_test.dart` lists the cases
that end otherwise here, and why.

[`benchmark/speed.dart`](benchmark/speed.dart) prints how fast each algorithm
is. Compile it with either compiler, and compare with `openssl speed`.
