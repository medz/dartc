import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_isa/allocation.dart' show integerFrameBound;
import 'package:dartc_runtime/dartc_runtime.dart';

const _terminal = (library: 'libc', name: 'isatty');
const _write = (library: 'libc', name: 'write');
const _writev = (library: 'libc', name: 'writev');
const _copy = (library: 'libc', name: 'memcpy');
const _poll = (library: 'libc', name: 'poll');
const _errc = (library: 'libc', name: 'errc');

/// Bounds either generated console frame. The system calls cannot reenter Dart.
int consoleFrameBound() {
  final general = integerFrameBound(writeConsoleLine(null, linux: true));
  final short = integerFrameBound(_boundedLine(_pipeBuffer - 1, linux: true));
  return general > short ? general : short;
}

/// A short line fits in one contiguous write, even when it contains zeroes.
/// Longer lines borrow the string bytes for a vectored write without copying.
LirFunction writeConsoleLine(int? maximum, {required bool linux}) {
  // The bound comes from every reaching argument, in bytes after encoding.
  if (maximum != null && maximum < _pipeBuffer) {
    return _boundedLine(maximum, linux: linux);
  }
  final f = WordBuilder(consoleLine), start = f.block(1);
  final small = f.block(), prepare = f.block(1), done = f.block();
  final text = start.parameters.single;
  final length = start.add(LoadWord(text, .word)), data = start.offset(text, 8);
  final zero = start.number(0), one = start.number(1), two = start.number(2);
  final feed = start.number(10);
  // Both platforms guarantee atomic pipe writes of at least 512 bytes.
  const capacity = _pipeBuffer;
  start.end = Branch(
    start.add(SignedLessI64(length, start.number(capacity))),
    small.edge(),
    prepare.edge([zero]),
  );
  final buffer = small.add(StackSpace(capacity));
  small.add(CallDirect(_copy, [buffer, data, length]));
  small.add(StoreWord(small.add(AddI64(buffer, length)), feed, .byte));
  final size = small.add(AddI64(length, one));
  final bytes = small.add(CallDirect(_write, [one, buffer, size]));
  small.end = Branch(
    small.add(SubI64(bytes, size)),
    prepare.edge([bytes]),
    done.edge(),
  );

  final vectors = prepare.add(StackSpace(40));
  final lf = prepare.offset(vectors, 32);
  prepare.add(StoreWord(vectors, data, .word));
  prepare.add(StoreWord(prepare.offset(vectors, 8), length, .word));
  prepare.add(StoreWord(prepare.offset(vectors, 16), lf, .word));
  prepare.add(StoreWord(prepare.offset(vectors, 24), one, .word));
  prepare.add(StoreWord(lf, feed, .byte));
  final retry = f.block(2), progress = f.block(3);
  final skipped = prepare.parameters.single;
  prepare.end = Branch(
    skipped,
    progress.edge([vectors, two, skipped]),
    retry.edge([vectors, two]),
  );
  _drain(f, retry, progress, done, one, linux: linux);
  done.end = Return(zero);
  return f.finish();
}

/// Advances the iovecs past bytes already accepted.
void _drain(
  WordBuilder f,
  WordBlock retry,
  WordBlock progress,
  WordBlock done,
  ValueId one, {
  required bool linux,
}) {
  final stalled = f.block(), advance = f.block(3);
  final consume = f.block(), next = f.block(), partial = f.block();
  final [vec, count] = retry.parameters;
  final bytes = retry.add(CallDirect(_writev, [one, vec, count]));
  retry.end = Jump(progress.edge([vec, count, bytes]));
  final [head, n, completed] = progress.parameters;
  progress.end = Branch(
    progress.add(SignedLessI64(completed, one)),
    stalled.edge(),
    advance.edge([head, n, completed]),
  );
  _resumeWrite(
    f,
    stalled,
    completed,
    retry.edge([head, n]),
    done,
    linux: linux,
  );

  final [current, remaining, written] = advance.parameters;
  final length = advance.add(LoadWord(advance.offset(current, 8), .word));
  advance.end = Branch(
    advance.add(SignedLessI64(written, length)),
    partial.edge(),
    consume.edge(),
  );
  final rest = consume.offset(remaining, -1);
  consume.end = Branch(rest, next.edge(), done.edge());
  next.end = Jump(
    advance.edge([
      next.offset(current, 16),
      rest,
      next.add(SubI64(written, length)),
    ]),
  );
  final base = partial.add(LoadWord(current, .word));
  partial.add(StoreWord(current, partial.add(AddI64(base, written)), .word));
  partial.add(
    StoreWord(
      partial.offset(current, 8),
      partial.add(SubI64(length, written)),
      .word,
    ),
  );
  partial.end = Jump(retry.edge([current, remaining]));
}

