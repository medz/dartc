/// Compilation from Dart source to native programs and libraries.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'compiler_api.dart';
import 'src/native_bindings.dart';

export 'compiler_api.dart';

/// Compiles the program at [path] to an executable.
///
/// Throws [CompileFailure] if the program has an error or is not supported yet,
/// and [RangeError] if [options] allow no thread.
Future<Uint8List> compileProgram(
  String path, [
  CompileOptions options = const CompileOptions(),
]) {
  final request = _request('program', path, options);
  return Isolate.run(() => invoke(request).bytes);
}

/// Compiles the library at [path] and returns its bytes and C header.
///
/// [name] is the intended file name. On macOS, it also identifies the shared
/// library to programs that link against it. The linkers of Windows do not read
/// a shared library. They need `linkedNames`, an import library for it, which
/// is null for all other systems and kinds.
Future<({Uint8List bytes, String header, Uint8List? linkedNames})>
compileLibrary(
  String path,
  LibraryKind kind, {
  required String name,
  CompileOptions options = const CompileOptions(),
}) {
  final request = _request('library', path, options)
    ..['kind'] = kind.name
    ..['name'] = File(name).absolute.path;
  return Isolate.run(() {
    final (:metadata, :bytes) = invoke(request);
    return (
      bytes: bytes,
      header: metadata['header'] as String,
      linkedNames: switch (metadata['linkedNames']) {
        final String names => base64Decode(names),
        _ => null,
      },
    );
  });
}

Map<String, Object?> _request(
  String command,
  String path,
  CompileOptions options,
) => {
  'command': command,
  'path': File(path).absolute.path,
  'target': options.target.name,
  'optimize': options.optimize,
  'define': {...options.define},
  'enableAsserts': options.enableAsserts,
  'collectsAlways': options.collectsAlways,
  'isolatePerThread': options.isolatePerThread,
  'symbols': options.symbols,
  'threads': switch (options.threads) {
    final n? when n < 1 => throw RangeError.range(n, 1, null, 'threads'),
    final n => n,
  },
};
