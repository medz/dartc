// TLS with the selected provider through memory BIOs.
import 'dart:ffi'
    show
        DynamicLibrary,
        DynamicLibraryExtension,
        Int32,
        Int64,
        NativeFunction,
        NativeFunctionPointer,
        Pointer,
        Void;

typedef _I = int Function(int);
typedef _II = int Function(int, int);
typedef _III = int Function(int, int, int);
typedef _IIII = int Function(int, int, int, int);

enum _TlsLibrary { ssl, crypto }

Pointer<NativeFunction<T>> _tls<T extends Function>(
  String name, [
  _TlsLibrary library = .ssl,
]) => Pointer.fromAddress(_tlsAddress(name, library));

_I _s1(String name, [_TlsLibrary library = .ssl]) =>
    _tls<Int64 Function(Int64)>(name, library).asFunction<_I>();
_II _s2(String name, [_TlsLibrary library = .ssl]) =>
    _tls<Int64 Function(Int64, Int64)>(name, library).asFunction<_II>();
_III _s3(String name, [_TlsLibrary library = .ssl]) =>
    _tls<Int64 Function(Int64, Int64, Int64)>(name, library).asFunction<_III>();
_IIII _s4(String name, [_TlsLibrary library = .ssl]) =>
    _tls<Int64 Function(Int64, Int64, Int64, Int64)>(
      name,
      library,
    ).asFunction<_IIII>();

final _method = _tls<Int64 Function()>('TLS_method')
    .asFunction<int Function()>();
final _newContext = _s1('SSL_CTX_new');
final _sslControl = _s4('SSL_ctrl');
final _freeContext = _s1('SSL_CTX_free');
final _defaultPaths = _s1('SSL_CTX_set_default_verify_paths');
final _store = _s1('SSL_CTX_get_cert_store');
final _addToStore = _s2('X509_STORE_add_cert', .crypto);
final _readCertificate = _s3('d2i_X509', .crypto);
final _readTrustedCertificate = _s3('d2i_X509_AUX', .crypto);
final _addAuthority = _s2('SSL_CTX_add_client_CA');
final _writeCertificate = _s2('i2d_X509', .crypto);
final _freeCertificate = _s1('X509_free', .crypto);
final _readKey = _s3('d2i_AutoPrivateKey', .crypto);
final _freeKey = _s1('EVP_PKEY_free', .crypto);
final _useCertificate = _s2('SSL_CTX_use_certificate');
final _useKey = _s2('SSL_CTX_use_PrivateKey');
final _setSelect = _s3('SSL_CTX_set_alpn_select_cb');
final _newSsl = _s1('SSL_new');
final _freeSsl = _s1('SSL_free');
final _memory = _tls<Int64 Function()>('BIO_s_mem')
    .asFunction<int Function()>();
final _newBio = _s1('BIO_new', .crypto);
final _bioControl = _s4('BIO_ctrl', .crypto);
const _bioPending = 10;
final _setBio = _s3('SSL_set_bio');
final _connectState = _s1('SSL_set_connect_state');
final _acceptState = _s1('SSL_set_accept_state');
final _parameters = _s1('SSL_get0_param');
final _setHost = _s3('X509_VERIFY_PARAM_set1_host', .crypto);
final _setIp = _s2('X509_VERIFY_PARAM_set1_ip_asc', .crypto);
final _setFlags = _s2('X509_VERIFY_PARAM_set_flags', .crypto);
// X509_V_FLAG_PARTIAL_CHAIN and X509_V_FLAG_TRUSTED_FIRST, as officially.
const _chainFlags = 0x80000 | 0x8000;
final _setVerify = _tls<Void Function(Int64, Int32, Int64)>('SSL_set_verify')
    .asFunction<void Function(int, int, int)>();
final _doHandshake = _tls<Int32 Function(Int64)>('SSL_do_handshake')
    .asFunction<_I>();
final _sslError = _tls<Int32 Function(Int64, Int32)>('SSL_get_error')
    .asFunction<_II>();
