part of '../../services.dart';

/// Where the key is that leads a thread of Windows to its isolate. The register
/// that holds that has other values inside functions of C.
const isolateKey = 'dartc.isolateKey';

const _heap = HeapSpace();

/// The services of an exhausted stack. Windows tells it as an exception, for
/// which it keeps a part of the stack. In a program with a [heap] the handler
/// also commits its work stack in parts, as they come into use.
List<LirFunction> windowsStackServices(
  String Function(Declaration) symbol, {
  required bool isolates,
  required bool heap,
  required bool arm64,
}) => [
  _watchWindowsStack(symbol, isolates: isolates),
  _onException(
    symbol,
    isolates ? _ExceptionContext(arm64: arm64) : null,
    heap: heap,
  ),
];

/// Where a `CONTEXT` has the stack pointer, the register that leads to an
/// isolate and the program counter.
final class const _ExceptionContext._(
  final int stackPointer,
  final int isolate,
  final int counter,

  /// How many bytes a call puts on the stack.
  final int returnBytes,
) {
  factory({required bool arm64}) => arm64
      // Sp, X28 and Pc.
      ? const ._(0x100, 0xe8, 0x108, 0)
      // Rsp, R15 and Rip.
      : const ._(0x98, 0xf0, 0xf8, 8);
}

/// Each thread keeps its part. The first one adds the handler for all.
LirFunction _watchWindowsStack(
  String Function(Declaration) symbol, {
  required bool isolates,
}) {
  final f = WordBuilder(watchStack), start = f.block();
  final bytes = start.add(StackSpace(8));
  start
    ..write(bytes, 0, start.number(signalStackBytes))
    ..call(_guarantee, [bytes]);
  final first = isolates ? f.block() : start;
  first.call(_addHandler, [
    first.number(1),
    first.add(DataAddress(symbol(stackExhausted))),
  ]);
  if (!isolates) {
    first.end = Return(first.number(0));
    return f.finish();
  }
  final every = f.block();
  final block = start.add(DataAddress(isolateState));
  start.end = Branch(
    start.read(block, isolateMailbox),
    every.edge(),
    first.edge(),
  );
  first
    ..write(first.add(DataAddress(isolateKey)), 0, first.call(_makeKey, []))
    ..end = Jump(every.edge());
  final key = every.read(every.add(DataAddress(isolateKey)), 0);
  every
    ..call(_setKey, [key, block])
    ..end = Return(every.number(0));
  return f.finish();
}

/// In a program with isolates, for which it has [context], only the first one takes the process with it.
/// Any other goes on at the start of its stack with the code that ends it.
LirFunction _onException(
  String Function(Declaration) symbol,
  _ExceptionContext? context, {
  required bool heap,
}) {
  const exhausted = 0xc00000fd;
  final f = WordBuilder(stackExhausted), b = f.block(1);
  final report = f.block()..cold = true, other = f.block();
  final pointers = b.parameters.single;
  final code = b.add(LoadWord(b.read(pointers, 0), .word32));
  b.end = Branch(
    b.add(EqualI64(code, b.number(exhausted))),
    report.edge(),
    other.edge(),
  );
  // Let the next handler see it.
  final unknown = heap ? f.block() : other;
  unknown.end = Return(unknown.number(0));
  if (heap) _commitWorkStack(f, other, unknown, b.read(pointers, 0), code);
  final text = report.add(DataAddress(stackExhaustedText));
  report.call(_writeFile, [
    report._standard(report.number(errorOutput)),
    report.offset(text, 8),
    report.read(text, 0),
    report.add(StackSpace(8)),
    report.number(0),
  ]);
  final exit = context == null ? report : f.block();
  if (context != null) {
    _leaveException(f, report, exit, pointers, symbol, context);
  }
  exit.end = Return(
    exit.call(_terminateProcess, [exit.number(_thisProcess), exit.number(1)]),
  );
  return f.finish();
}

/// Commits the part of a work stack that the [record] of an exception tells of
/// and lets the thread go on, or takes [unknown] if it is about anything else.
/// Windows counts what is committed, and nearly all of a work stack stays unused.
/// Threads that mark together can touch a part at once. The later ones find it
/// committed, and doing it again changes nothing.
void _commitWorkStack(
  WordBuilder f,
  WordBlock b,
  WordBlock unknown,
  ValueId record,
  ValueId code,
) {
  const accessViolation = 0xc0000005, part = 1 << 16;
  const committed = 0x1000, reserved = 0x2000;
  final find = f.block(), place = f.block(), commit = f.block();
  final failed = f.block()..cold = true, done = f.block();
  b.end = Branch(
    b.add(EqualI64(code, b.number(accessViolation))),
    find.edge(),
    unknown.edge(),
  );
  // The MEMORY_BASIC_INFORMATION of the address.
  const bytes = 48, allocation = 8, state = 32;
  final address = find.read(record, 40);
  final region = find.add(StackSpace(bytes));
  find.write(region, state, find.number(0));
  find.call(_virtualQuery, [address, region, find.number(bytes)]);
  final kind = find.add(LoadWord(region, .word32, state));
  find.end = Branch(
    find.add(AndI64(kind, find.number(committed | reserved))),
    place.edge(),
    unknown.edge(),
  );
  final inside = place.add(
    SubI64(
      place.offset(address, -_heap.workStart),
      place.read(region, allocation),
    ),
  );
  place.end = Branch(
    place.add(
      UnsignedLessI64(inside, place.number(_heap.workEnd - _heap.workStart)),
    ),
    commit.edge(),
    unknown.edge(),
  );
  final refused = commit.call(protectPages, [
    commit.add(AndI64(address, commit.number(-part))),
    commit.number(part),
    commit.number(3),
  ]);
  commit.end = Branch(refused, failed.edge(), done.edge());
  failed.end = Stop(failed.call(exhaustHeap, []));
  done.end = Return(done.number(_goesOn));
}

/// Lets the thread of an isolate go on elsewhere, or takes [exit].
void _leaveException(
  WordBuilder f,
  WordBlock report,
  WordBlock exit,
  ValueId pointers,
  String Function(Declaration) symbol,
  _ExceptionContext context,
) {
  final known = f.block(), leave = f.block();
  final key = report.read(report.add(DataAddress(isolateKey)), 0);
  final block = report.call(_readKey, [key]);
  report.end = Branch(block, known.edge(), exit.edge());
  known.end = Branch(
    known.read(block, isolateMailbox),
    leave.edge(),
    exit.edge(),
  );
  final registers = leave.read(pointers, 8);
  final target = leave.add(DataAddress(symbol(isolateExhausted)));
  leave
    // As after a call, for a stack that is aligned before each.
    ..write(
      registers,
      context.stackPointer,
      leave.offset(
        leave.read(block, isolateStackBase),
        -64 - context.returnBytes,
      ),
    )
    ..write(registers, context.isolate, block)
    ..write(registers, context.counter, target)
    ..end = Return(leave.number(_goesOn));
}

/// What a handler gives if the thread can go on.
const _goesOn = 0xffffffff;