const _pipeBuffer = 512;

/// A proved bound allows caller-owned bytes plus LF to fit in one small frame.
LirFunction _boundedLine(int maximum, {required bool linux}) {
  final f = WordBuilder(consoleLine);
  final start = f.block(1), copy = f.block(2), append = f.block();
  final text = start.parameters.single,
      length = start.add(LoadWord(text, .word));
  final first = start.offset(text, 8),
      buffer = start.add(StackSpace(maximum + 1));
  final end = start.add(AddI64(buffer, length));
  start.end = Branch(length, copy.edge([first, buffer]), append.edge());
  final [src, dst] = copy.parameters;
  copy.add(StoreWord(dst, copy.add(LoadWord(src, .byte)), .byte));
  final next = copy.offset(dst, 1);
  copy.end = Branch(
    copy.add(SubI64(next, end)),
    copy.edge([copy.offset(src, 1), next]),
    append.edge(),
  );
  append.add(StoreWord(end, append.number(10), .byte));
  return _sendLine(f, append, buffer, length, linux);
}

LirFunction writeDecimalLine({required bool linux, bool error = false}) {
  final f = WordBuilder(error ? errorNumber : decimalLine);
  final start = f.block(1);
  final buffer = start.add(StackSpace(maxDecimalBytes + 1));
  final end = start.offset(buffer, maxDecimalBytes);
  start.add(StoreWord(end, start.number(10), .byte));
  final ready = decimalDigits(f, start, start.parameters.single, end);
  final first = ready.parameters.single;
  return _sendLine(
    f,
    ready,
    first,
    ready.add(SubI64(end, first)),
    linux,
    descriptor: error ? 2 : 1,
  );
}

Map<Declaration, int> lineArities(bool linux) => {
  _terminal: 1,
  (library: 'libc', name: 'signal'): 2,
  _write: 3,
  _poll: 3,
  _errc: 3,
  (library: 'libc', name: linux ? '__errno_location' : '__error'): 0,
  (library: 'libc', name: 'perror'): 1,
  (library: 'libc', name: 'exit'): 1,
};

/// Builds identical lines backwards, without a second copy. Terminal
/// output still reaches the descriptor after each individual line.
void emitLineRun(
  WordBuilder f,
  WordBlock first,
  int count,
  Declaration producer,
  List<ValueId> arguments, {
  required bool linux,
}) {
  final line = f.block(3), append = f.block();
  final ready = f.block(1), more = f.block();
  final fresh = f.block(), flush = f.block(), exit = f.block();
  // Leave space in a 4 KiB frame for saved registers, arguments and pollfd.
  const limit = 4096 - 128;
  const size = 11;
  final capacity = count <= limit ~/ size ? count * size : limit;
  final buffer = first.add(StackSpace(capacity));
  final end = first.offset(buffer, capacity);
  final terminal = first.add(
    ZeroExtendI32(first.add(CallDirect(_terminal, [first.number(1)]))),
  );
  final fence = first.add(SelectI64(terminal, end, first.offset(buffer, size)));
  first.end = Jump(line.edge([first.number(count), end, first.number(0)]));

  final [remaining, at, width] = line.parameters;
  final value = line.add(CallDirect(producer, arguments));
  final error = f.block()..cold = true;
  line.end = Branch(
    line.add(SignedLessI64(value, line.number(0))),
    error.edge(),
    append.edge(),
  );
  error.end = Return(error.number(1));
  append.end = Branch(
    width,
    ready.edge([append.add(SubI64(at, width))]),
    fresh.edge(),
  );
  final next = fresh.offset(at, -1);
  fresh.add(StoreWord(next, fresh.number(10), .byte));
  final rendered = decimalDigits(f, fresh, value, next, narrow: true);
  rendered.end = Jump(ready.edge(rendered.parameters));
  final begin = ready.parameters.single;
  final left = ready.offset(remaining, -1);
  ready.end = Branch(left, more.edge(), flush.edge());
  more.end = Branch(
    more.add(UnsignedLessI64(begin, fence)),
    flush.edge(),
    line.edge([left, begin, width]),
  );
  final pitch = flush.add(SubI64(at, begin));
  final done = _sendBytes(
    f,
    flush,
    begin,
    flush.add(SubI64(end, begin)),
    linux,
    owner: true,
  );
  done.end = Branch(left, line.edge([left, end, pitch]), exit.edge());
  exit.end = Return(exit.number(0));
}

