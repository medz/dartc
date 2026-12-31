// Every throw comes with a stack trace, an Error keeps that of its first
// throw, and rethrow passes on the one that was caught.

class Fault extends Error {
  final int n;
  Fault(this.n);
  String toString() => 'fault $n';
}

class Imitation implements Error {
  StackTrace? get stackTrace => null;
}

int dig(int depth) => depth == 0 ? throw 'bottom' : 1 + dig(depth - 1);

int at(List<int> list, int index) => list[index];

StackTrace? caught(void Function() run) {
  try {
    run();
  } catch (_, trace) {
    return trace;
  }
  return null;
}

/// The argument decides whether anyone reads the trace.
void show(String wish) {
  try {
    dig(2);
  } catch (error, trace) {
    print(wish == 'trace' ? '$error\n$trace' : error);
  }
}

void main(List<String> args) {
  if (args.isNotEmpty) return show(args.first);
  try {
    dig(2);
  } catch (error, trace) {
    print('$error ${trace.toString().startsWith('#0 dig (traces.dart:')}');
  }

  final fault = Fault(3);
  print(fault.stackTrace);
  final first = caught(() => throw fault);
  final second = caught(() => throw fault);
  print(identical(fault.stackTrace, first));
  print(identical(first, second));

  // Each failed check throws an error of its own.
  final traces = <StackTrace?>[];
  for (var i = 1; i < 3; i++) {
    try {
      at([0], i);
    } on RangeError catch (error, trace) {
      print(identical(error.stackTrace, trace));
      traces.add(trace);
    }
  }
  print(identical(traces[0], traces[1]));

  StackTrace? inner;
  final outer = caught(() {
    try {
      try {
        dig(1);
      } catch (_, trace) {
        inner = trace;
        caught(() => dig(0));
        rethrow;
      }
    } finally {
      caught(() => dig(0));
    }
  });
  print(inner != null && identical(inner, outer));

  print(caught(() => throw Imitation()) != null);
  try {
    Error.throwWithStackTrace(Fault(4), StackTrace.fromString('given'));
  } on Fault catch (error, trace) {
    print('$error $trace ${error.stackTrace}');
  }
  print(StackTrace.current.toString() != '');
}
