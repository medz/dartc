part of 'tls.dart';

// The keys that Windows keeps.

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

/// Gives [certificate], which is in a store, its private key.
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
  final data = _PrivateKey(identity.key!.der)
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
