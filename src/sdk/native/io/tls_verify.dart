// The verification hook records the peer chain before the BIO can send the
// next flight. Only the same chain is accepted on a client renegotiation.
final _setCertVerify = _tls<Void Function(Int64, Int64, Int64)>(
  'SSL_CTX_set_cert_verify_callback',
).asFunction<void Function(int, int, int)>();
final _verifyChain = _s1('X509_verify_cert', .crypto);
final _storeError = _s1('X509_STORE_CTX_get_error', .crypto);
final _getLeaf = _s1('X509_STORE_CTX_get0_cert', .crypto);
final _untrusted = _s1('X509_STORE_CTX_get0_untrusted', .crypto);
final _exData = _s2('X509_STORE_CTX_get_ex_data', .crypto);
final _sslSlot = _tls<Int32 Function()>('SSL_get_ex_data_X509_STORE_CTX_idx')
    .asFunction<int Function()>()();
final _verifiers = Pointer.fromFunction<Int32 Function(Int64, Int64)>(
  _verifyFor,
  0,
);

int _verifyFor(int context, int unused) {
  final engine = _engines[_exData(context, _sslSlot)]!;
  final stack = _untrusted(context), leaf = _getLeaf(context);
  final chain = [
    _Engine._derOf(leaf, _writeCertificate),
    if (stack != 0)
      for (var i = 0; i < _stackSize(stack); i++)
        if (_stackAt(stack, i) case final item when item != leaf)
          _Engine._derOf(item, _writeCertificate),
  ];
  final first = engine._peerChain;
  if (first == null) {
    engine._peerChain = chain;
    final valid = _verifyChain(context), reason = _storeError(context);
    // A failed verification without a reason is X509_V_ERR_UNSPECIFIED.
    engine._verificationResult = valid != 1 && reason == 0 ? 1 : reason;
    return 1;
  }
  if (!engine._renegotiates || first.length != chain.length) return 0;
  for (var i = 0; i < chain.length; i++) {
    final before = first[i], after = chain[i];
    if (before.length != after.length) return 0;
    for (var j = 0; j < before.length; j++) {
      if (before[j] != after[j]) return 0;
    }
  }
  return 1;
}
