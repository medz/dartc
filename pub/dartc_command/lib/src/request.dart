import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';

/// What a request gives: facts as JSON, and the file that it built, if any.
typedef Answer = (Map<String, Object?> facts, Uint8List? file);

/// Builds what [request] asks for. Tests make it, for they need more than the
/// command tells of a build and lets it do.
Future<Answer> answerRequest(
  Map<String, Object?> request,
  StandardLibraries libraries,
) async {
  try {
    return await _build(request, libraries);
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

Future<Answer> _build(
  Map<String, Object?> request,
  StandardLibraries libraries,
) async {
  final path = request['path'] as String;
  final collectsAlways = request['collectsAlways'] as bool;
  final options = CompileOptions(
    target: Target.values.byName(request['target'] as String),
    optimize: request['optimize'] as bool,
    define: (request['define'] as Map<String, Object?>).cast(),
    enableAsserts: request['enableAsserts'] as bool,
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
      tracesErrors: request['tracesErrors'] as bool? ?? false,
      linesRoot: request['linesRoot'] as String?,
      collectsAlways: collectsAlways,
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
    collectsAlways: collectsAlways,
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
