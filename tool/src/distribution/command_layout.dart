import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import '../compact/archive.dart';
import '../compact/compiler.dart';

/// Stubs, bindings and method bodies follow the same interleaved first-use
/// order. Methods absent from training preserve their declaration order.
({EmittedCode code, HostCode methods}) layoutCommand(
  CompactCompiler compiler,
  HostCode original,
  CompactArchive archive,
  SdkSources sdk,
  Target target,
  Iterable<String> first,
) {
  final host = HostCode(), originals = original.symbols.values.toList();
  final bodies = Numbers<int>();
  for (final n in {...first, ...original.functions.keys}) {
    final (body, table, position) = original.functions[n]!;
    host.functions[n] = (
      bodies.number(body),
      host.bindings.number([
        for (final i in original.bindings.values[table])
          host.symbols.number(originals[i]),
      ]),
      position,
    );
  }
  final bytes = BytesBuilder(copy: false), offsets = <int>[];
  for (final i in bodies.values) {
    offsets.add(bytes.length);
    bytes.add(archive.bodies.values[i]);
    bytes.add(Uint8List((-bytes.length) & 3));
  }
  return (
    code: compiler.emit(
      archive,
      host,
      (bytes: bytes.takeBytes(), offsets: offsets),
      sdk,
      target,
    ),
    methods: host,
  );
}
