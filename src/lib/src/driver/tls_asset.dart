import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart' show buildIdSymbol;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

const _entry = 'dartc_boringssl_symbol';
const _text = '.boringssl.text',
    _readOnly = '.boringssl.ro',
    _data = '.boringssl.data';

/// Adds the pinned target image when a reachable SDK binding calls its entry.
EmittedCode withTlsAsset(EmittedCode code, SdkSources sdk, Target target) {
  if (!code.externals.contains(_entry)) return code;
  final path = 'native/io/boringSslTls/${target.label}.asset';
  final packed = sdk.files[path] ?? (throw StateError('Missing $path.'));
  final asset = unpackSdkData(packed) as Map;
  if (asset['target'] != target.label) {
    throw FormatException('Wrong target in $path.');
  }
  return _TlsImage(code, asset).attach();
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

  List<Relocation> get relocations => [
    ...code.relocations,
    for (final row in asset['relocations'] as List)
      Relocation(
        start + (row[0] as int),
        RelocationKind.values.byName(row[1] as String),
        names[row[2] as int],
        row[3] as int,
      ),
  ];

  Map<String, EmittedObject> get objects {
    final sections = asset['objects'] as List;
    return {
      for (final (i, section) in sections.indexed)
        names[i + 1]: EmittedObject(
          base64.decode(section['bytes'] as String),
          {
            for (final r in section['references'] as List)
              r[0] as int: names[r[1] as int],
          },
          addends: {
            for (final r in section['references'] as List)
              if (r[2] != 0) r[0] as int: r[2] as int,
          },
          writable: i == 1,
        ),
      ...code.objects,
    };
  }

  EmittedCode attach() {
    final payload = base64.decode(asset['text'] as String);
    final text = Uint8List(start + payload.length)
      ..setRange(0, code.text.length, code.text)
      ..setRange(start, start + payload.length, payload);
    final data = {...code.data}..remove(buildIdSymbol);
    final linked = relocations, statics = objects;
    final libraries = (asset['libraries'] as Map).cast<String, String>();
    final weak = (asset['weak'] as List).cast<String>().toSet();
    final buildId = EmittedCode.identify(
      text,
      linked,
      data: data,
      tables: code.tables,
      objects: statics,
      libraries: libraries,
      weakExternals: weak,
      alignment: alignment,
    );
    return EmittedCode(
      text,
      functions,
      linked,
      externals: {
        for (final name in code.externals)
          if (name != _entry) name,
        ...imported,
      },
      data: {
        ...data,
        if (code.data.containsKey(buildIdSymbol)) buildIdSymbol: buildId,
      },
      tables: code.tables,
      objects: statics,
      stackMaps: code.stackMaps,
      throwTargets: code.throwTargets,
      exports: code.exports,
      architecture: code.architecture,
      alignment: alignment,
      libraries: libraries,
      weakExternals: weak,
      buildId: buildId,
    );
  }
}
