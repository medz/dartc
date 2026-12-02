// Traces of the stack: where the calls of the frames return to, which are
// told as places in the source only when the text is asked for.
import 'dart:_heap/machine.dart'
    show codeStart, frameAddress, load64, load8, sourcePlaces, stackMaps;
import 'dart:_heap/objects.dart' show storeInt64, storeUint8;
import 'dart:_heap/places.dart' show SourceName, SourcePlaces;
import 'dart:_heap/returns.dart' show findStackMap;
import 'dart:_internal' show tellAwaiters;

/// The frames when it was made, each as where its call returns to, and where
/// the bodies of `async` functions waited that wait for the one there.
final class _Trace implements StackTrace {
  final List<int> _returns, _awaiters;
  _Trace(this._returns, this._awaiters);

  late final String _text = _told(_returns, _awaiters);

  String toString() => _text;
}

/// The trace of the function that calls this.
StackTrace _traceHere() {
  final places = sourcePlaces();
  if (places == 0) return StackTrace.empty;
  final start = codeStart();
  try {
    final returns = <int>[];
    // A frame starts with the caller's, then where it returns to. Frames of C
    // need not tell their callers' frames, so they end the trace.
    _appendTraceFrames(returns, frameAddress(), start);
    return _Trace(returns, tellAwaiters?.call() ?? const []);
  } on OutOfMemoryError {
    // What is thrown is thrown all the same.
    return StackTrace.empty;
  }
}

/// Collects return addresses up to the first external frame.
void _appendTraceFrames(List<int> returns, int frame, int start) {
  final maps = stackMaps();
  while (frame != 0) {
    final at = load64(frame + 8) - start;
    if (findStackMap(maps, at) == 0) break;
    returns.add(at);
    frame = load64(frame);
  }
}

/// The text of the frames that return to [returns], as the official runtime
/// writes it in programs compiled ahead of time.
String _told(List<int> returns, List<int> awaiters) {
  final table = SourcePlaces(sourcePlaces());
  final name = SourceName();
  String text(int end) => _readSourceName(name, end);
  final result = StringBuffer();
  var count = 0;
  var last = '';
  void write(String function, String where) {
    result.writeln('${'#${count++}'.padRight(8)}$function ($where)');
    last = function;
  }

  /// Tells the frames of the call returning to [at]. Gives whether that is
  /// where a body goes on after it waited.
  bool tell(int at) {
    for (var place = at < 0 ? -at : table.find(at); place != 0;) {
      final frame = table.frame(place);
      final function = text(table.function(frame)),
          uri = text(table.file(frame));
      final line = (frame >> 20) & 0xfffff;
      place = frame >> 40;
      final inAsync = uri.startsWith('dart:async/');
      if (inAsync && function == '_resumeAsync') return true;
      // The runtime is not told, nor what makes traces and starts and resumes
      // bodies. Nor the functions of the runtime that throw for operations.
      if (uri.startsWith('dart:_heap/') ||
          inAsync &&
              (function == '_startAsync' ||
                  function == '_SuspendState._resume') ||
          uri.startsWith('dart:core/') &&
              (function == 'StackTrace.current' ||
                  function == '_markThrown' ||
                  function.startsWith('_throw'))) {
        continue;
      }
      write(function, '$uri:$line');
    }
    return false;
  }

  for (final at in returns) {
    if (!tell(at)) continue;
    result.writeln('<asynchronous suspension>');
    for (final awaiter in awaiters) {
      tell(awaiter);
      result.writeln('<asynchronous suspension>');
    }
    return result.toString();
  }
  // What calls `main` is told as the official runtime has it.
  if (last == 'main') {
    write(
      '_delayEntrypointInvocation.<anonymous closure>',
      'dart:isolate-patch/isolate_patch.dart:313',
    );
    write(
      '_RawReceivePort._handleMessage',
      'dart:isolate-patch/isolate_patch.dart:192',
    );
  }
  return result.toString();
}

/// Copies each piece directly to its final position in a single string.
String _readSourceName(SourceName name, int end) {
  name.read(end);
  final length = name.endByte >> name.widthShift;
  final String result = name.widthShift == 0
      ? _OneByteString._allocate(length)
      : _TwoByteString._allocate(length);
  do {
    final start = name.startByte,
        stop = name.endByte,
        source = name.bytesAddress;
    var at = start;
    while (at + 8 <= stop) {
      storeInt64(result, at, load64(source + at - start));
      at += 8;
    }
    while (at < stop) {
      storeUint8(result, at, load8(source + at - start));
      at++;
    }
  } while (name.previous());
  return result;
}
