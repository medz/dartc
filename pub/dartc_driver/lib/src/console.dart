import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

part 'console_windows.dart';

const _terminal = Declaration(library: 'libc', name: 'isatty');
const _write = Declaration(library: 'libc', name: 'write');
const _writev = Declaration(library: 'libc', name: 'writev');
const _copy = Declaration(library: 'libc', name: 'memcpy');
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
  final bytes = retry.add(CallDirect(_writev, [one, vec, count]));
  retry.end = Jump(progress.edge([vec, count, bytes]));
  final [head, n, completed] = progress.parameters;
  progress.end = Branch(
    progress.add(SignedLessI64(completed, one)),
    stalled.edge(),
    advance.edge([head, n, completed]),
  );
  _resumeWrite(f, stalled, completed, retry.edge([head, n]), done, host: host);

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
  return _sendLine(f, ready, first, ready.add(SubI64(end, first)), host);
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
  b.add(StoreWord(action, b.number(ignore), .word));
  for (final at in [8, 16, 24]) {
    b.add(StoreWord(action, zero, .word, at));
  }
  b.add(CallDirect(_sigaction, [b.number(sigpipe), action, zero, b.number(8)]));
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
      ? first.add(
          EqualI64(
            first.add(CallDirect(_ioctl, [fd, first.number(0x5401), buffer])),
            first.number(0),
          ),
        )
      : first.add(ZeroExtendI32(first.add(CallDirect(_terminal, [fd]))));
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
  final next = fresh.offset(at, -_feedBytes(host));
  _endLine(fresh, next, host);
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
    host,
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
  ready.end = Jump(send.edge([buffer, length]));
  final [at, left] = send.parameters;
  final fd = descriptor == 1 ? one : send.number(descriptor);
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
    final error = stalled.add(SubI64(stalled.number(0), written));
    final code = SelectI64(written, error, stalled.number(writeFault));
    stalled.end = Jump(fail.edge([stalled.add(code)]));
  } else {
    _awaitOutput(f, stalled, written, retry, fail, descriptor, host == .linux);
  }
  if (diagnostic) {
    fail.end = Jump(done.edge());
    return;
  }
  if (host.hasOwnServices) {
    const epipe = 32;
    final closed = host == .windows ? windowsBrokenPipe : epipe;
    final report = f.block(), code = fail.parameters.single;
    fail.end = Branch(fail.offset(code, -closed), report.edge(), done.edge());
    _reportError(f, report, code, owner, host);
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
  Edge errorOf(ValueId value) => readError.edge([if (linux) value]);
  stalled.end = Branch(
    written,
    errorOf(written),
    fail.edge([stalled.number(eio)]),
  );
  // Linux returns -errno in the result register. There is no TLS to query.
  final error = linux
      ? readError.add(SubI64(readError.number(0), readError.parameters.single))
      : readError.add(LoadWord(readError.add(CallDirect(_errno, [])), .word32));
  readError.end = Branch(readError.offset(error, -eintr), check.edge(), retry);
  check.end = Branch(
    check.offset(error, -eagain),
    fail.edge([error]),
    wait.edge(),
  );

  // pollfd holds a 32-bit fd, 16-bit events and 16-bit revents.
  final fd = wait.add(StackSpace(8));
  wait.add(StoreWord(fd, wait.number(descriptor | (pollout << 32)), .word));
  final ready = linux
      ? wait.add(
          CallDirect(_waitForFd, [
            fd,
            wait.number(1),
            wait.number(0),
            wait.number(0),
            wait.number(8),
          ]),
        )
      : wait.add(CallDirect(_poll, [fd, wait.number(1), wait.number(-1)]));
  wait.end = Branch(
    linux
        ? wait.add(SignedLessI64(ready, wait.number(0)))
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
  report.add(StoreWord(end, report.number(10), .byte));
  final ready = decimalDigits(f, report, code, end, narrow: true);
  final start = ready.offset(ready.parameters.single, -8);
  // "error = " or "errno = "
  final name = host == .windows ? 0x203d20726f727265 : 0x203d206f6e727265;
  ready.add(StoreWord(start, ready.number(name), .word));
  final length = ready.offset(ready.add(SubI64(end, start)), 1);
  ready.add(CallDirect(writeDiagnostic, [start, length]));
  final status = ready.number(1);
  ready.end = Return(
    owner ? status : ready.add(CallDirect(terminateCommand, [status])),
  );
}
