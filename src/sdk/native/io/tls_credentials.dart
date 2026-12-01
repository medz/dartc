// The system crypto library reads encrypted PEM and PKCS #12. Contexts keep
// the resulting DER, so they need no native resources between connections.
final _inputBio = _s2('BIO_new_mem_buf', _crypto);
final _freeBio = _s1('BIO_free', _crypto);
final _pemKey = _s4('PEM_read_bio_PrivateKey', _crypto);
final _encryptedKey = _s4('d2i_PKCS8PrivateKey_bio', _crypto);
final _writeKey = _s2('i2d_PrivateKey', _crypto);
final _readPkcs12 = _s3('d2i_PKCS12', _crypto);
final _freePkcs12 = _s1('PKCS12_free', _crypto);
final _unpackPkcs12 = _crypto
    .lookupFunction<
      Int32 Function(Int64, Int64, Int64, Int64, Int64),
      int Function(int, int, int, int, int)
    >('PKCS12_parse');
final _clearTlsErrors = _crypto
    .lookupFunction<Void Function(), void Function()>('ERR_clear_error');

bool _isPem(List<int> bytes) =>
    latin1.decode(bytes, allowInvalid: true).contains('-----BEGIN ');

typedef _Credentials = ({Uint8List? key, List<Uint8List> certificates});

/// Returns null for input which is not PKCS #12. An actual container whose
/// password fails cannot be interpreted as an unprotected certificate.
_Credentials? _pkcs12(
  Uint8List bytes,
  String? password, {
  bool privateKey = false,
}) {
  final buffer = _copyOut(bytes), slots = _allocateBytes(24);
  store64(slots, buffer);
  final container = _readPkcs12(0, slots, bytes.length);
  _freeBytes(buffer);
  if (container == 0) {
    _freeBytes(slots);
    _clearTlsErrors();
    return null;
  }
  final secret = _cString(password ?? '');
  for (var i = 0; i < 24; i += 8) store64(slots + i, 0);
  final ok = _unpackPkcs12(container, secret, slots, slots + 8, slots + 16);
  _freePkcs12(container);
  _freeBytes(secret);
  final key = load64(slots),
      leaf = load64(slots + 8),
      chain = load64(slots + 16);
  _freeBytes(slots);
  try {
    if (ok != 1) {
      if (privateKey) _missingKey();
      throw TlsException('Failure opening PKCS #12', _Engine._osErrorOf());
    }
    return (
      key: privateKey && key != 0 ? _Engine._derOf(key, _writeKey) : null,
      certificates: [
        if (!privateKey && leaf != 0) _Engine._derOf(leaf, _writeCertificate),
        if (!privateKey && chain != 0)
          for (var i = 0; i < _stackSize(chain); i++)
            _Engine._derOf(_stackAt(chain, i), _writeCertificate),
      ],
    );
  } finally {
    if (key != 0) _freeKey(key);
    if (leaf != 0) _freeCertificate(leaf);
    if (chain != 0) {
      for (var i = 0; i < _stackSize(chain); i++)
        _freeCertificate(_stackAt(chain, i));
      _freeStack(chain);
    }
  }
}

Never _missingKey() {
  _clearTlsErrors();
  throw ArgumentError('Expected private key, but none was found');
}

Uint8List _privateKeyBytes(Uint8List bytes, String? password) {
  final pem = _isPem(bytes);
  if (!pem) {
    final credentials = _pkcs12(bytes, password, privateKey: true);
    if (credentials != null) return credentials.key ?? _missingKey();
  }
  final buffer = _copyOut(bytes), input = _inputBio(buffer, bytes.length);
  // The non-null password argument prevents the PEM reader asking on stdin.
  final secret = _cString(password ?? '');
  var key = (pem ? _pemKey : _encryptedKey)(input, 0, 0, secret);
  _freeBytes(secret);
  _freeBio(input);
  if (key == 0 && !pem) {
    _clearTlsErrors();
    final slot = _allocateBytes(8);
    store64(slot, buffer);
    key = _readKey(0, slot, bytes.length);
    _freeBytes(slot);
  }
  _freeBytes(buffer);
  if (key == 0) _missingKey();
  final der = _Engine._derOf(key, _writeKey);
  _freeKey(key);
  return der;
}