LirFunction _sendLine(
  WordBuilder f,
  WordBlock ready,
  ValueId buffer,
  ValueId length,
  bool linux, {
  int descriptor = 1,
}) {
  final done = _sendBytes(
    f,
    ready,
    buffer,
    ready.offset(length, 1),
    linux,
    descriptor: descriptor,
  );
  done.end = Return(done.number(0));
  return f.finish();
}

WordBlock _sendBytes(
  WordBuilder f,
  WordBlock ready,
  ValueId buffer,
  ValueId length,
  bool linux, {
  bool owner = false,
  int descriptor = 1,
}) {
  final send = f.block(2), incomplete = f.block(), stalled = f.block();
  final done = f.block();
  final one = ready.number(1);
  ready.end = Jump(send.edge([buffer, length]));
  final [at, left] = send.parameters;
  final fd = descriptor == 1 ? one : ready.number(descriptor);
  final wrote = send.add(CallDirect(_write, [fd, at, left]));
  final remainder = send.add(SubI64(left, wrote));
  send.end = Branch(remainder, incomplete.edge(), done.edge());
  incomplete.end = Branch(
    incomplete.add(SignedLessI64(wrote, one)),
    stalled.edge(),
    send.edge([incomplete.add(AddI64(at, wrote)), remainder]),
  );
  _resumeWrite(
    f,
    stalled,
    wrote,
    send.edge([at, left]),
    done,
    linux: linux,
    owner: owner,
    descriptor: descriptor,
  );
  return done;
}

/// Resumes the same remaining bytes after an interruption or when stdout
/// becomes writable. Linux lets the program outlive its stdout reader.
void _resumeWrite(
  WordBuilder f,
  WordBlock stalled,
  ValueId written,
  Edge retry,
  WordBlock done, {
  required bool linux,
  bool owner = false,
  int descriptor = 1,
}) {
  const eintr = 4, eio = 5, pollout = 4;
  final eagain = linux ? 11 : 35;
  final errno = (library: 'libc', name: linux ? '__errno_location' : '__error');
  final readError = f.block(), check = f.block(), wait = f.block();
  final fail = f.block(1);
  stalled.end = Branch(
    written,
    readError.edge(),
    fail.edge([stalled.number(eio)]),
  );
  final error = readError.add(
    LoadWord(readError.add(CallDirect(errno, [])), .word32),
  );
  readError.end = Branch(readError.offset(error, -eintr), check.edge(), retry);
  check.end = Branch(
    check.offset(error, -eagain),
    fail.edge([error]),
    wait.edge(),
  );

  // pollfd holds a 32-bit fd, 16-bit events and 16-bit revents.
  final fd = wait.add(StackSpace(8));
  wait.add(StoreWord(fd, wait.number(descriptor | (pollout << 32)), .word));
  final ready = wait.add(
    CallDirect(_poll, [fd, wait.number(1), wait.number(-1)]),
  );
  wait.end = Branch(
    wait.offset(wait.add(ZeroExtendI32(ready)), -1),
    readError.edge(),
    retry,
  );
  if (linux) {
    const epipe = 32;
    final report = f.block(), code = fail.parameters.single;
    fail.end = Branch(fail.offset(code, -epipe), report.edge(), done.edge());
    final address = report.add(CallDirect(errno, []));
    report.add(StoreWord(address, code, .word32));
    report.add(
      CallDirect((library: 'libc', name: 'perror'), [report.number(0)]),
    );
    report.end = owner
        ? Return(report.number(1))
        : Return(
            report.add(
              CallDirect((library: 'libc', name: 'exit'), [report.number(1)]),
            ),
          );
    return;
  }
  fail.end = Return(
    fail.add(
      CallDirect(_errc, [
        fail.number(1),
        fail.parameters.single,
        fail.number(0),
      ]),
    ),
  );
}
