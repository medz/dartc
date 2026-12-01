// LibreSSL uses memory BIOs. SecTrust evaluates the peer under macOS trust settings.
import 'dart:ffi'
    show DynamicLibrary, DynamicLibraryExtension, Int32, Int64, Uint8, Void;

final _ssl = _systemSsl();
final _crypto = _ssl;
DynamicLibrary _systemSsl() {
  // The older system ABI supports TLS 1.2, and the newer one also has TLS 1.3.
  try {
    return DynamicLibrary.open('libssl.48.dylib');
  } on ArgumentError {
    return DynamicLibrary.open('libssl.46.dylib');
  }
}

const _noRenegotiation = 0x40000;
int _setOptions(int ssl, int options) => _sslControl(ssl, 32, options, 0);
void _useSystemRoots(int context) {}
final _stackSize = _s1('sk_num');
final _stackAt = _s2('sk_value');
final _freeStack = _s1('sk_free');
final _security = DynamicLibrary.open(
  '/System/Library/Frameworks/Security.framework/Security',
);

_I _f1(String name) =>
    _security.lookupFunction<Int64 Function(Int64), _I>(name);
_II _f2(String name) =>
    _security.lookupFunction<Int64 Function(Int64, Int64), _II>(name);
_III _f3(String name) =>
    _security.lookupFunction<Int64 Function(Int64, Int64, Int64), _III>(name);
final _sslPolicy = _security.lookupFunction<Int64 Function(Uint8, Int64), _II>(
  'SecPolicyCreateSSL',
);
final _setAnchors = _f2('SecTrustSetAnchorCertificates');
final _setAnchorsOnly = _security
    .lookupFunction<Int32 Function(Int64, Uint8), _II>(
      'SecTrustSetAnchorCertificatesOnly',
    );
final _evaluateTrust = _security
    .lookupFunction<Uint8 Function(Int64, Int64), _II>(
      'SecTrustEvaluateWithError',
    );
final _newCertificate = _f2('SecCertificateCreateWithData');
final _createData = _f3('CFDataCreate');
final _textBytes = _security
    .lookupFunction<Uint8 Function(Int64, Int64, Int64, Int32), _IIII>(
      'CFStringGetCString',
    );
final _errorDescription = _f1('CFErrorCopyDescription');

int _symbol(String name) => _security.lookup<Void>(name).address;

const _utf8Encoding = 0x08000100;
final _newTrust = _f3('SecTrustCreateWithCertificates');
int _cfText(String text) {
  final bytes = _cString(text);
  final result = _createText(0, bytes, _utf8Encoding);
  _freeBytes(bytes);
  return result;
}

String _textOf(int text) {
  final buffer = _allocateBytes(1024);
  final ok = _textBytes(text, buffer, 1024, _utf8Encoding);
  final result = ok == 0 ? '' : _textAt(buffer);
  _freeBytes(buffer);
  return result;
}

int _cfData(Uint8List bytes) =>
    _createData(0, dataAddress(bytes), bytes.length);

/// The certificates of [ders], which the caller releases.
List<int> _certificatesOf(List<Uint8List> ders) {
  final certificates = <int>[];
  for (final der in ders) {
    final data = _cfData(der);
    final certificate = _newCertificate(0, data);
    _release(data);
    if (certificate == 0) {
      certificates.forEach(_release);
      throw const TlsException('Failure in parsing a certificate');
    }
    certificates.add(certificate);
  }
  return certificates;
}

/// A CFArray of [values], which it keeps.
int _cfArray(List<int> values) {
  final at = _allocateBytes(max(values.length, 1) * 8);
  for (final (i, value) in values.indexed) {
    store64(at + i * 8, value);
  }
  final array = _createArray(
    0,
    at,
    values.length,
    _symbol('kCFTypeArrayCallBacks'),
  );
  _freeBytes(at);
  return array;
}

/// An owning CFArray containing the certificates, each in DER.
int _cfCertificates(List<Uint8List> chain) {
  final values = _certificatesOf(chain);
  final array = _cfArray(values);
  values.forEach(_release);
  return array;
}

(bool, String) _verifyPeer(
  _Context settings,
  String host,
  bool isServer,
  List<Uint8List> presented,
  int result,
) {
  final chain = _cfCertificates(presented);
  final name = isServer ? 0 : _cfText(host);
  final policy = _sslPolicy(isServer ? 0 : 1, name);
  if (name != 0) _release(name);
  final place = _allocateBytes(8);
  store64(place, 0);
  final status = _newTrust(chain, policy, place);
  _release(policy);
  _release(chain);
  final trust = load64(place);
  if (status != 0) {
    _freeBytes(place);
    return (false, 'SecTrust: $status');
  }
  final anchors = _cfCertificates(settings.trusted);
  final anchored = _setAnchors(trust, anchors);
  _release(anchors);
  final mode = _setAnchorsOnly(trust, settings.trustsRoots ? 0 : 1);
  if (anchored != 0 || mode != 0) {
    _freeBytes(place);
    _release(trust);
    return (false, 'Failure configuring certificate anchors');
  }
  store64(place, 0);
  final valid = _evaluateTrust(trust, place) != 0;
  final error = load64(place);
  _freeBytes(place);
  _release(trust);
  if (error == 0) return (valid, '');
  final description = _errorDescription(error);
  final message = _textOf(description);
  _release(description);
  _release(error);
  return (false, message);
}

final _setInfo = _ssl
    .lookupFunction<Void Function(Int64, Int64), void Function(int, int)>(
      'SSL_CTX_set_info_callback',
    );
final _session = _s1('SSL_get_session');
final _version = _s1('SSL_version');
final _random = _s3('SSL_get_client_random');
final _masterKey = _s3('SSL_SESSION_get_master_key');
final _info = Pointer.fromFunction<Void Function(Int64, Int32, Int32)>(
  _logHandshake,
);
void _configureLogs(int context) {
  _setInfo(context, _info.address);
}

/// LibreSSL exposes the TLS 1.2 master secret at handshake completion.
void _logHandshake(int ssl, int where, int result) {
  if (where & 0x20 == 0) return; // SSL_CB_HANDSHAKE_DONE.
  final engine = _engines[ssl]!;
  if (_version(ssl) != 0x303) {
    engine._logError =
        'The macOS system TLS library cannot log TLS 1.3 traffic secrets';
    return;
  }
  final bytes = _allocateBytes(80);
  final random = _random(ssl, bytes, 32),
      secret = _masterKey(_session(ssl), bytes + 32, 48);
  if (random == 32 && secret == 48) {
    String hex(int at, int length) => _bytesAt(
      at,
      length,
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    engine.keyLog!.send(
      'CLIENT_RANDOM ${hex(bytes, 32)} ${hex(bytes + 32, 48)}',
    );
  } else {
    engine._logError =
        'The system TLS library did not provide the negotiated secret';
  }
  _freeBytes(bytes);
}
