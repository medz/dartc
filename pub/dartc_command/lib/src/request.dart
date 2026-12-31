import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';
import 'command.dart';

/// What a request gives: facts as JSON, and the file that it built, if any.
typedef Answer = (Map<String, Object?> facts, Uint8List? file);

/// The bytes of the answers that no caller has taken yet, by their numbers.
final _answers = <int, List<Uint8List>>{};
var _count = 0;

/// Answers the JSON [request] of [length] bytes that `package:dartc` makes.
///
/// [answer] has room for its number, which is not 0, and two lengths: that of
/// the facts as JSON, and that of the file. [takeAnswer] gives their bytes.
void invokeCompiler(
  Pointer<Uint8> request,
  int length,
  Pointer<UintPtr> answer,
  StandardLibraries libraries,
) {
  final text = utf8.decode(request.asTypedList(length));
  unawaited(
    answerRequest(jsonDecode(text) as Map<String, Object?>, libraries).then((
      given,
    ) {
      final (facts, file) = given;
      final parts = [utf8.encode(jsonEncode(facts)), file ?? Uint8List(0)];
      _answers[++_count] = parts;
      answer[1] = parts[0].length;
      answer[2] = parts[1].length;
      answer[0] = _count;
    }),
  );
}

/// Forgets the answer [number] and writes its facts and then its file at [to],
/// unless that is null.
void takeAnswer(int number, Pointer<Uint8> to) {
  final parts = _answers.remove(number)!;
  if (to == nullptr) return;
  var at = to;
  for (final part in parts) {
    at.asTypedList(part.length).setAll(0, part);
    at += part.length;
  }
}

/// Builds or runs what [request] asks for.
Future<Answer> answerRequest(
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
          for (final problem in failure.problems)
            {
              'path': problem.path,
              'line': problem.line,
              'column': problem.column,
              'message': problem.message,
              'text': problem.text,
              'length': problem.length,
            },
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

Future<Answer> _runCommand(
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

Future<Answer> _build(
  Map<String, Object?> request,
  StandardLibraries libraries,
) async {
  final path = request['path'] as String;
  final options = CompileOptions(
    target: Target.values.byName(request['target'] as String),
    optimize: request['optimize'] as bool,
    define: (request['define'] as Map<String, Object?>).cast(),
    enableAsserts: request['enableAsserts'] as bool,
    collectsAlways: request['collectsAlways'] as bool,
    isolatePerThread: request['isolatePerThread'] as bool,
    symbols: request['symbols'] as bool,
    threads: request['threads'] as int?,
  );
  if (request['command'] == 'program') {
    final image = await buildExecutable(
      path,
      libraries,
      options,
      packages: request['packages'] as String?,
    );
    return ({'ok': true}, image.bytes);
  }
  final (:bytes, :header, :linkedNames) = await buildLibrary(
    path,
    LibraryKind.values.byName(request['kind'] as String),
    libraries,
    options,
    name: request['name'] as String,
    installName: request['installName'] as String?,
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
