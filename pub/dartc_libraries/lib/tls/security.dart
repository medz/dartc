part of 'tls.dart';

/// What [create] writes to a pointer that it gets the address of.
int _written(void Function(int place) create) {
  store64(_result, 0);
  create(_result);
  return loadInt64(_result);
}

// An object could move when [create] looks a function up.
final _result = keepMemory(8);

TlsFailure _securityFailure(int code, String message) {
  final text = _securityText(code, 0);
  final reason = text == 0 ? '' : cf.readString(text);
  if (text != 0) cf.release(text);
  return TlsFailure(message, reason: reason, code: code);
}

void _checkSecurity(int code, String message) {
  if (code != 0) throw _securityFailure(code, message);
}

/// What both libraries of macOS have in common: keys, certificates and trust.
abstract base class _SecurityLibrary() extends TlsLibrary {
  @override
  Uint8List decryptKey(PemPart pem, String password) {
    final cipher = pem.headers.isEmpty
        ? _KeyCipher.ofPkcs8(pem.data, password)
        : _KeyCipher.ofPem(pem, password);
    return cipher?.decrypt() ?? _importKey(pem.text, password);
  }

  /// Lets the system read a key with one of the ciphers of old files.
  Uint8List _importKey(String pem, String password) {
    final data = cf.makeData(utf8.encode(pem));
    final secret = cf.makeString(password);
    final canLeave = cf.makeArray([
      cf.retain(cf.constant(_security, 'kSecAttrIsExtractable')),
    ]);
    final parameters = Bytes(56)
      ..set64(8, secret)
      ..set64(48, canLeave);
    var status = 0;
    final items = _written((place) {
      status = _itemImport(data, 0, 0, 0, 0, addressOf(parameters), 0, place);
    });
    [data, secret, canLeave].forEach(cf.release);
    if (items == 0) throw _securityFailure(status, _wrongPassword.message);
    final key = _exportKey(cf.readArray(items).first);
    cf.release(items);
    return key;
  }

  static Uint8List _exportKey(int key) {
    final data = _keyData(key, 0);
    if (data == 0) throw const TlsFailure('The key cannot be read');
    final bytes = cf.readData(data);
    cf.release(data);
    return bytes;
  }

  @override
  (List<Uint8List>, Uint8List?) readBundle(Uint8List data, String password) {
    const onlyMemory = 'kSecImportToMemoryOnly';
    if (!_security.providesSymbol(onlyMemory)) {
      throw const TlsFailure(
        'Before macOS 15 the system keeps what it reads from PKCS #12. '
        'Use PEM instead',
      );
    }
    final bundle = cf.makeData(data);
    final secret = cf.makeString(password);
    final options = cf.makeDictionary({
      cf.constant(_security, 'kSecImportExportPassphrase'): secret,
      cf.constant(_security, onlyMemory): cf.constant(
        cf.foundation,
        'kCFBooleanTrue',
      ),
    });
    var status = 0;
    final items = _written((place) {
      status = _bundleImport(bundle, options, place);
    });
    [bundle, secret, options].forEach(cf.release);
    if (status != 0) throw _securityFailure(status, 'Cannot read PKCS #12');

    final certificates = <Uint8List>[];
    Uint8List? key;
    for (final item in cf.readArray(items)) {
      final chain = cf.dictionaryValue(
        item,
        cf.constant(_security, 'kSecImportItemCertChain'),
      );
      if (chain != 0) certificates.addAll(_certificatesOf(chain));
      final identity = cf.dictionaryValue(
        item,
        cf.constant(_security, 'kSecImportItemIdentity'),
      );
      if (identity == 0) continue;
      final reference = _written((place) => _identityKey(identity, place));
      key = _exportKey(reference);
      cf.release(reference);
    }
    cf.release(items);
    return (certificates, key);
  }

  static List<Uint8List> _certificatesOf(int array) => [
    for (final certificate in cf.readArray(array))
      _certificateBytes(certificate),
  ];

  static Uint8List _certificateBytes(int certificate) {
    final data = _certificateData(certificate);
    final bytes = cf.readData(data);
    cf.release(data);
    return bytes;
  }

  @override
  _SecurityIdentity _prepare(TlsIdentity identity) =>
      _SecurityIdentity(identity);
}

