part of '../dartc_driver.dart';

const _stackBase = (library: 'dartc:linux', name: 'mainStackBase');
const _mapsPath = 'dartc:linux.maps';
const _readMaps = (library: 'dartc:linux', name: 'readStackBase');
const _limit = (library: 'linux', name: 'prlimit64');
const _openMaps = (library: 'linux', name: 'openAt');
const _readMap = (library: 'linux', name: 'read');
const _closeMaps = (library: 'linux', name: 'close');
const _queryMap = (library: 'libc', name: 'ioctl');
const _fatal = (library: 'libc', name: 'abort');

/// Command entry only. A worker or C caller owns a different stack.
final linuxMainStack = _serviceSymbol(_stackBase);

/// The checked entry calls this before Dart and before any worker starts.
/// A bounded command has no such call, path, or dependency on procfs.
({List<LirFunction> bodies, Map<String, Uint8List> data}) linuxMainStackQuery(
  Target target,
) {
  final bodies = [_mainStack(), _readStack(target)];
  assert(() {
    const signatures = {
      _readMaps: 3,
      _limit: 4,
      _openMaps: 4,
      _readMap: 3,
      _closeMaps: 1,
      _queryMap: 3,
      _fatal: 0,
    };
    for (final fn in bodies) {
      verifyLir(fn, signatures);
    }
    return true;
  }());
  return (
    bodies: bodies,
    data: {_mapsPath: Uint8List.fromList('/proc/self/maps\x00'.codeUnits)},
  );
}

/// Query the first VMA covering or following frame - rlim_cur. When this
/// VMA contains the frame, the whole growth interval is free. A preceding
/// VMA or a kernel without PROCMAP_QUERY needs the ordered map instead.
LirFunction _mainStack() {
  const bytes = 104;
  const query = 0xc0000000 | (bytes << 16) | (0x66 << 8) | 17;
  const nextMapping = 0x10, closeOnExec = 0x80000, stackLimit = 3;
  final f = WordBuilder(_stackBase);
  final entry = f.block(), open = f.block(), error = f.block();
  final lookup = f.block(), check = f.block(), fallback = f.block();
  final close = f.block(1), fail = f.block()..cold = true;
  // prlimit64 and the query use this buffer at different times.
  final buffer = entry.add(StackSpace(bytes)), zero = entry.number(0);
  final status = entry.add(
    CallDirect(_limit, [zero, entry.number(stackLimit), zero, buffer]),
  );
  entry.end = Branch(status, fail.edge(), open.edge());
  final fd = open.add(
    CallDirect(_openMaps, [
      open.number(-100),
      open.add(DataAddress(_mapsPath)),
      open.number(closeOnExec),
      zero,
    ]),
  );
  open.end = Branch(
    open.add(SignedLessI64(fd, zero)),
    error.edge(),
    lookup.edge(),
  );
  error.end = Branch(error.offset(fd, 4), fail.edge(), open.edge());

  final size = lookup.add(LoadWord(buffer, .word));
  final from = _below(lookup, buffer, size);
  lookup.add(StoreWord(buffer, lookup.number(bytes), .word));
  lookup.add(StoreWord(buffer, lookup.number(nextMapping), .word, 8));
  lookup.add(StoreWord(buffer, from, .word, 16));
  for (final offset in [80, 88, 96]) {
    lookup.add(StoreWord(buffer, zero, .word, offset));
  }
  final result = lookup.add(
    CallDirect(_queryMap, [fd, lookup.number(query), buffer]),
  );
  lookup.end = Branch(result, fallback.edge(), check.edge());
  final low = check.add(LoadWord(buffer, .word, 24));
  final high = check.add(LoadWord(buffer, .word, 32));
  final page = check.add(LoadWord(buffer, .word, 48));
  final whole = check.add(
    MulI64(check.add(UnsignedDivideI64(size, page)), page),
  );
  final base = _below(check, high, whole);
  final outside = check.add(
    OrI64(
      check.add(UnsignedLessI64(buffer, low)),
      check.add(UnsignedLessI64(low, base)),
    ),
  );
  final usable = check.add(
    SelectI64(outside, zero, check.add(UnsignedLessI64(buffer, high))),
  );
  check.end = Branch(usable, close.edge([base]), fallback.edge());
  final limit = fallback.add(CallDirect(_readMaps, [fd, buffer, size]));
  fallback.end = Jump(close.edge([limit]));
  close.add(CallDirect(_closeMaps, [fd]));
  close.end = Return(close.parameters.single);
  fail.end = Return(fail.add(CallDirect(_fatal, [])));
  return f.finish();
}

