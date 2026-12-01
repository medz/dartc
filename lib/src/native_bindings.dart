import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import '../compiler_api.dart';

@Native<Pointer<Void> Function(Size, Size)>(symbol: 'calloc')
external Pointer<Void> _calloc(int count, int size);

@Native<Void Function(Pointer<Void>)>(symbol: 'free')
external void _free(Pointer<Void> pointer);

@Native<Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>)>(
  assetId: 'package:dartc/compiler.dart',
  symbol: 'dartc_invoke',
)
external void _invoke(Pointer<Uint8> request, int size, Pointer<UintPtr> out);

/// Invokes the bundled compiler and takes ownership of its returned buffers.
({Map<String, Object?> metadata, Uint8List bytes}) invoke(
  Map<String, Object?> request,
) {
  if (hostTarget == null) {
    throw UnsupportedError('dartc does not run on ${Abi.current()}.');
  }
  final text = utf8.encode(jsonEncode(request));
  // Two (address, length) pairs, followed by the encoded request.
  final block = _calloc(1, 4 * sizeOf<UintPtr>() + text.length);
  if (block == nullptr) throw OutOfMemoryError();
  final out = block.cast<UintPtr>();
  try {
    final input = (out + 4).cast<Uint8>();
    input.asTypedList(text.length).setAll(0, text);
    _invoke(input, text.length, out);
    if (out[0] == 0) throw OutOfMemoryError();
    final json = utf8.decode(
      Pointer<Uint8>.fromAddress(out[0]).asTypedList(out[1]),
    );
    final metadata = jsonDecode(json) as Map<String, Object?>;
    if (metadata['ok'] != true) _throwFailure(metadata);
    final bytes = out[3] == 0
        ? Uint8List(0)
        : Uint8List.fromList(
            Pointer<Uint8>.fromAddress(out[2]).asTypedList(out[3]),
          );
    return (metadata: metadata, bytes: bytes);
  } finally {
    _free(Pointer.fromAddress(out[0]));
    _free(Pointer.fromAddress(out[2]));
    _free(block);
  }
}

Never _throwFailure(Map<String, Object?> metadata) {
  if (metadata['problems'] case final List<Object?> problems) {
    throw CompileFailure([
      for (final problem in problems.cast<Map<String, Object?>>())
        SourceProblem(
          problem['path'] as String,
          problem['line'] as int,
          problem['column'] as int,
          problem['message'] as String,
        ),
    ]);
  }
  final message = metadata['message'] as String;
  if (metadata['error'] == 'filesystem') {
    throw FileSystemException(
      message,
      metadata['path'] as String?,
      metadata['osCode'] == null
          ? null
          : OSError(metadata['osMessage'] as String, metadata['osCode'] as int),
    );
  }
  Error.throwWithStackTrace(
    StateError(message),
    StackTrace.fromString(metadata['stack'] as String),
  );
}

/// Runs the compiler's command-line entry and forwards its diagnostics.
int runCompilerCommand(List<String> arguments) {
  final result = invoke({'command': 'cli', 'arguments': arguments}).metadata;
  stdout.write(result['stdout'] as String);
  stderr.write(result['stderr'] as String);
  return result['exitCode'] as int;
}
