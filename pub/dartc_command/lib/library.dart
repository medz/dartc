/// The compiler for a program that has it as a library, in place of the command.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:dartc_sources/dartc_sources.dart';

import 'dartc_command.dart';

/// `dartc_write` in `tool/library/dartc.h`.
typedef HostWrite = Void Function(Pointer<Void>, Int32, Pointer<Uint8>, Int64);

typedef _Write = void Function(Pointer<Void>, int, Pointer<Uint8>, int);

/// Whether a call of this thread has not returned.
var _isBusy = false;

/// Does what `dartc_run` in `tool/library/dartc.h` tells. [libraries] gives the
/// standard libraries.
///
/// The work has an isolate of its own, whose memory is gone once it is done and
/// whose errors do not end the host. The thread of the host only hands on what
/// that says.
void runForHost(
  int count,
  Pointer<Pointer<Uint8>> arguments,
  Pointer<NativeFunction<HostWrite>> write,
  Pointer<Void> context,
  Pointer<Int32> exitCode,
  StandardLibraries Function() libraries,
) {
  void end(int code) {
    if (exitCode != nullptr) exitCode.value = code;
  }

  // Whatever happens, the host has a number to read.
  end(70);
  if (_isBusy) return;
  _isBusy = true;
  final from = ReceivePort();
  void tell(int stream, String text) {
    if (write == nullptr) return;
    final bytes = utf8.encode(text);
    final call = write.asFunction<_Write>(isLeaf: true);
    // The official analyzer knows this only of functions with @Native.
    // ignore: address_position
    call(context, stream, bytes.address, bytes.length);
  }

  void fail(Object? error, Object? stack) => tell(2, '$error\n$stack\n');
  void finish() {
    from.close();
    _isBusy = false;
  }

  from.listen((message) {
    switch (message) {
      case (final int stream, final String text):
        return tell(stream, text);
      case final int code:
        end(code);
      case [final error, final stack]:
        fail(error, stack);
    }
    finish();
  });
  final given = [for (var i = 0; i < count; i++) _textAt(arguments[i])];
  unawaited(
    Isolate.spawn(_work, (
      from.sendPort,
      given,
      libraries,
    ), onError: from.sendPort).then<void>(
      (_) {},
      // The system may have no thread left for it.
      onError: (Object error, StackTrace stack) {
        fail(error, stack);
        finish();
      },
    ),
  );
}

/// The UTF-8 at [start] up to a zero.
String _textAt(Pointer<Uint8> start) {
  var length = 0;
  while (start[length] != 0) {
    length++;
  }
  return utf8.decode(start.asTypedList(length), allowMalformed: true);
}

Future<void> _work(
  (SendPort, List<String>, StandardLibraries Function()) given,
) async {
  final (to, arguments, libraries) = given;
  final output = _Sink(to, 1), errors = _Sink(to, 2);
  to.send(switch (arguments) {
    ['build' || 'check' || '--version', ...] => await runCommand(
      arguments,
      libraries(),
      output: output,
      errors: errors,
    ),
    ['-h' || '--help'] => output.tell(
      'The library of dartc has these commands:\n'
      '  build    dartc build --help tells more\n'
      '  check    dartc check --help tells more\n'
      '  --version',
      0,
    ),
    _ => errors.tell(
      'The library of dartc has only the commands build and check. '
      'For the others, run the program dartc.',
      64,
    ),
  });
}

/// Sends what is written with the number of its [_stream].
final class _Sink(final SendPort _to, final int _stream) implements StringSink {
  /// Writes [text] as a line and gives [code].
  int tell(String text, int code) {
    writeln(text);
    return code;
  }

  @override
  void write(Object? object) {
    final text = '$object';
    if (text != '') _to.send((_stream, text));
  }

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));
}
