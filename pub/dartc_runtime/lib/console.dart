import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';

import 'dartc_runtime.dart';

part 'src/console_windows.dart';

const _terminal = Declaration(library: 'libc', name: 'isatty');
const _write = Declaration(library: 'libc', name: 'write');
const _writev = Declaration(library: 'libc', name: 'writev');
const _poll = Declaration(library: 'libc', name: 'poll');
const _errc = Declaration(library: 'libc', name: 'errc');
const _errno = Declaration(library: 'libc', name: '__error');
const _ioctl = Declaration(library: 'libc', name: 'ioctl');
const _waitForFd = Declaration(library: 'libc', name: 'ppoll');
const _sigaction = Declaration(library: 'libc', name: 'rt_sigaction');

/// A short line fits in one contiguous write, even when it contains zeroes.
/// Longer lines borrow the string bytes for a vectored write without copying.
LirFunction writeConsoleLine(int? maximum, {required Host host}) {
  if (host == .windows) return _writeWindowsLine();
  // The bound comes from every reaching argument, in bytes after encoding.
  if (maximum != null && maximum < _pipeBuffer) {
    return _boundedLine(maximum, host: host);
  }
  final f = WordBuilder(consoleLine), start = f.block(1);
  final small = f.block(), prepare = f.block(1), done = f.block();
  final text = start.parameters.single;
  final length = start.read(text, 0), data = start.offset(text, 8);
  final zero = start.number(0), one = start.number(1), two = start.number(2);
  final feed = start.number(10);
  // Both platforms guarantee atomic pipe writes of at least 512 bytes.
  const capacity = _pipeBuffer;
  start.fork(
    start.less(length, start.number(capacity)),
    small.edge(),
    prepare.edge([zero]),
  );
  final buffer = small.add(StackSpace(capacity));
  small.call(moveBytes, [buffer, data, length]);
  small.store(small.sum(buffer, length), feed, .byte);
  final size = small.sum(length, one);
  final bytes = small.call(_write, [one, buffer, size]);
  small.fork(small.minus(bytes, size), prepare.edge([bytes]), done.edge());

  final vectors = prepare.add(StackSpace(40));
  final lf = prepare.offset(vectors, 32);
  prepare.write(vectors, 0, data);
  prepare.write(prepare.offset(vectors, 8), 0, length);
  prepare.write(prepare.offset(vectors, 16), 0, lf);
  prepare.write(prepare.offset(vectors, 24), 0, one);
  prepare.store(lf, feed, .byte);
  final retry = f.block(2), progress = f.block(3);
  final skipped = prepare.parameters.single;
  prepare.fork(
    skipped,
    progress.edge([vectors, two, skipped]),
    retry.edge([vectors, two]),
  );
  _drain(f, retry, progress, done, one, host: host);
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
  required Host host,
}) {
  final stalled = f.block(), advance = f.block(3);
  final consume = f.block(), next = f.block(), partial = f.block();
  final [vec, count] = retry.parameters;
  final bytes = retry.call(_writev, [one, vec, count]);
  retry.jump(progress, [vec, count, bytes]);
  final [head, n, completed] = progress.parameters;
  progress.fork(
    progress.less(completed, one),
    stalled.edge(),
    advance.edge([head, n, completed]),
  );
  _resumeWrite(f, stalled, completed, retry.edge([head, n]), done, host: host);

  final [current, remaining, written] = advance.parameters;
  final length = advance.read(advance.offset(current, 8), 0);
  advance.branch(advance.less(written, length), partial, consume);
  final rest = consume.offset(remaining, -1);
  consume.branch(rest, next, done);
  next.jump(advance, [
    next.offset(current, 16),
    rest,
    next.minus(written, length),
  ]);
  final base = partial.read(current, 0);
  partial.write(current, 0, partial.sum(base, written));
  partial.write(partial.offset(current, 8), 0, partial.minus(length, written));
  partial.jump(retry, [current, remaining]);
}

const _pipeBuffer = 512;

/// How many bytes end a line.
int _feedBytes(Host host) => host == .windows ? 2 : 1;

void _endLine(WordBlock b, ValueId at, Host host) {
  const windowsFeed = 0x0a0d;
  b.add(
    host == .windows
        ? StoreWord(at, b.number(windowsFeed), .half)
        : StoreWord(at, b.number(10), .byte),
  );
}

/// A proved bound allows caller-owned bytes plus LF to fit in one small frame.
LirFunction _boundedLine(int maximum, {required Host host}) {
  final f = WordBuilder(consoleLine);
  final start = f.block(1), copy = f.block(2), append = f.block();
  final text = start.parameters.single, length = start.read(text, 0);
  final first = start.offset(text, 8),
      buffer = start.add(StackSpace(maximum + 1));
  final end = start.sum(buffer, length);
  start.fork(length, copy.edge([first, buffer]), append.edge());
  final [src, dst] = copy.parameters;
  copy.store(dst, copy.load(src, .byte), .byte);
  final next = copy.offset(dst, 1);
  copy.fork(
    copy.minus(next, end),
    copy.edge([copy.offset(src, 1), next]),
    append.edge(),
  );
  append.store(end, append.number(10), .byte);
  return _sendLine(f, append, buffer, length, host);
}

