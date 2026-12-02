import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

const _entry = 'dartc_boringssl_symbol';
// The wire order used by tool/boringssl/pack.py.
const _relocationKinds = <RelocationKind>[
  .call26,
  .page21,
  .pageOffset12,
  .call32,
  .relative32,
];
const _text = '.boringssl.text',
    _readOnly = '.boringssl.ro',
    _data = '.boringssl.data';

/// Adds the pinned target image when a reachable SDK binding calls its entry.
EmittedCode withTlsAsset(EmittedCode code, SdkSources sdk, Target target) {
  if (!code.externals.contains(_entry)) return code;
  final path = 'native/io/boringSslTls/${target.label}.asset';
  final packed = sdk.assets[path] ?? (throw StateError('Missing $path.'));
  final source = _Bytes(unpackSdkBytes(packed));
  final [header, text, readOnly, writable, fixups, roRefs, rwRefs] =
      source.sections;
  final asset = jsonDecode(utf8.decode(header)) as Map;
  if (asset['target'] != target.label) {
    throw FormatException('Wrong target in $path.');
  }
  final image = _TlsImage(code, asset);
  return image.attach(text, fixups, {
    _readOnly: image.object(readOnly, roRefs, writable: false),
    _data: image.object(writable, rwRefs, writable: true),
    ...code.objects,
  });
}

final class _Bytes(final Uint8List bytes) {
  int _position = 0;

  int number() {
    var result = 0;
    for (var shift = 0; ; shift += 7) {
      final byte = bytes[_position++];
      result |= (byte & 127) << shift;
      if (byte < 128) return result;
    }
  }

  List<Uint8List> get sections {
    final result = <Uint8List>[];
    while (_position < bytes.length) {
      final size = number(), start = _position;
      _position += size;
      result.add(Uint8List.sublistView(bytes, start, _position));
    }
    return result;
  }

  Iterable<(int, int, int, int)> entries({required bool code}) sync* {
    final previous = <int, int>{};
    var position = 0;
    while (_position < bytes.length) {
      final key = number(), symbol = number();
      position += code ? key >> 3 : _signed(key);
      final addend = (previous[symbol] ?? 0) + _signed(number());
      previous[symbol] = addend;
      yield (position, code ? key & 7 : 0, symbol, addend);
    }
  }

  static int _signed(int value) => (value >> 1) ^ -(value & 1);
}

final class _TlsImage(final EmittedCode code, final Map asset) {
  late final imported = (asset['imports'] as List).cast<String>();
  late final names = [_text, _readOnly, _data, ...imported];
  late final alignment = asset['alignment'] as int;
  late final start = (code.text.length + alignment - 1) & -alignment;
  late final functions = {
    ...code.functions,
    _text: start,
    _entry: start + (asset['entry'] as int),
  };

  List<Relocation> _relocations(Uint8List fixes) => [
    ...code.relocations,
    for (final (offset, kind, symbol, addend) in _Bytes(
      fixes,
    ).entries(code: true))
      Relocation(start + offset, _relocationKinds[kind], names[symbol], addend),
  ];

  EmittedObject object(
    Uint8List bytes,
    Uint8List refs, {
    required bool writable,
  }) {
    final references = <int, String>{}, addends = <int, int>{};
    for (final (offset, _, symbol, addend) in _Bytes(
      refs,
    ).entries(code: false)) {
      references[offset] = names[symbol];
      if (addend != 0) addends[offset] = addend;
    }
    return EmittedObject(
      bytes,
      references,
      addends: addends,
      writable: writable,
    );
  }

  EmittedCode attach(
    Uint8List payload,
    Uint8List fixes,
    Map<String, EmittedObject> objects,
  ) {
    final text = Uint8List(start + payload.length)
      ..setRange(0, code.text.length, code.text)
      ..setRange(start, start + payload.length, payload);
    final libraries = (asset['libraries'] as Map).cast<String, String>();
    final weak = (asset['weak'] as List).cast<String>().toSet();
    return EmittedCode(
      text,
      functions,
      _relocations(fixes),
      externals: {
        for (final name in code.externals)
          if (name != _entry) name,
        ...imported,
      },
      data: code.constants,
      tables: code.tables,
      objects: objects,
      stackMaps: code.stackMaps,
      throwTargets: code.throwTargets,
      exports: code.exports,
      architecture: code.architecture,
      alignment: alignment,
      libraries: libraries,
      weakExternals: weak,
      includesBuildId: code.includesBuildId,
    );
  }
}
