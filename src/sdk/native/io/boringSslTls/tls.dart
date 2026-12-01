import 'dart:ffi' show Native;

@Native<Int64 Function(Int64)>(symbol: 'dartc_boringssl_symbol')
external int _boringSymbol(int name);

int _tlsAddress(String name, _TlsLibrary library) {
  final text = _cString(name);
  final address = _boringSymbol(text);
  _freeBytes(text);
  if (address == 0) throw UnsupportedError('BoringSSL does not provide $name.');
  return address;
}

const _stackPrefix = 'OPENSSL_sk_';
final _setMinimum = _s2('SSL_CTX_set_min_proto_version');
final _setServerName = _s2('SSL_set_tlsext_host_name');
final _addChainCertificate = _s2('SSL_CTX_add0_chain_cert');
final _renegotiationMode = _tls<Void Function(Int64, Int32)>(
  'SSL_set_renegotiate_mode',
).asFunction<void Function(int, int)>();
void _configureRenegotiation(int ssl, bool enabled) {
  // ssl_renegotiate_freely and ssl_renegotiate_never.
  _renegotiationMode(ssl, enabled ? 2 : 0);
}

void _configureLogs(int context) => _configureKeyLogCallback(context);