LirFunction writeDecimalLine({required Host host}) {
  final f = WordBuilder(decimalLine);
  final start = f.block(1);
  final buffer = start.add(StackSpace(maxDecimalBytes + _feedBytes(host)));
  final end = start.offset(buffer, maxDecimalBytes);
  _endLine(start, end, host);
  final ready = decimalDigits(f, start, start.parameters.single, end);
  final first = ready.parameters.single;
  return _sendLine(f, ready, first, ready.minus(end, first), host);
}

Map<Declaration, int> lineArities(Host host) => {
  _write: 3,
  if (host == .linux) ...{
    _ioctl: 3,
    _sigaction: 4,
    _waitForFd: 5,
    writeDiagnostic: 2,
  } else ...{
    _terminal: 1,
    _poll: 3,
    _errc: 3,
    _errno: 0,
  },
};

/// Linux rt_sigaction takes a kernel sigset of eight bytes. SIG_IGN needs
/// neither a restorer nor a user signal frame.
void ignorePipe(WordBlock b) {
  const sigpipe = 13, ignore = 1;
  final action = b.add(StackSpace(32)), zero = b.number(0);
  b.write(action, 0, b.number(ignore));
  for (final at in [8, 16, 24]) {
    b.write(action, at, zero);
  }
  b.call(_sigaction, [b.number(sigpipe), action, zero, b.number(8)]);
}

/// Builds identical lines backwards, without a second copy. Terminal
/// output still reaches the descriptor after each individual line.
void emitLineRun(
  WordBuilder f,
  WordBlock first,
  int count,
  Declaration producer,
  List<ValueId> arguments, {
  required Host host,
}) {
  final line = f.block(3), append = f.block();
  final ready = f.block(1), more = f.block();
  final fresh = f.block(), flush = f.block(), exit = f.block();
  // Leave space in a 4 KiB frame for saved registers, arguments and pollfd.
  const limit = 4096 - 128;
  final size = 10 + _feedBytes(host);
  final capacity = count <= limit ~/ size ? count * size : limit;
  // TCGETS can use the start of the as yet empty line buffer for termios.
  final buffer = first.add(
    StackSpace(host == .linux && capacity < 64 ? 64 : capacity),
  );
  final end = first.offset(buffer, capacity);
  final fd = first.number(1);
  final terminal = host == .linux
      ? first.equal(
          first.call(_ioctl, [fd, first.number(0x5401), buffer]),
          first.number(0),
        )
      : first.add(ZeroExtendI32(first.call(_terminal, [fd])));
  final fence = first.choose(terminal, end, first.offset(buffer, size));
  first.jump(line, [first.number(count), end, first.number(0)]);

  final [remaining, at, width] = line.parameters;
  final value = line.call(producer, arguments);
  final error = f.block()..cold = true;
  line.branch(line.less(value, line.number(0)), error, append);
  error.end = Return(error.number(1));
  append.fork(width, ready.edge([append.minus(at, width)]), fresh.edge());
  final next = fresh.offset(at, -_feedBytes(host));
  _endLine(fresh, next, host);
  final rendered = decimalDigits(f, fresh, value, next, narrow: true);
  rendered.jump(ready, rendered.parameters);
  final begin = ready.parameters.single;
  final left = ready.offset(remaining, -1);
  ready.branch(left, more, flush);
  more.fork(
    more.below(begin, fence),
    flush.edge(),
    line.edge([left, begin, width]),
  );
  final pitch = flush.minus(at, begin);
  final done = _sendBytes(
    f,
    flush,
    begin,
    flush.minus(end, begin),
    host,
    owner: true,
  );
  done.fork(left, line.edge([left, end, pitch]), exit.edge());
  exit.end = Return(exit.number(0));
}

LirFunction _sendLine(
  WordBuilder f,
  WordBlock ready,
  ValueId buffer,
  ValueId length,
  Host host,
) {
  final done = _sendBytes(
    f,
    ready,
    buffer,
    ready.offset(length, _feedBytes(host)),
    host,
  );
  done.end = Return(done.number(0));
  return f.finish();
}

