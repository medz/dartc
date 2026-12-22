part of 'tls.dart';

/// The numbers of CommonCrypto for the digests of a derivation.
const _sha1Code = 1;
const _digests = {
  '1.2.840.113549.2.7': _sha1Code,
  '1.2.840.113549.2.8': 2,
  '1.2.840.113549.2.9': 3,
  '1.2.840.113549.2.10': 4,
  '1.2.840.113549.2.11': 5,
};

/// A cipher of blocks, each of which depends on the one before.
enum _Cipher(final int _code, final int _keySize) {
  aes128(0, 16),
  aes192(0, 24),
  aes256(0, 32),
  tripleDes(2, 24);

  /// The object identifiers and the names of OpenSSL.
  static const names = {
    '2.16.840.1.101.3.4.1.2': aes128,
    '2.16.840.1.101.3.4.1.22': aes192,
    '2.16.840.1.101.3.4.1.42': aes256,
    '1.2.840.113549.3.7': tripleDes,
    'AES-128-CBC': aes128,
    'AES-192-CBC': aes192,
    'AES-256-CBC': aes256,
    'DES-EDE3-CBC': tripleDes,
  };

  /// Null if the end is not as the cipher leaves it.
  Uint8List? decrypt(Uint8List data, Uint8List key, Uint8List block) {
    const decrypts = 1;
    const withPadding = 1;
    final result = Bytes(data.length);
    final length = Bytes(8);
    final status = _withBytes(
      data,
      (source, size) => _withBytes(
        key,
        (key, keySize) => _withBytes(
          block,
          (block, _) => _ccCrypt(
            decrypts,
            _code,
            withPadding,
            key,
            keySize,
            block,
            source,
            size,
            addressOf(result),
            result.length,
            addressOf(length),
          ),
        ),
      ),
    );
    if (status != 0) return null;
    final size = length.getInt64(0);
    return Uint8List.sublistView(
      listOf(result, result.length) as Uint8List,
      0,
      size,
    );
  }
}

Uint8List _deriveKey(
  Uint8List password,
  Uint8List salt,
  int rounds,
  int digest,
  int size,
) {
  const pkcs5 = 2;
  final key = Bytes(size);
  _withBytes(
    password,
    (password, length) => _withBytes(
      salt,
      (salt, saltLength) => _ccKeyDerivation(
        pkcs5,
        password,
        length,
        salt,
        saltLength,
        digest,
        rounds,
        addressOf(key),
        size,
      ),
    ),
  );
  return listOf(key, size) as Uint8List;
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
>(symbol: 'CCCrypt')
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
>(symbol: 'CCKeyDerivationPBKDF')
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
