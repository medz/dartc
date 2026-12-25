## Unreleased

- Certificates of servers: reading them, the path to a root, the names and their
  limits, and the roots of Linux and Android.
- The records of TLS 1.3 and 1.2, and the keys that they come from.
- The client of TLS 1.3 and 1.2, which leaves the network to its caller.
- With dartc, X25519, P-256 and RSA take half to a third of the time, and P-384
  a fifth to a third less. With the Dart SDK, the curves of NIST and RSA are
  faster too, but X25519 can take a fifth longer.

- AES-GCM uses the instructions for AES if dartc compiles it and the processor
  has them. It is then about as fast as OpenSSL is with 128-bit registers.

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
