import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/source.dart';

import 'command.dart';
import 'compile.dart';

@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> _allocate(int length);

/// Starts one call. The outer native export drains events before returning to C.
/// The caller owns the four words in [out] and frees both returned buffers.
void invokeCompiler(
  Pointer<Uint8> request,
  int length,
  Pointer<UintPtr> out,
  SdkSources Function(CompileOptions) sdk,
) {
  unawaited(_invoke(request, length, out, sdk));
}

Future<void> _invoke(
  Pointer<Uint8> request,
  int length,
  Pointer<UintPtr> out,
  SdkSources Function(CompileOptions) sdk,
) async {
  Map<String, Object?> metadata;
  try {
    final text = utf8.decode(request.asTypedList(length));
    final (result, bytes) = await _run(
      jsonDecode(text) as Map<String, Object?>,
      sdk,
    );
    if (bytes != null && !_copy(bytes, out + 2)) return;
    metadata = result;
  } on CompileFailure catch (failure) {
    metadata = {
      'problems': [
        for (final problem in failure.problems)
          {
            'path': problem.path,
            'line': problem.line,
            'column': problem.column,
            'message': problem.message,
          },
      ],
    };
  } on FileSystemException catch (error) {
    metadata = {
      'error': 'filesystem',
      'message': error.message,
      'path': error.path,
      'osMessage': error.osError?.message,
      'osCode': error.osError?.errorCode,
    };
  } on OutOfMemoryError {
    return;
  } catch (error, stack) {
    metadata = {
      'error': 'unexpected',
      'message': error.toString(),
      'stack': stack.toString(),
    };
  }
  _copy(utf8.encode(jsonEncode(metadata)), out);
}

/// Writes a buffer for the caller. On allocation failure its address stays zero.
bool _copy(Uint8List bytes, Pointer<UintPtr> out) {
  final pointer = _allocate(bytes.length);
  if (pointer == nullptr) return bytes.isEmpty;
  out[0] = pointer.address;
  out[1] = bytes.length;
  pointer.asTypedList(bytes.length).setRange(0, bytes.length, bytes);
  return true;
}

Future<(Map<String, Object?>, Uint8List?)> _run(
  Map<String, Object?> request,
  SdkSources Function(CompileOptions) sdkOf,
) async {
  if (request['command'] == 'cli') {
    final output = StringBuffer(), errors = StringBuffer();
    final code = await runCommand(
      (request['arguments'] as List<Object?>).cast<String>(),
      output: output,
      errors: errors,
      sdk: sdkOf,
    );
    return (
      {
        'ok': true,
        'exitCode': code,
        'stdout': output.toString(),
        'stderr': errors.toString(),
      },
      null,
    );
  }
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
    parallel: Parallelism.tryParse(request['parallel'] as String? ?? '0')!,
  );
  final sdk = sdkOf(options);
  final path = request['path'] as String;
  if (request['command'] == 'program') {
    return ({'ok': true}, await buildProgram(path, sdk, options));
  }
  final library = await buildLibrary(
    path,
    LibraryKind.values.byName(request['kind'] as String),
    sdk,
    name: request['name'] as String,
    options: options,
  );
  final names = library.linkedNames;
  return (
    {
      'ok': true,
      'header': library.header,
      if (names != null) 'linkedNames': base64Encode(names),
    },
    library.bytes,
  );
}
