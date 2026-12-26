# What this package promises about secrets

Nobody outside the project has audited this code. Report a vulnerability as the
[security policy](https://github.com/medz/dartc/security/policy) of the
repository says.

## Time

How long the code runs, and which memory it uses, must not tell what a key or
another secret is. The code is written for that:

- A secret is added, subtracted, multiplied, shifted by a known distance and
  combined bit by bit. It is never compared, never an index, never divided and
  never the distance of a shift.
- Secrets are in lists of a fixed type and size, such as `Uint32List`.
- A number made from a secret stays from −2^62 to 2^62 − 1, which the Dart VM
  holds without an object of its own. SHA-384, SHA-512, AES-GCM, X25519,
  ML-KEM, the curves of NIST and signatures of RSA are the exceptions. Their words, or
  products, have 64 bits.
  Whether the Dart VM allocates for one of these can depend on a secret, and so
  can the time.
- Signatures are checked with `BigInt`, whose time tells the numbers. All of
  them are public. They are not made with it.
- How long it takes to read a private key from its file may tell something of the
  key or of its password. A program should read it once, and use the same
  `TlsIdentity` for all of its connections.

That a sealed text was altered is no secret, and shows. Where it was altered
does not.

What that is worth depends on the compiler:

- **dartc**: checked for each change, on Linux x64 and ARM64. A program computes
  with each of several secrets, and every instruction it executes, and every
  address it reads or writes, must be the same from its start to its end. No
  division may take a secret. AES-GCM is checked twice: with the instructions
  that a processor has for it, and as it runs on one without them. Which way it
  goes depends only on the processor. Valgrind also follows a secret through the
  program, and reports any branch or address that it decides. The check covers
  that program, so it is evidence, not a proof. It does not see what a processor does ahead
  of the program, one that fetches from what looks like an address in the data,
  or one whose multiplication takes longer for some numbers.
- **The Dart SDK**: not checked. The Dart VM compiles a function again while it
  runs, may turn a mask into a branch, and may allocate an object for a number
  beyond 2^62. Where it compresses pointers, that limit is 2^30.
- Processors with 32 bits are out of scope.

## Memory

Keys are overwritten after use. In a program that dartc compiles, that removes
them. The Dart VM moves objects, and may leave a copy behind. Neither promises
anything about registers, those for vectors included, the stack or what the
system writes to disk.

## Connections

- The client only asks for a connection, and says why it gives up, before the
  server has proved that it has the key of its certificate and the caller has
  said that this is the server that was meant. No text of the server is shown
  before that either.
- A server shows no text of a client that has to say who it is, and sends none
  itself, before the client has proved that it has the key of its certificate and
  the caller has said that this is somebody to talk to.
- What a side cannot accept ends the connection with an alert. After that, no
  text is shown and none is sent.
- The end of the network without a word of the server is a failure, since
  somebody may have cut the connection. Many servers of HTTP end that way, so
  what came before counts if its own length says that it is whole. An answer of
  HTTP without a length may be cut. The `HttpClient` of the Dart SDK takes it as
  whole nevertheless, and that of dartc does not.
- A message has at most 128 KiB, so nobody can fill the memory with one. It can
  change its key, or say something else that leads nowhere, at most 32 times in a
  row. There is no limit for tickets and empty texts, which the standard wants to
  be ignored, and which cost the other side as much.
- Each key of TLS 1.3 protects at most 2^23 records. TLS 1.2 has only one, so a
  connection with AES-GCM ends after 2^24.5.
- A `TlsServerSocket` ends a connection with a client that takes longer than its
  `patience` to come to an agreement. It does not limit how many there are.
- A server of TLS 1.2 has to know the extension against confused connections
  ([RFC 5746](https://www.rfc-editor.org/rfc/rfc5746)), and nothing is
  negotiated again. One without the extended main secret
  ([RFC 7627](https://www.rfc-editor.org/rfc/rfc7627)) is accepted, since
  nothing here depends on it: no session is resumed, and the key exchange gives
  no two connections the same secret.
- A server gets to know who the client is only after somebody has accepted that
  server. TLS 1.2 shows the certificate to everybody on the way.
- A signature of RSA is checked before it goes out, since a wrong one can tell the
  key. That of a curve is not. It takes a secret number from the key, the text and
  random bytes together
  ([RFC 6979](https://www.rfc-editor.org/rfc/rfc6979#section-3.6)), so that
  neither bad random bytes nor two signatures of which one is wrong tell the key.
- The lengths of records tell how much is sent, since nothing pads them.
- `keyLog` gives the secrets of a connection away. It is for finding errors.

## Files

A password is worth what the program that wrote the file made of it. MD5, DES and
RC2 are only there to read old files, and protect nothing today. Anybody can read
a certificate that RC2 with 40 bits encrypts.

## Certificates

The other side chooses the bytes of its certificate, so nothing trusts them before a
root vouches for them. Reading them needs no recursion, checks every length, and
fails only with a `TlsFailure`. The search for a root checks at most 100
signatures, allows at most six certificates between that of the other side
and the root, and compares a limited number of bytes of names.

- Nothing asks whether a certificate was **revoked**.
- Signatures with SHA-1 or MD5, RSA keys of less than 2,048 bits, and keys that
  are not of RSA, P-256 or P-384 are refused. The signature of a root on itself
  is not looked at, since whoever chose the root trusts its key.
- The name of a server is compared with the alternative names of the
  certificate, never with its subject.
- A signer is found by the bytes of its name. One that writes its name in
  another way in the certificates that it signs is not found.
- A root limits the certificates below it as any other signer does.
- A program can also trust the certificate of a server itself, by giving it as a
  root. It then holds for its own names and until its own end.
- Limits for hosts, addresses and directories are applied. Where a signer sets
  a limit for another kind of name, a certificate with such a name is refused.
- On Android, the roots of the system count, but for those that the user turned
  off in the settings. Those that a user or an administrator added do not, as for
  most apps. What the app says about networks in its `network_security_config`
  is not read.

macOS, iOS and Windows only tell whether they trust a certificate, not whom they
trust. Without other roots, they decide after this package has checked the name,
and that the key and the signature of the certificate are of a kind from above.
What the server sent besides is left out where they are not. So:

- What these systems demand holds too. macOS and iOS want public certificates to
  be short-lived and in public logs.
- They refuse what their makers have put on a list of certificates that nobody
  should trust, some revoked ones among them.
- Windows loads a root from Microsoft when a certificate needs it. The program
  goes on meanwhile. Nothing loads a certificate that the server has left out,
  but the system may have it from before.
- Windows from before January 2020 without updates can be made to trust a
  false root ([CVE-2020-0601](https://nvd.nist.gov/vuln/detail/CVE-2020-0601)).
  This package does not hand it one, but other code in the program might.
