import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import '../compiler_api.dart';

// The C library of the system is part of the process except on Windows.
const _memory = 'package:dartc/memory.dart';

@Native<Pointer<Void> Function(Size, Size)>(assetId: _memory, symbol: 'calloc')
external Pointer<Void> _calloc(int count, int size);

@Native<Void Function(Pointer<Void>)>(assetId: _memory, symbol: 'free')
external void _free(Pointer<Void> pointer);

@Native<Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>)>(
  assetId: 'package:dartc/compiler.dart',
  symbol: 'dartc_invoke',
)
external void _invoke(Pointer<Uint8> request, int size, Pointer<UintPtr> out);

@Native<Void Function(IntPtr, Pointer<Uint8>)>(
  assetId: 'package:dartc/compiler.dart',
  symbol: 'dartc_take',
)
external void _take(int number, Pointer<Uint8> to);

/// Invokes the bundled compiler and takes what it answers.
({Map<String, Object?> metadata, Uint8List bytes}) invoke(
  Map<String, Object?> request,
) {
  if (hostTarget == null) {
    throw UnsupportedError('dartc does not run on ${Abi.current()}.');
  }
  final text = utf8.encode(jsonEncode(request));
  // The number of the answer and two lengths, followed by the encoded request.
  final block = _calloc(1, 3 * sizeOf<UintPtr>() + text.length);
  if (block == nullptr) throw OutOfMemoryError();
  final out = block.cast<UintPtr>();
  try {
    final input = (out + 3).cast<Uint8>();
    input.asTypedList(text.length).setAll(0, text);
    _invoke(input, text.length, out);
    final facts = out[1], file = out[2];
    final buffer = _calloc(1, facts + file).cast<Uint8>();
    _take(out[0], buffer);
    if (buffer == nullptr) throw OutOfMemoryError();
    try {
      final metadata = jsonDecode(
        utf8.decode(buffer.asTypedList(facts)),
      ) as Map<String, Object?>;
      if (metadata['ok'] != true) _throwFailure(metadata);
      final bytes = (buffer + facts).asTypedList(file);
      return (metadata: metadata, bytes: Uint8List.fromList(bytes));
    } finally {
      _free(buffer.cast());
    }
  } finally {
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
          text: problem['text'] as String?,
          length: problem['length'] as int,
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
