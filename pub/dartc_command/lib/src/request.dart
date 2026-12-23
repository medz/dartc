import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';
import 'command.dart';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> _allocate(int bytes);

/// What a request gives: facts as JSON, and the file that it built, if any.
typedef _Answer = (Map<String, Object?> facts, Uint8List? file);

/// Answers the JSON [request] of [length] bytes that `package:dartc` makes.
///
/// [answer] has room for two buffers, each an address and a length: the facts
/// as JSON, and the file. The caller frees both. The address of the facts
/// stays 0 if there is no memory for the answer.
void invokeCompiler(
  Pointer<Uint8> request,
  int length,
  Pointer<UintPtr> answer,
  StandardLibraries libraries,
) {
  final text = utf8.decode(request.asTypedList(length));
  unawaited(
    _answer(jsonDecode(text) as Map<String, Object?>, libraries).then((given) {
      final (facts, file) = given;
      if (file == null || _give(file, answer + 2)) {
        _give(utf8.encode(jsonEncode(facts)), answer);
      }
    }),
  );
}

bool _give(Uint8List bytes, Pointer<UintPtr> to) {
  final buffer = _allocate(bytes.length);
  if (buffer == nullptr) return false;
  buffer.asTypedList(bytes.length).setAll(0, bytes);
  to[0] = buffer.address;
  to[1] = bytes.length;
  return true;
}

Future<_Answer> _answer(
  Map<String, Object?> request,
  StandardLibraries libraries,
) async {
  try {
    return request['command'] == 'cli'
        ? await _runCommand(request, libraries)
        : await _build(request, libraries);
  } on CompileFailure catch (failure) {
    return (
      {
        'problems': [
          for (final SourceProblem(:path, :line, :column, :message)
              in failure.problems)
            {'path': path, 'line': line, 'column': column, 'message': message},
        ],
      },
      null,
    );
  } on FileSystemException catch (error) {
    return (
      {
        'error': 'filesystem',
        'message': error.message,
        'path': error.path,
        'osMessage': error.osError?.message,
        'osCode': error.osError?.errorCode,
      },
      null,
    );
  } catch (error, stack) {
    return (
      {'error': 'unexpected', 'message': '$error', 'stack': '$stack'},
      null,
    );
  }
}

Future<_Answer> _runCommand(
  Map<String, Object?> request,
  StandardLibraries libraries,
) async {
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    (request['arguments'] as List<Object?>).cast(),
    libraries,
    output: output,
    errors: errors,
  );
  return (
    {'ok': true, 'exitCode': code, 'stdout': '$output', 'stderr': '$errors'},
    null,
  );
}

Future<_Answer> _build(
  Map<String, Object?> request,
  StandardLibraries libraries,
) async {
  final path = request['path'] as String;
  final options = CompileOptions(
    target: Target.values.byName(request['target'] as String),
    optimizations: {
      for (final name in request['optimizations'] as List<Object?>)
        Optimization.values.byName(name as String),
    },
    environment: (request['environment'] as Map<String, Object?>).cast(),
    checksAssertions: request['checksAssertions'] as bool,
    collectsAlways: request['collectsAlways'] as bool,
    namesFunctions: request['namesFunctions'] as bool,
    parallel: Parallelism.tryParse(request['parallel'] as String)!,
  );
  if (request['command'] == 'program') {
    final image = await buildExecutable(path, libraries, options);
    return ({'ok': true}, image.bytes);
  }
  final (:bytes, :header, :linkedNames) = await buildLibrary(
    path,
    LibraryKind.values.byName(request['kind'] as String),
    libraries,
    options,
    name: request['name'] as String,
  );
  return (
    {
      'ok': true,
      'header': header,
      if (linkedNames != null) 'linkedNames': base64Encode(linkedNames),
    },
    bytes,
  );
}