final _nextError = _tls<Int64 Function()>(
  'ERR_get_error',
  .crypto,
).asFunction<int Function()>();
final _errorString = _tls<Void Function(Int64, Int64, Int64)>(
  'ERR_error_string_n',
  .crypto,
).asFunction<void Function(int, int, int)>();
final _bioWrite = _tls<Int32 Function(Int64, Int64, Int32)>(
  'BIO_write',
  .crypto,
).asFunction<_III>();
final _bioRead = _tls<Int32 Function(Int64, Int64, Int32)>(
  'BIO_read',
  .crypto,
).asFunction<_III>();
final _sslRead = _tls<Int32 Function(Int64, Int64, Int32)>('SSL_read')
    .asFunction<_III>();
final _sslWrite = _tls<Int32 Function(Int64, Int64, Int32)>('SSL_write')
    .asFunction<_III>();
final _verifyText = _s1('X509_verify_cert_error_string', .crypto);
final _selected = _s3('SSL_get0_alpn_selected');
final _setProtocols = _tls<Int32 Function(Int64, Int64, Int32)>(
  'SSL_set_alpn_protos',
).asFunction<_III>();
final _selectNext =
    _tls<Int32 Function(Int64, Int64, Int64, Int32, Int64, Int32)>(
      'SSL_select_next_proto',
    ).asFunction<int Function(int, int, int, int, int, int)>();

final _stackSize = _s1('${_stackPrefix}num', .crypto);
final _stackAt = _s2('${_stackPrefix}value', .crypto);
final _freeStack = _s1('${_stackPrefix}free', .crypto);

final _setLogger = _tls<Void Function(Int64, Int64)>(
  'SSL_CTX_set_keylog_callback',
).asFunction<void Function(int, int)>();
final _logger = Pointer.fromFunction<Void Function(Int64, Int64)>(_logLine);
void _configureKeyLogCallback(int context) {
  _setLogger(context, _logger.address);
}

void _logLine(int ssl, int line) => _engines[ssl]!.keyLog!.send(_textAt(line));

/// The engine for each live native SSL connection.
final Map<int, _Engine> _engines = {};

final _accepts = Pointer.fromFunction<Int32 Function(Int32, Int64)>(
  _acceptAll,
  0,
);

/// Keep the native verification result for the Dart trust decision.
int _acceptAll(int ok, int context) => 1;

final _selects =
    Pointer.fromFunction<
      Int32 Function(Int64, Int64, Int64, Int64, Int32, Int64)
    >(_selectFor, 3);

/// Picks the protocol of the server that the client offers too.
int _selectFor(int ssl, int out, int length, int given, int count, int arg) {
  final engine = _engines[ssl];
  final (protocols, size) = engine?._serverProtocols ?? (0, 0);
  if (protocols == 0) return 3;
  final found = _selectNext(out, length, protocols, size, given, count);
  return found == 1 ? 0 : 3;
}

/// A copy of [bytes] outside the heap.
int _copyOut(Uint8List bytes) {
  final at = _allocateBytes(max(bytes.length, 1));
  for (var i = 0; i < bytes.length; i++) {
    store8(at + i, bytes[i]);
  }
  return at;
}

final class _Engine {
  static const done = 0, wants = 1, verifies = 2;

  final bool isServer, _requiresCertificate;
  final SendPort? keyLog;
  List<Uint8List>? _peerChain;
  int _verificationResult = 0;
  String? _logError;
  late final bool _checks;
  late final bool _renegotiates;
  late final _Context _settings;
  late final String _host;
  // Zero until made, which the frees take as nothing.
  int _context = 0, _connection = 0;
  late final int _input, _output;
  (int, int)? _serverProtocols;
  bool _approved = false;
  bool isTrusted = false;
  String trustError = '';
  Uint8List? get peerCertificate => _peerChain?.first;
  String? selectedProtocol;

  _Engine({
    required this.isServer,
    required this.keyLog,
    required bool requiresCertificate,
  }) : _requiresCertificate = requiresCertificate;

