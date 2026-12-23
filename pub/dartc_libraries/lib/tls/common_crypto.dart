part of 'tls.dart';

// The ciphers of macOS.

void _deriveOnMacos(
  _Digest digest,
  Uint8List password,
  Uint8List salt,
  int rounds,
  Bytes key,
) {
  const pkcs5 = 2;
  _ccKeyDerivation(
    pkcs5,
    startOf(password),
    password.length,
    startOf(salt),
    salt.length,
    digest._code,
    rounds,
    addressOf(key),
    key.length,
  );
}

/// Gives how many bytes of [result] are the text, or null.
int? _decryptOnMacos(
  _Cipher cipher,
  Uint8List data,
  Uint8List key,
  Uint8List block,
  Bytes result,
) {
  const decrypts = 1;
  const withPadding = 1;
  final length = Bytes(8);
  final status = _ccCrypt(
    decrypts,
    cipher._code,
    withPadding,
    startOf(key),
    key.length,
    startOf(block),
    startOf(data),
    data.length,
    addressOf(result),
    result.length,
    addressOf(length),
  );
  return status == 0 ? length.getInt64(0) : null;
}

@Native<
  Int32 Function(
    Uint32,
    Uint32,
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
  )
>(symbol: 'CCCrypt', isLeaf: true)
external int _ccCrypt(
  int operation,
  int algorithm,
  int options,
  int key,
  int keySize,
  int block,
  int data,
  int size,
  int result,
  int room,
  int length,
);

@Native<
  Int Function(
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    Uint32,
    Uint32,
    IntPtr,
    IntPtr,
  )
>(symbol: 'CCKeyDerivationPBKDF', isLeaf: true)
external int _ccKeyDerivation(
  int algorithm,
  int password,
  int length,
  int salt,
  int saltLength,
  int digest,
  int rounds,
  int key,
  int size,
);
