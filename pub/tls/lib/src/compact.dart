/// What a program can leave out.
library;

/// Whether the program is built with `-Dtls.compact=true`, which makes it about
/// 20 KB smaller. It then exchanges keys without ML-KEM, so that a quantum
/// computer could read later what somebody keeps of the connection now, and
/// knows no ChaCha20-Poly1305, so that it takes longer on a processor without
/// instructions for AES. Whom it trusts stays the same.
const isCompact = bool.fromEnvironment('tls.compact');
