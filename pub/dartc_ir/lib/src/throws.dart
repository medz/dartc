part of '../ssa.dart';

/// Throws a general value to the nearest handler among the callers.
const throwObject = Declaration(library: 'dartc:runtime', name: 'throwObject');

/// [throwObject] from a frame that has only its record and no handler for this
/// throw. The search starts at the caller of that frame.
const throwOutward = Declaration(
  library: 'dartc:runtime',
  name: 'throwOutward',
);

/// The value of the last throw, until its handler has read it. Nothing can
/// allocate in between.
const caughtObject = 'dartc.caughtObject';

/// The table that tells how a throw leaves a frame. The length of the code comes
/// first.
const unwindEntries = 'dartc.unwindEntries';

/// How the code after a call names the handler of what the call throws: an
/// instruction without effect that nothing else emits. The first eight bytes
/// there have its `bits` under `mask`. Shifted by `left` and back by `right`
/// they lead from the place `after` the return address to the handler.
typedef CatchMark = ({int mask, int bits, int left, int right, int after});

/// Reports a general value that nothing catches and ends the program. The
/// front end supplies its body.
const uncaughtObject = Declaration(
  library: 'dartc:runtime',
  name: 'uncaughtObject',
);

/// The services that a call never returns from.
final endings = {commandError, throwObject, uncaughtObject};

/// The library of the functions that throw for others and record the trace of
/// that.
const tracedThrows = 'dartc:traced throws';

/// What a call that never returns needs of the frame of its caller: nothing,
/// a frame since a stack trace shows the place, or that it is left before, so
/// that a throw starts at the caller of this function.
enum StopFrame() {
  any,
  kept,
  left,
}

/// What a throw does for the stack trace: [recordTrace] takes the object and a
/// given trace or null, and gives the trace of the throw. [keepTrace] leaves
/// one for the handler, which takes it with [keptTrace]. The front end
/// supplies their bodies.
const recordTrace = Declaration(library: 'dartc:runtime', name: 'recordTrace');
const keepTrace = Declaration(library: 'dartc:runtime', name: 'keepTrace');
const keptTrace = Declaration(library: 'dartc:runtime', name: 'keptTrace');
final traceServices = {recordTrace, keepTrace, keptTrace};

/// The functions of the program by address, with their names.
const functionNames = 'dartc.functionNames';