/// The objects of the system for an identity, or 0 for those that it lacks.
final class _SecurityIdentity(TlsIdentity identity) {
  /// The key with its certificate, and those that lead to an authority.
  final int own = _own(identity);
  final int anchors = _certificates(identity.trusted);
  final int authorities = _certificates(identity.authorities);

  /// What [own] is for Network.framework.
  late final int credential = _credential(own);

  static int _credential(int own) {
    if (own == 0) return 0;
    final [first, ...others] = cf.readArray(own);
    final chain = cf.makeArray([for (final each in others) cf.retain(each)]);
    final credential = _securityIdentity(first, chain);
    cf.release(chain);
    return credential;
  }

  static int _certificate(Uint8List der) {
    final data = cf.makeData(der);
    final certificate = _certificateCreate(0, data);
    cf.release(data);
    if (certificate == 0) throw _Der._wrong;
    return certificate;
  }

  static int _certificates(List<Uint8List> all) => all.isEmpty
      ? 0
      : cf.makeArray([for (final der in all) _certificate(der)]);

  static int _own(TlsIdentity identity) {
    final key = identity.key;
    if (key == null || identity.chain.isEmpty) return 0;
    final owner = _certificate(identity.chain.first);
    final reference = _keyOf(_PrivateKey(key), identity.chain.first);
    final own = _identityCreate(0, owner, reference);
    cf.release(owner);
    cf.release(reference);
    if (own == 0) {
      throw const TlsFailure('The private key belongs to no certificate');
    }
    return cf.makeArray([
      own,
      for (final der in identity.chain.skip(1)) _certificate(der),
    ]);
  }

  static int _keyOf(_PrivateKey key, Uint8List owner) {
    final data = cf.makeData(
      key.isRsa
          ? key._data
          : Uint8List.fromList([
              ...Certificate(owner)._publicKey,
              ...key._secret,
            ]),
    );
    final attributes = cf.makeDictionary({
      cf.constant(_security, 'kSecAttrKeyClass'): cf.constant(
        _security,
        'kSecAttrKeyClassPrivate',
      ),
      cf.constant(_security, 'kSecAttrKeyType'): cf.constant(
        _security,
        key.isRsa ? 'kSecAttrKeyTypeRSA' : 'kSecAttrKeyTypeECSECPrimeRandom',
      ),
    });
    final reference = _keyCreate(data, attributes, 0);
    cf.release(data);
    cf.release(attributes);
    if (reference == 0) throw const TlsFailure('Wrong private key');
    return reference;
  }
}

/// A connection whose other side the system judges by its certificates.
abstract base class _SecuritySession(
  final TlsIdentity _identity,
  final _SecurityIdentity _objects,
  final TlsRequest _request,
) extends TlsSession {
  @override
  Uint8List? certificate;

  /// Decides about the other side by its [trust], which this takes over. Throws
  /// if nobody trusts it.
  void _judge(int trust) {
    final chain = _trustChain(trust);
    if (chain != 0) {
      certificate = _SecurityLibrary._certificatesOf(chain).firstOrNull;
      cf.release(chain);
    }
    final host = _request.host;
    final name = host == null ? 0 : cf.makeString(host);
    final policy = _policyCreate(host == null ? 0 : 1, name);
    _trustSetPolicies(trust, policy);
    cf.release(policy);
    if (name != 0) cf.release(name);
    // The program must not wait for other servers here.
    _trustSetNetwork(trust, 0);
    final anchors = _objects.anchors;
    if (anchors != 0) _trustSetAnchors(trust, anchors);
    if (!_identity.withSystemRoots) {
      if (anchors == 0) _trustNobody(trust);
      _trustSetOnlyAnchors(trust, 1);
    }
    var isTrusted = false;
    final error = _written((place) {
      isTrusted = _trustEvaluate(trust, place) != 0;
    });
    cf.release(trust);
    if (isTrusted) return;
    final failure = _distrust(error);
    final accepts = _request.acceptsAnyway;
    if (certificate == null || accepts == null || !accepts(certificate!)) {
      throw failure;
    }
  }

  static void _trustNobody(int trust) {
    final nobody = cf.makeArray(const []);
    _trustSetAnchors(trust, nobody);
    cf.release(nobody);
  }

  static TlsFailure _distrust(int error) {
    final text = cf.errorText(error);
    final failure = TlsFailure(
      'The certificate is not trusted',
      reason: cf.readString(text),
      code: cf.errorCode(error),
      isDistrust: true,
    );
    cf.release(text);
    cf.release(error);
    return failure;
  }
}
