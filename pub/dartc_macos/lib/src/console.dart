import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

const _write = (library: 'libSystem', name: 'write');
const _writev = (library: 'libSystem', name: 'writev');
const _copy = (library: 'libSystem', name: 'memcpy');
const _errno = (library: 'libSystem', name: '__error');

/// A short line fits in one contiguous write, even when it contains zeroes.
/// Longer lines borrow the string bytes for a vectored write without copying.
LirFunction writeConsoleLine(int? maximum) {
  // The bound comes from every reaching argument, in bytes after encoding.
  if (maximum != null && maximum < _pipeBuffer) return _boundedLine(maximum);
  final f = WordBuilder(consoleLine), start = f.block(1);
  final small = f.block(), prepare = f.block(1), done = f.block();
  final text = start.parameters.single;
  final length = start.add(LoadWord(text, .word)), data = start.offset(text, 8);
  final zero = start.number(0), one = start.number(1), two = start.number(2);
  final feed = start.number(10);
  // Darwin guarantees atomic pipe writes through PIPE_BUF (512 bytes).
  const capacity = _pipeBuffer;
  start.end = Branch(
    start.add(SignedLessI64(length, start.number(capacity))),
    small.edge(),
    prepare.edge([zero]),
  );
  final buffer = small.add(StackSpace(capacity));
  small.add(CallI64(_copy, [buffer, data, length]));
  small.add(StoreWord(small.add(AddI64(buffer, length)), feed, .byte));
  final size = small.add(AddI64(length, one));
  final bytes = small.add(CallI64(_write, [one, buffer, size]));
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
  _drain(f, retry, progress, done, zero, one);
  done.end = Return(zero);
  return f.finish();
}

/// Advances the iovecs past bytes already accepted. EINTR retries the same
/// remaining bytes. Darwin's write and writev return -1 before setting errno.
void _drain(
  WordBuilder f,
  WordBlock retry,
  WordBlock progress,
  WordBlock done,
  int zero,
  int one,
) {
  final failed = f.block(), nonnegative = f.block(), advance = f.block(3);
  final consume = f.block(), next = f.block(), partial = f.block();
  final [vec, count] = retry.parameters;
  final bytes = retry.add(CallI64(_writev, [one, vec, count]));
  retry.end = Jump(progress.edge([vec, count, bytes]));
  final [head, n, completed] = progress.parameters;
  progress.end = Branch(
    progress.add(SignedLessI64(completed, zero)),
    failed.edge(),
    nonnegative.edge(),
  );
  final error = failed.add(LoadWord(failed.add(CallI64(_errno, [])), .word32));
  // Darwin EINTR is 4.
  failed.end = Branch(
    failed.add(IsZeroI64(failed.offset(error, -4))),
    retry.edge([head, n]),
    done.edge(),
  );
  nonnegative.end = Branch(
    completed,
    advance.edge([head, n, completed]),
    done.edge(),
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
LirFunction _boundedLine(int maximum) {
  final f = WordBuilder(consoleLine);
  final start = f.block(1), copy = f.block(2), append = f.block();
  final send = f.block(2), incomplete = f.block(), failed = f.block();
  final progress = f.block(), done = f.block();
  final text = start.parameters.single,
      length = start.add(LoadWord(text, .word));
  final first = start.offset(text, 8),
      buffer = start.add(StackSpace(maximum + 1));
  final end = start.add(AddI64(buffer, length));
  final zero = start.number(0), one = start.number(1);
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
  append.end = Jump(send.edge([buffer, append.add(AddI64(length, one))]));
  final [at, left] = send.parameters;
  final wrote = send.add(CallI64(_write, [one, at, left]));
  final remainder = send.add(SubI64(left, wrote));
  send.end = Branch(remainder, incomplete.edge(), done.edge());
  incomplete.end = Branch(
    incomplete.add(SignedLessI64(wrote, zero)),
    failed.edge(),
    progress.edge(),
  );
  final error = failed.add(LoadWord(failed.add(CallI64(_errno, [])), .word32));
  failed.end = Branch(
    failed.add(IsZeroI64(failed.offset(error, -4))),
    send.edge([at, left]),
    done.edge(),
  );
  progress.end = Branch(
    wrote,
    send.edge([progress.add(AddI64(at, wrote)), remainder]),
    done.edge(),
  );
  done.end = Return(zero);
  return f.finish();
}
