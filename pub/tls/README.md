# tls

> [!IMPORTANT]
> **Nobody outside the project has audited this code.** The checks that it goes
> through are [below](#tests), and [SECURITY.md](SECURITY.md) says what it
> promises. Where you need an audited TLS, use the `SecureSocket` of the Dart SDK.

Clients and servers of TLS 1.3 and 1.2 for Dart programs, in Dart alone, so that
a program speaks TLS the same way everywhere. Only on macOS, iOS and Windows
a client calls the system, to ask whom that trusts. It is for programs that the
Dart SDK or [dartc](https://github.com/medz/dartc) compiles, not for the web.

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

A `TlsServerSocket` waits for clients, also for those of an `HttpServer`:

```dart
final server = HttpServer.listenOn(
  await TlsServerSocket.bind(
    InternetAddress.anyIPv4,
    443,
    identity: TlsIdentity.pem(certificates, privateKey),
    protocols: ['http/1.1'],
  ),
);
```

- With `roots`, a client has to show a certificate that comes from one of them.
- `onFailure` learns of clients with which there is no connection.
- `TlsSocket.serve` goes on with TLS over a connection that a client made.
- A server has one identity, whatever name a client asks for.
- An `HttpServer` does not know that the connection is secure, so the
  `requestedUri` of its requests begins with `http:` and their `certificate` is
  null.

`package:tls/tls.dart` has both sides without `dart:io`. They take the bytes that
arrive and give those to send.

There is no resumption of sessions and no early data.

Keys are exchanged with X25519 and ML-KEM-768 together where both sides know that,
so that a quantum computer of a later time cannot read what somebody records
today. Certificates do not have such signatures yet.

A program that is built with `-Dtls.compact=true` is about 20 KB smaller. It leaves
out ML-KEM-768 and ChaCha20-Poly1305, so what somebody records of it is not safe
from such a computer, and a processor without instructions for AES takes longer.
Whom it trusts stays the same. dartc itself is built so, since it only gets
packages, most of them public.

## Inside

These are the algorithms that TLS needs:

| Algorithm | Library |
| --- | --- |
| SHA-256, SHA-384, SHA-512 | `src/hash.dart` |
| HMAC, HKDF | `src/hmac.dart` |
| ChaCha20-Poly1305 | `src/chacha20_poly1305.dart` |
| AES-128-GCM, AES-256-GCM | `src/aes_gcm.dart` |
| X25519 | `src/x25519.dart` |
| ML-KEM-768 | `src/ml_kem.dart` |
| P-256 and P-384 for keys and signatures | `src/curve.dart` |
| RSA signatures of PKCS #1 v1.5 and PSS | `src/rsa.dart` |

Files with a password also need SHA-1, MD5, AES, DES and RC2, in
`src/password.dart` and `src/block_cipher.dart`. No connection uses these.

None of them is public. They exist for TLS, and are no library of cryptography for
other uses.

It also decides whether the certificate of the other side is to be trusted, in
`src/trust.dart`. That follows [RFC 5280](https://www.rfc-editor.org/rfc/rfc5280)
for the chain and [RFC 9525](https://www.rfc-editor.org/rfc/rfc9525) for the name
of the server. The caller brings the roots. `src/system_roots.dart` reads those
of Linux and Android. macOS, iOS and Windows do not tell theirs, so
`src/system_trust.dart` asks them about the certificate.

`src/client.dart` and `src/server.dart` are the two sides, of TLS 1.3 as
[RFC 9846](https://www.rfc-editor.org/rfc/rfc9846) describes it, and of TLS 1.2
as [RFC 9325](https://www.rfc-editor.org/rfc/rfc9325) recommends it. They do not
touch the network, and stop before they say anything more to another side whose
certificate nobody has judged. `src/socket.dart` joins them to a socket.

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

`test/openssl_test.dart` talks to the server of OpenSSL, and
`test/server_socket_test.dart` to its client, with each suite, group and kind of
key. Both need the `openssl` command. `dart test -P servers` asks real
servers in the Internet. `test/system_trust_test.dart` needs macOS or Windows.

`dart test -P bogo` lets both sides talk to BoGo, the tests of
[BoringSSL](https://boringssl.googlesource.com/boringssl), which mostly does
something wrong. It needs Git and Go. `test/bogo/bogo_test.dart` lists the cases
that end otherwise here, and why.

[`benchmark/speed.dart`](benchmark/speed.dart) prints how fast each algorithm
is. Compile it with either compiler, and compare with `openssl speed`.
