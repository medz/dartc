import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'boot/kernel.dart' show addresses, roEnd, roStart;
import 'boot/library.dart' as bootstrap;
import 'boot/sha.dart' show shaName;
import 'resource.dart';
import 'wire.dart';

/// The pool and decoder are shared by every image of a distribution.
final class ReleaseImage(
  final CompilerResource resource,
  final ResourceWire raw,
  final ResourceWire packed,
) {
  Uint8List sharedLibrary(
    EmittedCode native,
    Target target,
    LirModule decoder,
  ) {
    final host = resource.hosts[target]!;
    final source = native.exports['dartc_invoke']!;
    final boot = bootstrap.boot(
      mac: target.system == OperatingSystem.macos,
      original: source,
      payload: resource.pool.length,
      packed: packed.payloadLength,
      refsOffset: host.refsOffset,
      rawWire: raw.bytes.length,
      decoder: decoder,
      packedDigest: packed.digest.bytes,
      wire: packed.bytes.length,
      refsLength: host.refsLength,
      entries: resource.records,
    );
    final decode = decoder.functions
        .singleWhere((f) => f.name.endsWith('.lzDecode'))
        .name;
    final code = _append(
      native,
      emitCode(boot, target: target),
      host,
      exports: {
        ...native.exports,
        'dartc_invoke': bootstrap.invoke,
        'dartc_install_decode': '.resource.decoder.$decode',
        'dartc_install_verify': shaName,
      },
    );
    return _library(code, target, 'libdartc');
  }
}

Uint8List _library(EmittedCode code, Target target, String stem) =>
    target.system == OperatingSystem.macos
    ? linkMachoLibrary(
        code,
        name: '@rpath/$stem.dylib',
        identifier: '$stem.dylib',
      )
    : linkElfLibrary(code, name: '$stem.so');

Map<String, EmittedObject> _storage(EmittedCode program, EmittedCode boot) {
  EmittedObject blank(int bytes) =>
      EmittedObject(Uint8List(bytes), {}, writable: true);
  // The OS supplies zeroed pages. The native initializers and pthread_once
  // control word precede them so they occupy file-backed pages on all hosts.
  final objects = <String, EmittedObject>{
    ...boot.objects,
    '.auto.padStart': blank(65536),
    roStart: blank(0),
    for (final MapEntry(:key, :value) in program.constants.entries)
      if (key != buildIdSymbol) key: blank(value.length),
    for (final MapEntry(:key, :value) in program.objects.entries)
      if (!value.writable) key: blank(value.bytes.length),
    for (final MapEntry(:key, :value) in program.tables.entries)
      key: blank(4 * value.length),
    roEnd: blank(65536),
    for (final MapEntry(:key, :value) in program.objects.entries)
      if (value.writable) key: blank(value.bytes.length),
  };
  return objects;
}

EmittedCode _append(
  EmittedCode program,
  EmittedCode boot,
  ResourceHost host, {
  Map<String, String> exports = const {},
}) {
  final at = (program.text.length + 15) & ~15;
  final text = Uint8List(at + boot.text.length)
    ..setAll(0, program.text)
    ..setAll(at, boot.text);
  String bootSymbol(String symbol) =>
      symbol.startsWith('dart.') ? '.resource.decoder.$symbol' : symbol;
  final functions = {
    ...program.functions,
    for (final MapEntry(:key, :value) in boot.functions.entries)
      if (key != textSymbol) bootSymbol(key): at + value,
  };
  final objects = _storage(program, boot);
  return EmittedCode(
    text,
    functions,
    [
      ...program.relocations,
      for (final rel in boot.relocations)
        Relocation(
          at + rel.offset,
          rel.kind,
          bootSymbol(rel.symbol),
          rel.addend,
        ),
    ],
    objects: objects,
    tables: {addresses: host.symbols},
    data: {
      for (final MapEntry(:key, :value) in boot.constants.entries)
        if (key.startsWith('.auto.')) key: value,
    },
    externals: {
      ...program.externals,
      ...boot.externals.where(
        (symbol) => !program.functions.containsKey(symbol),
      ),
    },
    libraries: program.libraries,
    weakExternals: program.weakExternals,
    exports: exports,
    includesBuildId: program.includesBuildId,
    alignment: program.alignment,
    architecture: program.architecture,
  );
}
