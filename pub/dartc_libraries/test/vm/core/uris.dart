import 'dart:convert';

import 'package:dartc_libraries/core/core.dart' as ours;
import 'package:test/test.dart';

typedef Uri = ours.Uri;

/// Section 5.4 of RFC 3986.
void _checkReferences() {
  final base = Uri.parse('http://a/b/c/d;p?q');
  const targets = {
    'g:h': 'g:h',
    'g': 'http://a/b/c/g',
    './g': 'http://a/b/c/g',
    'g/': 'http://a/b/c/g/',
    '/g': 'http://a/g',
    '//g': 'http://g',
    '?y': 'http://a/b/c/d;p?y',
    'g?y': 'http://a/b/c/g?y',
    '#s': 'http://a/b/c/d;p?q#s',
    'g#s': 'http://a/b/c/g#s',
    'g?y#s': 'http://a/b/c/g?y#s',
    ';x': 'http://a/b/c/;x',
    'g;x': 'http://a/b/c/g;x',
    'g;x?y#s': 'http://a/b/c/g;x?y#s',
    '': 'http://a/b/c/d;p?q',
    '.': 'http://a/b/c/',
    './': 'http://a/b/c/',
    '..': 'http://a/b/',
    '../': 'http://a/b/',
    '../g': 'http://a/b/g',
    '../..': 'http://a/',
    '../../': 'http://a/',
    '../../g': 'http://a/g',
    '../../../g': 'http://a/g',
    '../../../../g': 'http://a/g',
    '/./g': 'http://a/g',
    '/../g': 'http://a/g',
    'g.': 'http://a/b/c/g.',
    '.g': 'http://a/b/c/.g',
    'g..': 'http://a/b/c/g..',
    '..g': 'http://a/b/c/..g',
    './../g': 'http://a/b/g',
    './g/.': 'http://a/b/c/g/',
    'g/./h': 'http://a/b/c/g/h',
    'g/../h': 'http://a/b/c/h',
    'g;x=1/./y': 'http://a/b/c/g;x=1/y',
    'g;x=1/../y': 'http://a/b/c/y',
    'g?y/./x': 'http://a/b/c/g?y/./x',
    'g?y/../x': 'http://a/b/c/g?y/../x',
    'g#s/./x': 'http://a/b/c/g#s/./x',
    'g#s/../x': 'http://a/b/c/g#s/../x',
  };
  targets.forEach((reference, target) {
    expect('${base.resolve(reference)}', target, reason: reference);
  });
  expect('${Uri.parse('../a/b').resolve('../../../c')}', '../../../c');
  expect('${Uri.parse('http://a').resolve('b')}', 'http://a/b');
  expect('${base.resolve('//u@g:80/h?i#j')}', 'http://u@g/h?i#j');
  expect('${base.resolve('//g:81')}', 'http://g:81');
  expect(base.isScheme('HTTP') && !base.isScheme('HTTQ'), isTrue);
  for (final (base, reference, target) in [
    ('http://a', 'b', 'http://a/b'),
    ('http://a?q', '../b?c', 'http://a/b?c'),
    ('http://a/b', './/c', 'http://a//c'),
    ('http://a//b', '../c', 'http://a/c'),
    ('http://a/b#f', '?', 'http://a/b?'),
    ('http://a/b#f', '', 'http://a/b'),
    ('http://a/b', '//c:80/d', 'http://c/d'),
    ('http://a/b', '//u@c:81#d', 'http://u@c:81#d'),
    ('//a/b', '//c', '//c'),
    ('//a/b/c', '../d', '//a/d'),
    ('x:a/b', '../../c', 'x:/c'),
    ('x:/a/b', '..//c', 'x:////c'),
    ('data:a/./b', '#c', 'data:a/./b#c'),
    ('data://a/b/./c', '../d', 'data://a/d'),
  ]) {
    final uri = Uri.parse(base).resolve(reference);
    expect('$uri', target, reason: '$base $reference');
    final again = Uri.parse(target);
    expect(
      (uri.authority, uri.path, uri.query, uri.fragment),
      (again.authority, again.path, again.query, again.fragment),
    );
  }
}

void _checkNormalForm() {
  const normal = {
    'HTTP://User@Host.COM:80/': 'http://User@host.com/',
    'https://h:443?q': 'https://h?q',
    'https://h:0080/': 'https://h:80/',
    'http://h:/': 'http://h/',
    'http://h%41%c3%a9/': 'http://ha%C3%A9/',
    '/a%7e%2f%zz b\u00e9': '/a~%2F%25zz%20b%C3%A9',
    'http://h/a/./b/../../c': 'http://h/c',
    '../../a/..': '../../',
    'a/..': './',
    'a/..//b': './/b',
    './a:b': 'a%3Ab',
    's:a/..': 's:/',
    's:a/../../b?q': 's:/b?q',
    's:../a/b/..': 's:a/',
    's:.//a': 's:/a',
    'http://[V1.aB]:8/x': 'http://[v1.ab]:8/x',
    'file:/a': 'file:///a',
    'file:..//a': 'file:////a',
    'data:text/plain,a/../b': 'data:text/plain,a/../b',
    'http://[FE80::1%25En0]:8/': 'http://[fe80::1%25En0]:8/',
    'mailto:a@b?c#d': 'mailto:a@b?c#d',
    '?': '?',
    '#': '#',
    r'a\b': 'a/b',
    '': '',
  };
  normal.forEach((text, expected) {
    final uri = Uri.parse(text);
    expect('$uri', expected, reason: text);
    // The text that needs no change takes another way.
    final again = Uri.parse('-$expected-', 1, expected.length + 1);
    expect(again, uri);
    expect(again.hashCode, uri.hashCode);
    for (final read in <Object? Function(Uri)>[
      (uri) => (uri.scheme, uri.authority, uri.userInfo, uri.host, uri.port),
      (uri) => (uri.path, uri.query, uri.fragment, uri.hasAuthority),
      (uri) => (uri.hasPort, uri.hasQuery, uri.hasFragment, uri.isAbsolute),
    ]) {
      expect(read(again), read(uri), reason: text);
    }
  });
  for (final wrong in [
    ...['::', '1a:b', 'a b:c', 'http://a:b', 'http://a:1:2', 'http://[::1'],
    ...['http://[1/]', 'http://[1?:]'],
    ...['http://[1::2::3]', 'http://[:1]', 'http://a[b/', 'http://h:-1/'],
  ]) {
    expect(() => Uri.parse(wrong), throwsFormatException, reason: wrong);
    expect(Uri.tryParse(wrong), isNull);
  }
}

void _checkComponents() {
  final uri = Uri.parse('scheme://u:p@[::1]:7/a%2Fb//c?x=1&y&x=%26+#f');
  expect(
    (uri.scheme, uri.userInfo, uri.host, uri.port, uri.path),
    ('scheme', 'u:p', '::1', 7, '/a%2Fb//c'),
  );
  expect((uri.authority, uri.fragment), ('u:p@[::1]:7', 'f'));
  expect(uri.pathSegments, ['a/b', '', 'c']);
  expect(uri.queryParameters, {'x': '& ', 'y': ''});
  expect(uri.queryParametersAll, {
    'x': ['1', '& '],
    'y': [''],
  });
  expect(() => uri.pathSegments.add(''), throwsUnsupportedError);
  expect(() => uri.queryParametersAll['x']!.add(''), throwsUnsupportedError);

  final built = Uri(
    scheme: 'S',
    host: '::1',
    path: 'a?b',
    queryParameters: {
      'a b': ['1', '\u00e9'],
      'none': <String>[],
      'null': null,
    },
    fragment: 'x#y',
  );
  expect('$built', 's://[::1]/a%3Fb?a+b=1&a+b=%C3%A9&null#x%23y');
  expect('${built.replace(host: '', path: '', query: '')}', 's://?#x%23y');
  expect('${built.removeFragment()}', '$built'.split('#').first);
  expect('${Uri(path: 'a:b')} ${Uri(path: '//a')}', 'a%3Ab ////a');
  expect('${Uri(path: '/a', port: 0)} ${Uri(host: 'h', port: 0)}', '/a //h');
  expect('${Uri(scheme: 'http', path: '/a', port: 80)}', 'http:/a');
  expect(Uri.parse('http://[v1.a]/').host, '[v1.a]');
  expect('${Uri(query: '')}${Uri(queryParameters: {})}', '?');
  expect(
    '${Uri.https('u@h:443', 'a%2F b', {'q': 'x/y'})}',
    'https://u@h/a%252F%20b?q=x%2Fy',
  );
  expect(Uri.parse('http://u@h:8/a?b').origin, 'http://h:8');
  for (final uri in ['ftp://h/', 'http:/a', 'http:a', 'http:?q', 'http://:8']) {
    expect(() => Uri.parse(uri).origin, throwsStateError, reason: uri);
  }
  expect(() => Uri.http('h/a'), throwsFormatException);
  expect('${Uri(host: 'h', path: '.')}', '//h/');
  expect(() => Uri(path: 'a', pathSegments: ['a']), throwsArgumentError);
}

void _checkEscapes() {
  const text = "aZ0-_.!~*'();/?:@&=+\$,# %\u00e9\u{1f600}";
  const tail = '%C3%A9%F0%9F%98%80';
  final component = Uri.encodeComponent(text);
  expect(component, "aZ0-_.!~*'()%3B%2F%3F%3A%40%26%3D%2B%24%2C%23%20%25$tail");
  expect(Uri.encodeFull(text), "aZ0-_.!~*'();/?:@&=+\$,#%20%25$tail");
  expect(Uri.decodeComponent(component), text);
  expect(Uri.decodeFull(Uri.encodeFull(text)), text);
  final form = Uri.encodeQueryComponent('a b~*\u00e9', encoding: latin1);
  expect(form, 'a+b~%2A%E9');
  expect(Uri.decodeQueryComponent(form, encoding: latin1), 'a b~*\u00e9');
  expect(() => Uri.decodeComponent('%4'), throwsArgumentError);
  expect(() => Uri.decodeComponent('%ff'), throwsFormatException);
}

void _checkAddresses() {
  expect(Uri.parseIPv4Address('x1.0.20.255', 1), [1, 0, 20, 255]);
  for (final wrong in [
    '1.2.3',
    '1.2.3.4.5',
    '1.2.3.256',
    '01.2.3.4',
    '1..2.3',
  ]) {
    expect(() => Uri.parseIPv4Address(wrong), throwsFormatException);
  }
  List<int> words(List<int> words) => [
    for (final word in words) ...[word >> 8, word & 0xff],
  ];
  final addresses = {
    '::': [0, 0, 0, 0, 0, 0, 0, 0],
    '::1': [0, 0, 0, 0, 0, 0, 0, 1],
    '1::': [1, 0, 0, 0, 0, 0, 0, 0],
    '1:2::7:8': [1, 2, 0, 0, 0, 0, 7, 8],
    '1:2:3:4:5:6:7::': [1, 2, 3, 4, 5, 6, 7, 0],
    'FEDC:BA98:7654:3210:FEDC:BA98:7654:3210': [
      ...[0xfedc, 0xba98, 0x7654, 0x3210, 0xfedc, 0xba98, 0x7654, 0x3210],
    ],
    '::FFFF:129.144.52.38': [0, 0, 0, 0, 0, 0xffff, 0x8190, 0x3426],
  };
  addresses.forEach((text, expected) {
    expect(Uri.parseIPv6Address(text), words(expected), reason: text);
  });
  for (final wrong in [
    ...['', ':', ':::', '1', '1:2:3:4:5:6:7', '1:2:3:4:5:6:7:8:9', '12345::'],
    ...['1::2::3', '1:', ':1', '1:2:3:4:5:6:7:1.2.3.4', '::1.2.3', '::g'],
    ...['1:2:3:4:5:6:7:8::', '1.2.3.4::'],
  ]) {
    expect(
      () => Uri.parseIPv6Address(wrong),
      throwsFormatException,
      reason: wrong,
    );
  }
}

/// The examples in the documentation of [Uri.file] and [Uri.toFilePath].
void _checkFiles() {
  String uri(String path, bool windows) =>
      '${Uri.file(path, windows: windows)}';
  expect(uri('xxx/yyy/', false), 'xxx/yyy/');
  expect(uri('/xxx/a?#%b', false), 'file:///xxx/a%3F%23%25b');
  expect(uri('C:', false), 'C%3A');
  expect(uri(r'xxx\yyy', true), 'xxx/yyy');
  expect(uri(r'\xxx\yyy/', true), 'file:///xxx/yyy/');
  expect(uri(r'C:\xxx\yyy', true), 'file:///C:/xxx/yyy');
  expect(uri(r'\\server\share\file', true), 'file://server/share/file');
  expect(() => uri('C:', true), throwsArgumentError);
  expect(() => uri(r'C:xxx\yyy', true), throwsArgumentError);
  expect('${Uri.directory('data/images', windows: false)}', 'data/images/');
  expect(
    '${Uri.directory(r'C:\data\images', windows: true)}',
    'file:///C:/data/images/',
  );

  String path(String uri, bool windows) =>
      Uri.parse(uri).toFilePath(windows: windows);
  expect(path('xxx/yyy/', false), 'xxx/yyy/');
  expect(path('file:///xxx/y%20y', false), '/xxx/y y');
  expect(path('file:///C:a', false), '/C:a');
  expect(path('xxx/yyy/', true), 'xxx\\yyy\\');
  expect(path('file:///xxx/yyy', true), r'\xxx\yyy');
  expect(path('file:///C:/xxx/yyy', true), r'C:\xxx\yyy');
  expect(path('file://server/share/file', true), r'\\server\share\file');
  expect(() => path('file:C:xxx/yyy', true), throwsUnsupportedError);
  for (final wrong in ['http://a/b', 'file:///a?b', 'file://h/a', '/a%2Fb']) {
    expect(() => path(wrong, false), throwsUnsupportedError, reason: wrong);
  }
  expect(Uri.base.toFilePath(), endsWith('/'));
}

void _checkData() {
  final text = Uri.dataFromString(
    'caf\u00e9?',
    mimeType: 'text/x y',
    encoding: utf8,
    parameters: {'a': 'b/c'},
  );
  expect('$text', 'data:text/x%20y;charset=utf-8;a=b%2Fc,caf%C3%A9?');
  final data = text.data!;
  expect(data.mimeType, 'text/x y');
  expect(data.parameters, {'charset': 'utf-8', 'a': 'b/c'});
  expect(data.contentText, 'caf%C3%A9?');
  expect(data.contentAsString(), 'caf\u00e9?');
  expect(data.isCharset('UTF8') || !data.isCharset('UTF-8'), isFalse);
  expect(data.isEncoding(utf8), isTrue);

  final bytes = Uri.dataFromBytes([68, 97, 114, 116]).data!;
  expect('$bytes', 'data:application/octet-stream;base64,RGFydA==');
  expect(bytes.contentAsBytes(), [68, 97, 114, 116]);
  final empty = ours.UriData.parse('data:,a b');
  expect((empty.mimeType, empty.charset), ('text/plain', 'US-ASCII'));
  expect(empty.contentText, 'a%20b');
  expect('${ours.UriData.parse('data:;base64,-_%3D%3D')}', 'data:;base64,+/==');
  for (final wrong in ['data:', 'data:a,b', 'data:;a,b', 'data:;base64,a']) {
    expect(() => ours.UriData.parse(wrong), throwsFormatException);
  }
  expect(Uri.parse('http://a').data, isNull);
}

void main() {
  test('references', _checkReferences);
  test('the normal form', _checkNormalForm);
  test('components', _checkComponents);
  test('escapes', _checkEscapes);
  test('addresses', _checkAddresses);
  test('files', _checkFiles);
  test('data', _checkData);
}
