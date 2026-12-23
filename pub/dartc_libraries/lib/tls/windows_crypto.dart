part of 'tls.dart';

// The ciphers of Windows and the keys that it keeps.

/// Runs [use] with the algorithm [name].
T _withAlgorithm<T>(String name, int flags, T Function(int algorithm) use) {
  final wide = wideText(name);
  final algorithm = _written(
    (place) => _openAlgorithm(place, addressOf(wide), 0, flags),
  );
  try {
    return use(algorithm);
  } finally {
    _closeAlgorithm(algorithm, 0);
  }
}

void _deriveOnWindows(
  _Digest digest,
  Uint8List password,
  Uint8List salt,
  int rounds,
  Bytes key,
) {
  const withSecret = 8;
  _withAlgorithm(
    digest._name,
    withSecret,
    (algorithm) => _deriveFromPassword(
      algorithm,
      startOf(password),
      password.length,
      startOf(salt),
      salt.length,
      rounds,
      addressOf(key),
      key.length,
      0,
    ),
  );
}

/// Gives how many bytes of [result] are the text, or null.
int? _decryptOnWindows(
  _Cipher cipher,
  Uint8List data,
  Uint8List secret,
  Uint8List block,
  Bytes result,
) => _withAlgorithm(cipher._name, 0, (algorithm) {
  const withPadding = 1;
  final property = wideText('ChainingMode');
  final mode = wideText('ChainingModeCBC');
  _setCipherProperty(
    algorithm,
    addressOf(property),
    addressOf(mode),
    mode.length,
    0,
  );
  if (cipher == .weakRc2) {
    final property = wideText('EffectiveKeyLength');
    final bits = Bytes(8)..set32(0, 8 * secret.length);
    _setCipherProperty(algorithm, addressOf(property), addressOf(bits), 4, 0);
  }
  final key = _written(
    (place) => _makeCipherKey(
      algorithm,
      place,
      0,
      0,
      startOf(secret),
      secret.length,
      0,
    ),
  );
  final length = Bytes(8);
  // The cipher writes over the block.
  final first = Uint8List.fromList(block);
  final status = _decryptBlocks(
    key,
    startOf(data),
    data.length,
    0,
    startOf(first),
    first.length,
    addressOf(result),
    result.length,
    addressOf(length),
    withPadding,
  );
  _destroyCipherKey(key);
  return status == 0 ? length.getInt32(0) : null;
});

/// Memory of C for the duration of some calls.
final class _Lent() {
  final _blocks = <int>[];

  /// Memory with these bytes.
  int bytes(Bytes data) {
    final block = allocateMemory(data.length);
    Bytes.at(block, data.length).copy(0, data, 0, data.length);
    _blocks.add(block);
    return block;
  }

  int text(String text) => bytes(wideText(text));

  void free() => _blocks.forEach(freeMemory);
}

/// Gives a certificate in the store [certificates] its private key.
///
/// Schannel works in a process of the system, which finds only keys that have a
/// name there. So this one has a name until Schannel holds it.
int _keepKey(TlsIdentity identity, int certificate, _Lent lent) {
  const storageName = 'Microsoft Software Key Storage Provider';
  final storage = _written((place) {
    final name = wideText(storageName);
    _openKeyStorage(place, addressOf(name), 0);
  });
  final random = Bytes(16);
  fillRandom(random);
  final name = 'dartc-${random.getInt64(0)}${random.getInt64(8)}';
  final data = _PrivateKey(identity.key!)
      ._wrapped(Certificate(identity.chain.first));
  final key = _written((place) {
    const nameOfKey = 45;
    final kind = wideText('PKCS8_PRIVATEKEY');
    final parameter = Bytes(16)
      ..set32(0, 2 * name.length + 2)
      ..set32(4, nameOfKey)
      ..set64(8, lent.text(name));
    final parameters = lent.bytes(
      Bytes(16)
        ..set32(4, 1)
        ..set64(8, lent.bytes(parameter)),
    );
    _importKey(
      storage,
      0,
      addressOf(kind),
      parameters,
      place,
      startOf(data),
      data.length,
      0,
    );
  });
  _freeKeyObject(storage);
  if (key == 0) throw const TlsFailure('Wrong private key');

  const whereKeyIs = 2;
  final place = Bytes(48)
    ..set64(0, lent.text(name))
    ..set64(8, lent.text(storageName));
  _setCertificateProperty(certificate, whereKeyIs, 0, lent.bytes(place));
  if (!_fits(certificate)) {
    _deleteKey(key, 0);
    throw const TlsFailure('The private key belongs to no certificate');
  }
  return key;
}

/// Whether the key of [certificate] is the one that it was made for.
bool _fits(int certificate) {
  const comparesKeys = 4;
  const isSilent = 0x40;
  const onlyNew = 0x40000;
  final results = Bytes(16);
  final found = _written((place) {
    _findPrivateKey(
      certificate,
      comparesKeys | isSilent | onlyNew,
      0,
      place,
      addressOf(results),
      addressOf(results) + 8,
    );
  });
  if (found != 0) _freeKeyObject(found);
  return found != 0;
}
