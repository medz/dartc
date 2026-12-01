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
const _systemStackPrefix = 'OPENSSL_sk_';
void _configureSystemLogs(int context) => _configureKeyLogCallback(context);