  /// Makes the connection, which [destroy] frees also when this throws.
  void start(
    _Context context,
    String host, {
    required bool requestsCertificate,
    required Uint8List protocols,
  }) {
    _checks = !isServer || requestsCertificate;
    _context = _newContext(_method());
    if (_setMinimum(_context, context.minimumTlsProtocolVersion._version) !=
        1) {
      throw TlsException(
        'Failure setting the minimum TLS version',
        _osErrorOf(),
      );
    }
    _settings = context;
    _host = host;
    _installCredentials(context);
    final wanted = protocols.isNotEmpty
        ? protocols
        : (isServer ? context.serverProtocols : context.clientProtocols);
    if (isServer && wanted != null && wanted.isNotEmpty) {
      _serverProtocols = (_copyOut(wanted), wanted.length);
      _setSelect(_context, _selects.address, 0);
    }
    _renegotiates = !isServer && context.allowLegacyUnsafeRenegotiation;
    if (_checks) _setCertVerify(_context, _verifiers.address, 0);
    if (keyLog != null) _configureLogs(_context);
    _connection = _newSsl(_context);
    _engines[_connection] = this;
    _configureRenegotiation(_connection, _renegotiates);
    _input = _newBio(_memory());
    _output = _newBio(_memory());
    _setBio(_connection, _input, _output);
    // A trusted certificate that is not a root ends the chain.
    _setFlags(_parameters(_connection), _chainFlags);
    if (isServer) {
      _acceptState(_connection);
      if (requestsCertificate) {
        _setVerify(_connection, _requiresCertificate ? 3 : 1, _accepts.address);
      }
    } else {
      _connectState(_connection);
      // OpenSSL takes no zone of an IPv6 address.
      final address = InternetAddress.tryParse(host);
      final bytes = utf8.encode(address == null ? host : host.split('%').first);
      final name = _cStringBytes(bytes);
      final expected = address == null
          ? _setServerName(_connection, name) &
                _setHost(_parameters(_connection), name, bytes.length)
          : _setIp(_parameters(_connection), name);
      _freeBytes(name);
      if (expected != 1) {
        throw TlsException('Failure in naming the peer', _osErrorOf());
      }
      _setVerify(_connection, 1, 0);
      if (wanted != null && wanted.isNotEmpty) {
        final bytes = _copyOut(wanted);
        _setProtocols(_connection, bytes, wanted.length);
        _freeBytes(bytes);
      }
    }
  }

  void _installCredentials(_Context context) {
    if (context.trustsRoots) _useSystemRoots(_context);
    for (final der in context.trusted) {
      final certificate = _certificateOf(der);
      _addToStore(_store(_context), certificate);
      _freeCertificate(certificate);
    }
    if (isServer) {
      for (final der in context.authorities) {
        final certificate = _certificateOf(der);
        final added = _addAuthority(_context, certificate);
        _freeCertificate(certificate);
        if (added != 1) {
          throw TlsException('Failure adding a client authority', _osErrorOf());
        }
      }
    }
    if (context.chain case [final first, ...final rest]) {
      final leaf = _certificateOf(first);
      final used = _useCertificate(_context, leaf);
      _freeCertificate(leaf);
      if (used != 1) {
        throw TlsException('Failure in using the certificate', _osErrorOf());
      }
      for (final der in rest) {
        final issuer = _certificateOf(der);
        if (_addChainCertificate(_context, issuer) != 1) {
          _freeCertificate(issuer);
          throw TlsException(
            'Failure adding a certificate to the chain',
            _osErrorOf(),
          );
        }
      }
    }
    if (context.key case final key?) {
      final place = _allocateBytes(8), bytes = _copyOut(key);
      store64(place, bytes);
      final privateKey = _readKey(0, place, key.length);
      _freeBytes(place);
      _freeBytes(bytes);
      final used = privateKey != 0 && _useKey(_context, privateKey) == 1;
      if (privateKey != 0) _freeKey(privateKey);
      if (!used) {
        throw TlsException('Failure in using the key', _osErrorOf());
      }
    }
  }

  static int _certificateOf(Uint8List der, {bool auxiliary = false}) {
    final place = _allocateBytes(8), bytes = _copyOut(der);
    store64(place, bytes);
    final certificate = auxiliary
        ? _readTrustedCertificate(0, place, der.length)
        : _readCertificate(0, place, der.length);
    final consumed = load64(place) - bytes;
    _freeBytes(place);
    _freeBytes(bytes);
    if (certificate == 0 || consumed != der.length) {
      if (certificate != 0) _freeCertificate(certificate);
      throw TlsException('Failure in parsing a certificate', _osErrorOf());
    }
    return certificate;
  }

