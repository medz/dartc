// The target loader supplies the system implementation when TLS is used.
int _tlsAddress(String name, _TlsLibrary library) =>
    (library == _TlsLibrary.crypto ? _crypto : _ssl).lookup<Void>(name).address;
const _stackPrefix = _systemStackPrefix;
final _contextControl = _s4('SSL_CTX_ctrl');
int _setMinimum(int context, int version) =>
    _contextControl(context, 123, version, 0);
int _setServerName(int ssl, int name) => _sslControl(ssl, 55, 0, name);
int _addChainCertificate(int context, int issuer) =>
    _contextControl(context, 89, 0, issuer);
void _configureRenegotiation(int ssl, bool enabled) {
  if (!enabled) _setOptions(ssl, _noRenegotiation);
}

void _configureLogs(int context) => _configureSystemLogs(context);
