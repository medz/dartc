// OpenSSL 3 supplied by the operating system.
final _ssl = DynamicLibrary.open('libssl.so.3');
final _crypto = DynamicLibrary.open('libcrypto.so.3');
final _setOptions = _s2('SSL_set_options');
const _noRenegotiation = 1 << 30;
void _useSystemRoots(int context) {
  _defaultPaths(context);
}

(bool, String) _verifyPeer(
  _Context settings,
  String host,
  bool isServer,
  List<Uint8List> presented,
  int result,
) => (result == 0, _textAt(_verifyText(result)));
const _stackPrefix = 'OPENSSL_sk_';

final _setLogger = _tls<Void Function(Int64, Int64)>(
  'SSL_CTX_set_keylog_callback',
).asFunction<void Function(int, int)>();
final _logger = Pointer.fromFunction<Void Function(Int64, Int64)>(_logLine);

void _configureLogs(int context) => _setLogger(context, _logger.address);

void _logLine(int ssl, int line) => _engines[ssl]!.keyLog!.send(_textAt(line));
