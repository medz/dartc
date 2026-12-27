import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/der.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/names.dart';

import 'support/der.dart';

GeneralName _host(String text) => .new(GeneralName.host, utf8.encode(text));
GeneralName _address(List<int> bytes) =>
    .new(GeneralName.address, Uint8List.fromList(bytes));
GeneralName _mail(String text) => .new(GeneralName.email, utf8.encode(text));
GeneralName _directory(List<(int, int, String)> attributes) =>
    .new(GeneralName.directory, name(attributes));

/// The limits that a certificate writes for these names.
NameConstraints _limits({
  List<GeneralName>? permitted,
  List<GeneralName>? excluded,
  List<int> more = const [],
}) {
  Uint8List trees(int tag, List<GeneralName> names) => der(tag, [
    for (final GeneralName(:tag, :value) in names)
      sequence([
        der(tag, [value]),
        more,
      ]),
  ]);
  return .new(
    DerReader(
      Uint8List.fromList([
        if (permitted != null) ...trees(0xa0, permitted),
        if (excluded != null) ...trees(0xa1, excluded),
      ]),
    ),
  );
}

void main() {
  test('the host of a connection', _testHosts);
  test('the address of a connection', _testAddresses);
  test('limits of hosts', _testHostLimits);
  test('limits of addresses', _testAddressLimits);
  test('limits of directories', _testDirectoryLimits);
  test(
    'a limit of another kind refuses the names that it is for',
    _testOtherLimits,
  );
  test('a limit is well formed', _testForm);
}

void _testHosts() {
  for (final (inCertificate, host, isSame) in [
    ('example.com', 'example.com', true),
    ('EXAMPLE.com', 'example.COM', true),
    ('example.com', 'example.com.', true),
    ('example.com', 'www.example.com', false),
    ('www.example.com', 'example.com', false),
    ('localhost', 'localhost', true),
    ('my_host.example', 'my_host.example', true),
    ('*.example.com', 'www.example.com', true),
    ('*.example.com', 'WWW.example.com.', true),
    ('*.example.com', 'example.com', false),
    ('*.example.com', '.example.com', false),
    ('*.example.com', 'a.b.example.com', false),
    ('*.example.com', '*.example.com', false),
    ('w*.example.com', 'www.example.com', false),
    ('www.*.com', 'www.example.com', false),
    ('*', 'localhost', false),
    ('*.', 'localhost.', false),
    ('example.com.', 'example.com', false),
    ('', '', false),
    ('.', '.', false),
    ('example.com\x00.test', 'example.com', false),
    ('bücher.example', 'bücher.example', false),
    ('BÜCHER.example', 'bücher.example', false),
    // The sign for kelvin is a K, but not in DNS.
    ('kelvin.example', '\u212aelvin.example', false),
    ('xn--bcher-kva.example', 'xn--bcher-kva.example', true),
    ('127.0.0.1', '127.0.0.1', false),
    ('127.1', '127.1', false),
    ('*.0.0.1', '127.0.0.1', false),
    ('a..example', 'a..example', false),
    ('${'a' * 64}.example', '${'a' * 64}.example', false),
    ('${'a' * 63}.example', '${'a' * 63}.example', true),
  ]) {
    expect(
      includesHost([_host(inCertificate)], host),
      isSame,
      reason: '$inCertificate for $host',
    );
  }
}

void _testAddresses() {
  final local = _address([127, 0, 0, 1]);
  final long = _address([...List.filled(15, 0), 1]);
  for (final (address, host, isSame) in [
    (local, '127.0.0.1', true),
    (local, '127.0.0.2', false),
    (local, '127.0.0.01', false),
    (local, '127.00.0.1', false),
    (local, '0127.0.0.1', false),
    (local, '127.1', false),
    (local, '::1', false),
    (local, '::ffff:127.0.0.1', false),
    (long, '::1', true),
    (long, '0:0::0:1', true),
    (long, '::1%eth0', true),
    (long, '::2', false),
    (long, '[::1]', false),
  ]) {
    expect(includesHost([address], host), isSame, reason: host);
  }
  expect(
    includesHost([
      _address([10, 0, 0, 1]),
    ], '10.0.0.1'),
    isTrue,
  );
  expect(includesHost([_host('other'), local], '127.0.0.1'), isTrue);
  expect(includesHost([_mail('example.com')], 'example.com'), isFalse);
}

