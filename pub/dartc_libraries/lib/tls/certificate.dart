part of 'tls.dart';

/// The parts of a certificate that programs ask for.
/// [RFC 5280, 4.1](https://www.rfc-editor.org/rfc/rfc5280#section-4.1)
final class Certificate(final Uint8List der) {
  late final _Der _fields = _Der(der)[0];

  /// The place after the version, which the first one leaves out.
  late final int _first = _fields[0].tag == 0xa0 ? 1 : 0;

  _Der get _issuer => _fields[_first + 2];
  _Der get _subject => _fields[_first + 4];

  /// The names like `/C=DE/CN=example`.
  String get issuer => _nameOf(_issuer);
  String get subject => _nameOf(_subject);
  DateTime get start => _fields[_first + 3][0].time;
  DateTime get end => _fields[_first + 3][1].time;

  /// The algorithm of the public key, with the curve.
  _Der get _keyKind => _fields[_first + 5][0];

  /// The bits of the public key.
  Uint8List get _publicKey => _fields[_first + 5][1].bits;

  bool _isIssuedBy(Certificate other) =>
      base64.encode(_issuer.whole) == base64.encode(other._subject.whole);

  static const _names = {
    '2.5.4.3': 'CN',
    '2.5.4.4': 'SN',
    '2.5.4.5': 'serialNumber',
    '2.5.4.6': 'C',
    '2.5.4.7': 'L',
    '2.5.4.8': 'ST',
    '2.5.4.9': 'street',
    '2.5.4.10': 'O',
    '2.5.4.11': 'OU',
    '2.5.4.42': 'GN',
    '0.9.2342.19200300.100.1.25': 'DC',
    '1.2.840.113549.1.9.1': 'emailAddress',
  };

  static String _nameOf(_Der name) => [
    for (final set in name.parts)
      for (final entry in set.parts)
        '/${_names[entry[0].name] ?? entry[0].name}=${entry[1].text}',
  ].join();

  /// The certificates in the order in which they are sent: that of the owner,
  /// and then the issuer of each one. Files have them in either order.
  static List<Uint8List> chainOf(List<Uint8List> certificates) {
    final left = [for (final data in certificates) Certificate(data)];
    if (left.isEmpty) return const [];
    var next = left.firstWhere(
      (owner) => left.every(
        (other) => identical(other, owner) || !other._isIssuedBy(owner),
      ),
      orElse: () => left.first,
    );
    final chain = <Uint8List>[];
    while (true) {
      chain.add(next.der);
      left.remove(next);
      final issuer = left.where(next._isIssuedBy).firstOrNull;
      if (issuer == null) return chain;
      next = issuer;
    }
  }
}
