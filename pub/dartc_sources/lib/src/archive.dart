import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_syntax/dartc_syntax.dart' show Tokens;

import 'cache.dart';
import 'standard.dart';

/// The libraries of [checkout] and the code of its [runtime] as the text of one string constant, for the
/// compiler that is built from it and has them inside: the digest of
/// [checkerOf], then each character a byte. Those are how long the first two of
/// three compressed parts are, and the parts. The digest is outside them, so that the
/// text is as long whatever it says.
///
/// The first part has a list with the lengths of the files of each part, by
/// their paths, and then its files. The second has what only programs need that
/// use `dart:io` or whose traces tell lines, so that the others need not wait
/// until it is decompressed. Between them is the code of the runtime, for
/// programs that have a heap.
///
/// A compiler [forTests] has the libraries too that no release has.
String packLibraries(
  Uri checkout,
  Uint8List runtime, {
  required bool forTests,
}) {
  final files = {
    for (final MapEntry(:key, :value) in StandardLibraries.read(
      checkout,
    ).files.entries)
      if (forTests || !StandardLibraries.unreleased.contains(key))
        key: _withoutLineComments(value()),
  };
  final parts = [
    for (final isLater in [false, true])
      {
        for (final MapEntry(:key, :value) in files.entries)
          if (_isLater(key) == isLater) key: value,
      },
  ];
  final lengths = utf8.encode(
    jsonEncode([
      for (final part in parts)
        part.map((path, text) => MapEntry(path, text.length)),
    ]),
  );
  final first = _packed([_word(lengths.length), lengths, ...parts[0].values]);
  final code = _packed([runtime]);
  return '${checkerOf(files, checkout)}'
      '${latin1.decode([..._word(first.length), ..._word(code.length)])}'
      '$first$code${_packed(parts[1].values)}';
}

String _packed(Iterable<List<int>> pieces) =>
    latin1.decode(_codec.encode([for (final piece in pieces) ...piece]));

/// Whether the second part has the file at [path].
bool _isLater(String path) =>
    const {
      'compression',
      'io',
      'packages',
      'tls',
    }.contains(path.split('/').first) ||
    StandardLibraries.namesOnly.containsKey(path);

Uint8List _word(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

/// The digest of all that decides which errors a compiler with the libraries
/// [files] finds: those, and the sources of every package that the compiler of
/// [checkout] is made of. A package that the compiler does not depend on
/// changes nothing in it.
String checkerOf(Map<String, Uint8List> files, Uri checkout) {
  final config = checkout.resolve('.dart_tool/package_config.json');
  final used = compilerPackages(checkout);
  final digests = <String>[];
  for (final package in _packages(config)) {
    final {'name': name as String, 'rootUri': root as String} = package;
    final lib = Directory.fromUri(config.resolve('$root/lib/'));
    if (!used.contains(name) || !lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.uri.path.substring(lib.uri.path.length);
      digests.add('$name/$path ${hexOf(sha256(file.readAsBytesSync()))}');
    }
  }
  for (final MapEntry(key: path, value: text) in files.entries) {
    digests.add('$path ${hexOf(sha256(text))}');
  }
  return hexOf(sha256(utf8.encode((digests..sort()).join('\n'))));
}

/// The packages that the entry of the compiler imports, and all that they
/// depend on, apart from what only their development needs.
Set<String> compilerPackages(Uri checkout) {
  final graph = checkout.resolve('.dart_tool/package_graph.json');
  final dependencies = {
    for (final package in _packages(graph))
      package['name']! as String: (package['dependencies']! as List)
          .cast<String>(),
  };
  final used = <String>{};
  final found = <String>['dartc_command', 'dartc_sources'];
  while (found.isNotEmpty) {
    final name = found.removeLast();
    if (used.add(name)) found.addAll(dependencies[name]!);
  }
  return used;
}

/// The packages that a file of pub names.
Iterable<Map<String, Object?>> _packages(Uri file) {
  final {'packages': packages as List<Object?>} =
      jsonDecode(File.fromUri(file).readAsStringSync()) as Map<String, Object?>;
  return packages.cast<Map<String, Object?>>();
}

/// The libraries that [packLibraries] made [text] of. Which packages have no
/// errors is kept where [environment] tells.
StandardLibraries unpackLibraries(
  String text, {
  Map<String, String>? environment,
}) {
  // A digest in hexadecimal digits.
  const digits = 64;
  Uint8List part(int from, [int? to]) => Uint8List.fromList(
    _codec.decode(latin1.encode(text.substring(from, to))),
  );
  const start = digits + 8;
  final words = ByteData.sublistView(
    latin1.encode(text.substring(digits, start)),
  );
  final code = start + words.getUint32(0), end = code + words.getUint32(4);
  final first = part(start, code);
  late final second = part(end);
  final names = 4 + ByteData.sublistView(first).getUint32(0);
  final lengths = jsonDecode(
    utf8.decode(Uint8List.sublistView(first, 4, names)),
  ) as List<Object?>;
  final files = <String, Uint8List Function()>{};
  for (final (index, part) in lengths.indexed) {
    var at = index == 0 ? names : 0;
    for (final MapEntry(key: path, value: length)
        in (part! as Map<String, Object?>).entries) {
      final from = at, to = at += length! as int;
      files[path] = () =>
          Uint8List.sublistView(index == 0 ? first : second, from, to);
    }
  }
  return StandardLibraries(
    files,
    cache: Cache.of(environment ?? Platform.environment),
    checker: text.substring(0, digits),
    runtime: () => part(code, end),
  );
}

/// The compiler carries the text inside it, so there is no checksum.
final _codec = ZLibCodec(level: ZLibOption.maxLevel, raw: true);

/// Problems are reported by line, so each comment leaves its line behind.
/// A comment that names a language version stays, since it says how to read
/// its library.
Uint8List _withoutLineComments(Uint8List source) {
  final kept = BytesBuilder();
  var from = 0;
  Tokens().scan(source, 0, null, (start, end) {
    final text = utf8.decode(Uint8List.sublistView(source, start, end));
    if (text.startsWith('// @dart')) return;
    kept.add(Uint8List.sublistView(source, from, start));
    from = end;
  });
  kept.add(Uint8List.sublistView(source, from));
  return kept.takeBytes();
}
