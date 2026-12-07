/// Compilation from Dart source to native programs and libraries.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'compiler_api.dart';
import 'src/native_bindings.dart';

export 'compiler_api.dart';

/// Compiles the program at [path] to an executable.
///
/// Throws [CompileFailure] if the program has an error or is not supported yet.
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
/// library to programs that link against it.
Future<({Uint8List bytes, String header})> compileLibrary(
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
    return (bytes: bytes, header: metadata['header'] as String);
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
  'optimizations': [for (final pass in options.optimizations) pass.name],
  'environment': {...options.environment},
  'checksAssertions': options.checksAssertions,
  'collectsAlways': options.collectsAlways,
  'namesFunctions': options.namesFunctions,
  if (options.experimentalSsa) 'experimentalSsa': true,
  if (options.workers case final count?) 'workers': count,
};