  /// The errors of OpenSSL so far, as one.
  static OSError _osErrorOf() {
    final text = StringBuffer(), buffer = _allocateBytes(256);
    var code = 0;
    for (var error = _nextError(); error != 0; error = _nextError()) {
      code = error;
      _errorString(error, buffer, 256);
      text.write(_textAt(buffer));
    }
    _freeBytes(buffer);
    return OSError('$text', code);
  }

  int feed(Uint8List data, int at, int count) {
    final room = _recordLimit - _bioControl(_input, _bioPending, 0, 0);
    if (room <= 0) return 0;
    return max(0, _bioWrite(_input, dataAddress(data) + at, min(count, room)));
  }

  int take(Uint8List data, int at, int count) {
    // The BIO may already hold a client certificate or Finished record.
    if (_peerChain != null && !_approved) return 0;
    return max(0, _bioRead(_output, dataAddress(data) + at, count));
  }

  /// Goes on with the handshake: [done], [wants] more input, or [verifies]
  /// the certificate of the peer, which [trust] then lets go on.
  int handshake() {
    final result = _doHandshake(_connection);
    _checkLog();
    final error = result == 1 ? 0 : _sslError(_connection, result);
    if (error != 0 && error != 2 && error != 3) {
      throw HandshakeException(
        'Handshake error in ${isServer ? 'server' : 'client'}',
        _osErrorOf(),
      );
    }
    if (_checks && !_approved && (_peerChain != null || result == 1)) {
      _check();
      return verifies;
    }
    if (result != 1) return wants;
    _noteProtocol();
    return done;
  }

  void trust() => _approved = true;

  void _checkLog() {
    if (_logError case final message?) throw TlsException(message);
  }

  void _check() {
    final chain = _peerChain;
    if (chain == null) {
      isTrusted = isServer && !_requiresCertificate;
      trustError = 'no certificate';
      return;
    }
    final (trusted, reason) = _verifyPeer(
      _settings,
      _host,
      isServer,
      chain,
      _verificationResult,
    );
    isTrusted = trusted;
    trustError = reason;
  }

  static Uint8List _derOf(int certificate, _II write) {
    final length = write(certificate, 0);
    final bytes = _allocateBytes(length), place = _allocateBytes(8);
    store64(place, bytes);
    write(certificate, place);
    final der = _bytesAt(bytes, length);
    _freeBytes(bytes);
    _freeBytes(place);
    return der;
  }

  void _noteProtocol() {
    final place = _allocateBytes(16);
    store64(place, 0);
    store64(place + 8, 0);
    _selected(_connection, place, place + 8);
    final data = load64(place), length = load32(place + 8);
    if (data != 0 && length > 0) {
      selectedProtocol = utf8.decode(_bytesAt(data, length));
    }
    _freeBytes(place);
  }

  int read(Uint8List data, int at, int count) {
    final result = _sslRead(_connection, dataAddress(data) + at, count);
    _checkLog();
    if (result > 0) return result;
    final error = _sslError(_connection, result);
    // Wanting more, and the end that the peer tells, are no errors.
    if (error == 2 || error == 3 || error == 6) return 0;
    throw TlsException('Failure in reading', _osErrorOf());
  }

  int write(Uint8List data, int at, int count) {
    if (_bioControl(_output, _bioPending, 0, 0) >= _recordLimit) return 0;
    final result = _sslWrite(_connection, dataAddress(data) + at, count);
    _checkLog();
    if (result > 0) return result;
    final error = _sslError(_connection, result);
    if (error == 2 || error == 3) return 0;
    throw TlsException('Failure in writing', _osErrorOf());
  }

  void destroy() {
    _freeSsl(_connection);
    _freeContext(_context);
    if (_serverProtocols case (final at, _)) _freeBytes(at);
    _engines.remove(_connection);
  }
}
