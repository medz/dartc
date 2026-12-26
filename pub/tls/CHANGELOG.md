## 0.1.0

The first version for programs to use. **Nobody outside the project has audited
it.** Programs that dartc compiles use it for `dart:io` on every system.

- ChaCha20-Poly1305 takes a third less time with dartc and three fifths less with
  the Dart SDK, on x64. Four blocks are encrypted at once, with vectors.
- AES-GCM takes a thirtieth of the time in programs that dartc compiles, on
  processors with instructions for AES and for products of polynomials. dartc
  finds both in the code, which is still plain Dart without tables.
- `package:tls/system.dart` lets a `TlsClient` ask the system whom it trusts.
- A client can have a certificate, its `TlsIdentity`. That reads PEM and
  PKCS #12, also with a password.
- `TlsServerSocket`, `TlsSocket.serve` and `TlsServer` are the side of the
  server, which can ask who a client is.
- Each side likes AES-128-GCM most where that is much faster than
  ChaCha20-Poly1305, which the first connection tries out, and otherwise
  ChaCha20-Poly1305. A server gives a client that has the latter first what it
  likes.
- Keys are exchanged with X25519 and ML-KEM-768 together, X25519MLKEM768, if the
  other side knows that. The first message of a client is 1.2 KB longer.
- `TlsClient` and `TlsServer` are both a `TlsConnection`.
- A connection that ends in the middle of a message fails with `decodeError`, and
  with `closeNotify` only if the last message is whole.

## 0.0.0-dev.3

The first version that opens connections. Nobody outside the project has audited
it, so do not protect anything with it. There is no server, no resumption, no
early data and no certificate of the client. It was tried with real servers on
Linux, macOS and Windows, but not on Android and iOS. Programs that dartc
compiles still use the TLS of the system, unless they ask for this one.

- Certificates of servers: reading them, the path to a root, the names and their
  limits, and the roots of Linux and Android.
- The records of TLS 1.3 and 1.2, and the keys that they come from.
- The client of TLS 1.3 and 1.2: `package:tls/tls.dart` leaves the network to its
  caller, and `package:tls/io.dart` has `TlsSocket`, which is a `Socket`.
- Without other roots, macOS, iOS and Windows decide whom to trust.
- Without instructions for AES, a download takes several times as long as with
  OpenSSL, and longest from a server that only has AES-GCM.
- With dartc, X25519, P-256 and RSA take half to a third of the time, and P-384
  a fifth to a third less. With the Dart SDK, the curves of NIST and RSA are
  faster too, but X25519 can take a fifth longer.

## 0.0.0-dev.2

All algorithms of the first version. There is still no public library and no
handshake, and nobody outside the project has audited it.

- ChaCha20-Poly1305.
- X25519.
- AES-128-GCM and AES-256-GCM.
- P-256 for keys and signatures, and P-384 for signatures.
- RSA signatures of PKCS #1 v1.5 and PSS.

## 0.0.0-dev.1

A development preview without a public library. It cannot open connections, and
nobody outside the project has audited it.

- SHA-256, SHA-384 and SHA-512.
- HMAC and HKDF.