/// An unlimited or very large soft limit cannot wrap into a high address.
ValueId _below(WordBlock b, ValueId top, ValueId bytes) => b.add(
  SelectI64(
    b.add(UnsignedLessI64(bytes, top)),
    b.add(SubI64(top, bytes)),
    b.number(0),
  ),
);

/// Older kernels expose the same ordered intervals as hexadecimal pairs.
/// Carry the unfinished pair and previous end across short reads. The
/// absence of page size information here can only shrink the allowance,
/// by rounding the soft limit down to the largest target page size.
LirFunction _readStack(Target target) {
  final f = WordBuilder(_readMaps);
  final entry = f.block(3), read = f.block(3), error = f.block();
  final scan = f.block(5), found = f.block(3), done = f.block();
  final fail = f.block()..cold = true;
  final [fd, frame, size] = entry.parameters;
  const bytes = 1024;
  final buffer = entry.add(StackSpace(bytes)), zero = entry.number(0);
  entry.end = Jump(read.edge([zero, zero, zero]));
  final n = read.add(CallDirect(_readMap, [fd, buffer, read.number(bytes)]));
  read.end = Branch(
    read.add(SignedLessI64(zero, n)),
    scan.edge([buffer, read.add(AddI64(buffer, n)), ...read.parameters]),
    error.edge(),
  );
  error.end = Branch(
    error.offset(n, 4),
    fail.edge(),
    read.edge(read.parameters),
  );
  _intervals(f, scan, frame, found, read);
  final [previous, low, high] = found.parameters;
  found.end = Branch(
    found.add(UnsignedLessI64(frame, low)),
    fail.edge(),
    done.edge(),
  );
  final page = target.architecture == .arm64 ? 65536 : 4096;
  final base = _below(done, high, done.add(AndI64(size, done.number(-page))));
  done.end = Return(
    done.add(
      SelectI64(done.add(UnsignedLessI64(base, previous)), previous, base),
    ),
  );
  fail.end = Return(fail.add(CallDirect(_fatal, [])));
  return f.finish();
}

void _intervals(
  WordBuilder f,
  WordBlock scan,
  ValueId frame,
  WordBlock found,
  WordBlock read,
) {
  final field = f.block(), parse = f.block(), dash = f.block();
  final range = f.block(), digit = f.block(), next = f.block(3);
  final [at, end, previous, low, value] = scan.parameters;
  final byte = scan.add(LoadWord(at, .byte));
  final zero = scan.number(0), ignore = scan.number(-1);
  // Only the address field is meaningful. Path names can contain dashes,
  // spaces, digits and arbitrary non-ASCII bytes.
  scan.end = Branch(
    scan.offset(byte, -10),
    field.edge(),
    next.edge([previous, zero, zero]),
  );
  field.end = Branch(
    field.offset(low, 1),
    parse.edge(),
    next.edge([previous, ignore, zero]),
  );
  parse.end = Branch(parse.offset(byte, -32), dash.edge(), range.edge());
  dash.end = Branch(
    dash.offset(byte, -45),
    digit.edge(),
    next.edge([previous, value, zero]),
  );
  range.end = Branch(
    range.add(UnsignedLessI64(frame, value)),
    found.edge([previous, low, value]),
    next.edge([value, ignore, zero]),
  );
  final numeric = digit.add(UnsignedLessI64(byte, digit.number(58)));
  final base = digit.add(
    SelectI64(numeric, digit.number(48), digit.number(87)),
  );
  final hex = digit.add(SubI64(byte, base));
  final shifted = digit.add(ShiftLeftI64(value, digit.number(4)));
  final parsed = digit.add(OrI64(shifted, hex));
  digit.end = Jump(next.edge([previous, low, parsed]));
  final after = next.offset(at, 1);
  next.end = Branch(
    next.add(SubI64(end, after)),
    scan.edge([after, end, ...next.parameters]),
    read.edge(next.parameters),
  );
}