WordBlock _sendBytes(
  WordBuilder f,
  WordBlock ready,
  ValueId buffer,
  ValueId length,
  Host host, {
  bool owner = false,
  bool diagnostic = false,
  int descriptor = 1,
}) {
  final send = f.block(2), incomplete = f.block(), stalled = f.block();
  final done = f.block();
  final one = ready.number(1);
  ready.jump(send, [buffer, length]);
  final [at, left] = send.parameters;
  final fd = descriptor == 1 ? one : send.number(descriptor);
  final wrote = send.call(_write, [fd, at, left]);
  final remainder = send.minus(left, wrote);
  send.branch(remainder, incomplete, done);
  incomplete.fork(
    incomplete.less(wrote, one),
    stalled.edge(),
    send.edge([incomplete.sum(at, wrote), remainder]),
  );
  _resumeWrite(
    f,
    stalled,
    wrote,
    send.edge([at, left]),
    done,
    host: host,
    owner: owner,
    diagnostic: diagnostic,
    descriptor: descriptor,
  );
  return done;
}

LirFunction diagnosticWriter(Host host) {
  final f = WordBuilder(writeDiagnostic);
  final begin = f.block(2);
  final [buffer, length] = begin.parameters;
  final done = _sendBytes(
    f,
    begin,
    buffer,
    length,
    host,
    descriptor: 2,
    diagnostic: true,
  );
  done.end = Return(done.number(0));
  return f.finish();
}

/// Resumes the same remaining bytes after an interruption or when stdout
/// becomes writable. Only a program of macOS dies with its stdout reader.
void _resumeWrite(
  WordBuilder f,
  WordBlock stalled,
  ValueId written,
  Edge retry,
  WordBlock done, {
  required Host host,
  bool owner = false,
  bool diagnostic = false,
  int descriptor = 1,
}) {
  final fail = f.block(1);
  if (host == .windows) {
    // Its writes wait, and succeed or fail as a whole.
    const writeFault = 29;
    final error = stalled.minus(stalled.number(0), written);
    final code = SelectI64(written, error, stalled.number(writeFault));
    stalled.jump(fail, [stalled.add(code)]);
  } else {
    _awaitOutput(f, stalled, written, retry, fail, descriptor, host == .linux);
  }
  if (diagnostic) {
    fail.jump(done);
    return;
  }
  if (host.hasOwnServices) {
    const epipe = 32;
    final closed = host == .windows ? windowsBrokenPipe : epipe;
    final report = f.block(), code = fail.parameters.single;
    fail.branch(fail.offset(code, -closed), report, done);
    _reportError(f, report, code, owner, host);
    return;
  }
  fail.end = Return(
    fail.call(_errc, [fail.number(1), fail.parameters.single, fail.number(0)]),
  );
}

void _awaitOutput(
  WordBuilder f,
  WordBlock stalled,
  ValueId written,
  Edge retry,
  WordBlock fail,
  int descriptor,
  bool linux,
) {
  const eintr = 4, eio = 5, pollout = 4;
  final eagain = linux ? 11 : 35;
  final readError = f.block(linux ? 1 : 0), check = f.block(), wait = f.block();
  // Few programs meet a full pipe, and then the system takes the time.
  wait.cold = true;
  Edge errorOf(ValueId value) => readError.edge([if (linux) value]);
  stalled.fork(written, errorOf(written), fail.edge([stalled.number(eio)]));
  // Linux returns -errno in the result register. There is no TLS to query.
  final error = linux
      ? readError.minus(readError.number(0), readError.parameters.single)
      : readError.load(readError.call(_errno, []), .word32);
  readError.fork(readError.offset(error, -eintr), check.edge(), retry);
  check.fork(check.offset(error, -eagain), fail.edge([error]), wait.edge());

  // pollfd holds a 32-bit fd, 16-bit events and 16-bit revents.
  final fd = wait.add(StackSpace(8));
  wait.write(fd, 0, wait.number(descriptor | (pollout << 32)));
  final ready = linux
      ? wait.call(_waitForFd, [
          fd,
          wait.number(1),
          wait.number(0),
          wait.number(0),
          wait.number(8),
        ])
      : wait.call(_poll, [fd, wait.number(1), wait.number(-1)]);
  wait.fork(
    linux
        ? wait.less(ready, wait.number(0))
        : wait.offset(wait.add(ZeroExtendI32(ready)), -1),
    errorOf(ready),
    retry,
  );
}

/// Preserve the precise kernel error, even in a process without a locale.
void _reportError(
  WordBuilder f,
  WordBlock report,
  ValueId code,
  bool owner,
  Host host,
) {
  // Linux errors are in 1..4095. Allow eight prefix bytes, digits and LF.
  final end = report.offset(report.add(StackSpace(16)), 15);
  report.store(end, report.number(10), .byte);
  final ready = decimalDigits(f, report, code, end, narrow: true);
  final start = ready.offset(ready.parameters.single, -8);
  // "error = " or "errno = "
  final name = host == .windows ? 0x203d20726f727265 : 0x203d206f6e727265;
  ready.write(start, 0, ready.number(name));
  final length = ready.offset(ready.minus(end, start), 1);
  ready.call(writeDiagnostic, [start, length]);
  final status = ready.number(1);
  ready.end = Return(owner ? status : ready.call(terminateCommand, [status]));
}