void _testHostLimits() {
  final permitting = _limits(permitted: [_host('example.com')]);
  final excluding = _limits(excluded: [_host('b.example.com')]);
  for (final (text, isPermitted, isLeft) in [
    ('example.com', true, true),
    ('Example.COM', true, true),
    ('b.example.com', true, false),
    ('a.b.example.com', true, false),
    ('ab.example.com', true, true),
    ('myexample.com', false, true),
    ('other.test', false, true),
    ('*.example.com', true, false),
    ('*.b.example.com', true, false),
    ('*.a.example.com', true, true),
    ('*.com', false, true),
    // None of these names a host, so nobody knows where it belongs.
    ('.example.com', false, false),
    ('*.*.example.com', false, false),
    ('b*.example.com', false, false),
    ('example.com.', false, false),
    ('', false, false),
  ]) {
    expect(permitting.allow([_host(text)]), isPermitted, reason: text);
    expect(excluding.allow([_host(text)]), isLeft, reason: text);
  }
  final none = _limits(excluded: [_host('')]);
  expect(none.allow([_host('example.com')]), isFalse);
  expect(none.allow([_host('*.example.com')]), isFalse);
  expect(none.allow([_address(List.filled(4, 1))]), isTrue);
  // Each name has to be permitted, by any of the limits of its kind.
  final two = _limits(permitted: [_host('a.test'), _host('b.test')]);
  expect(two.allow([_host('a.test'), _host('b.test')]), isTrue);
  expect(two.allow([_host('a.test'), _host('c.test')]), isFalse);
}

void _testAddressLimits() {
  final four = _limits(
    permitted: [
      _address([10, 1, 0, 0, 255, 255, 0, 0]),
    ],
  );
  expect(
    four.allow([
      _address([10, 1, 2, 3]),
    ]),
    isTrue,
  );
  expect(
    four.allow([
      _address([10, 2, 2, 3]),
    ]),
    isFalse,
  );
  expect(four.allow([_address(List.filled(16, 1))]), isFalse);
  expect(four.allow([_host('example.com')]), isTrue);
  final all = _limits(excluded: [_address(List.filled(32, 0))]);
  expect(all.allow([_address(List.filled(16, 1))]), isFalse);
  expect(
    all.allow([
      _address([10, 1, 2, 3]),
    ]),
    isTrue,
  );
}

void _testDirectoryLimits() {
  const utf8 = Tag.utf8String, printable = Tag.printableString;
  final base = [(10, utf8, 'Ex Ample')];
  final permitting = _limits(permitted: [_directory(base)]);
  final excluding = _limits(excluded: [_directory(base)]);
  for (final (attributes, isPermitted, isLeft) in [
    (base, true, false),
    ([...base, (3, utf8, 'a')], true, false),
    // Only the same bytes are surely permitted. What could be meant to be
    // the same is excluded.
    ([(10, printable, 'EX  ample')], false, false),
    ([(10, 20, 'other')], false, false),
    ([(10, utf8, 'Éx Ample')], false, false),
    ([(10, utf8, 'Ex\x00Ample')], false, false),
    ([(10, utf8, 'other')], false, true),
    ([(3, utf8, 'Ex Ample')], false, true),
    ([(3, utf8, 'a'), ...base], false, true),
    (<(int, int, String)>[], false, true),
  ]) {
    final names = [_directory(attributes)];
    expect(permitting.allow(names), isPermitted, reason: '$attributes');
    expect(excluding.allow(names), isLeft, reason: '$attributes');
  }
}

void _testOtherLimits() {
  for (final limits in [
    _limits(permitted: [_mail('example.com')]),
    _limits(excluded: [_mail('example.com')]),
  ]) {
    expect(limits.allow([_mail('a@example.com')]), isFalse);
    expect(limits.allow([_host('example.com')]), isTrue);
  }
}

void _testForm() {
  final host = _host('example.com');
  expect(
    () => _limits(permitted: [host], more: [0x80, 1, 0]),
    isNot(throwsA(anything)),
  );
  for (final limits in [
    _limits,
    () => _limits(permitted: []),
    () => _limits(permitted: [host], excluded: []),
    () => _limits(permitted: [host], more: [0x80, 1, 1]),
    () => _limits(permitted: [host], more: [0x81, 1, 1]),
    for (final text in ['.example.com', '*.example.com', 'a b'])
      () => _limits(permitted: [_host(text)]),
    for (final bytes in [
      [10, 1, 2, 3],
      [10, 1, 0, 0, 255, 0, 255, 0],
      [10, 1, 0, 0, 255, 253, 0, 0],
      List.filled(16, 0),
    ])
      () => _limits(permitted: [_address(bytes)]),
  ]) {
    expect(limits, throwsA(isA<TlsFailure>()));
  }
}
