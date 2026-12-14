part of '../dartc_driver.dart';

const _stackBase = (library: 'dartc:linux', name: 'mainStackBase');
const _mapsPath = 'dartc:linux.maps';

/// Command entry only. A worker or C caller owns a different stack.
final linuxMainStack = _serviceSymbol(_stackBase);

/// Find the lowest address allowed to the initial thread. Linux grows
/// the mapping down to the stack resource limit. Query the first mapping
/// at or above a conservative lower bound. If it contains our frame,
/// no intervening mapping can shorten the range. Otherwise use pthreads.
({LirFunction body, Map<String, Uint8List> data}) linuxMainStackQuery() {
  const queryBytes = 104;
  const query = 0xc0000000 | (queryBytes << 16) | (0x66 << 8) | 17;
  const nextMapping = 0x10, closeOnExec = 0x80000, stackLimit = 3;
  final f = WordBuilder(_stackBase);
  final entry = f.block(), range = f.block(), open = f.block();
  final lookup = f.block(), check = f.block(), answer = f.block();
  final thread = f.block();
  // rlimit, procmap_query and pthread_attr_t never overlap in time.
  final buffer = entry.add(StackSpace(queryBytes));
  final limit = _linuxCall(entry, 'getrlimit', [
    entry.number(stackLimit),
    buffer,
  ]);
  entry.end = Branch(
    entry.add(ZeroExtendI32(limit)),
    thread.edge(),
    range.edge(),
  );
  final size = range.add(LoadWord(buffer, .word));
  final from = range.add(SubI64(buffer, size));
  final invalid = range.add(
    OrI64(
      range.add(SignedLessI64(size, range.number(1))),
      range.add(SignedLessI64(from, range.number(0))),
    ),
  );
  range.end = Branch(invalid, thread.edge(), open.edge());

  final path = open.add(DataAddress(_mapsPath));
  final fd = open.add(
    SignExtendI32(
      _linuxCall(open, 'open', [
        path,
        open.number(closeOnExec),
      ], variadic: true),
    ),
  );
  open.end = Branch(
    open.add(SignedLessI64(fd, open.number(0))),
    thread.edge(),
    lookup.edge(),
  );

  // Linux UAPI linux/fs.h. No VMA name or build ID is requested.
  final zero = lookup.number(0);
  lookup.add(StoreWord(buffer, lookup.number(queryBytes), .word));
  lookup.add(StoreWord(buffer, lookup.number(nextMapping), .word, 8));
  lookup.add(StoreWord(buffer, from, .word, 16));
  for (final offset in [80, 88, 96]) {
    lookup.add(StoreWord(buffer, zero, .word, offset));
  }
  final result = _linuxCall(lookup, 'ioctl', [
    fd,
    lookup.number(query),
    buffer,
  ], variadic: true);
  _linuxCall(lookup, 'close', [fd]);
  lookup.end = Branch(
    lookup.add(ZeroExtendI32(result)),
    thread.edge(),
    check.edge(),
  );
  _mapLimit(check, answer, thread, buffer, size);
  _pthreadLimit(f, thread, buffer);
  return (
    body: f.finish(),
    data: {_mapsPath: Uint8List.fromList('/proc/self/maps\x00'.codeUnits)},
  );
}

void _mapLimit(
  WordBlock check,
  WordBlock answer,
  WordBlock thread,
  ValueId buffer,
  ValueId size,
) {
  final low = check.add(LoadWord(buffer, .word, 24));
  final high = check.add(LoadWord(buffer, .word, 32));
  final page = check.add(LoadWord(buffer, .word, 48));
  final pages = check.add(UnsignedDivideI64(size, page));
  final base = check.add(SubI64(high, check.add(MulI64(pages, page))));
  final outside = check.add(
    OrI64(
      check.add(SignedLessI64(buffer, low)),
      check.add(SignedLessI64(low, base)),
    ),
  );
  final within = check.add(SignedLessI64(buffer, high));
  check.end = Branch(
    check.add(SelectI64(outside, check.number(0), within)),
    answer.edge(),
    thread.edge(),
  );
  answer.end = Return(base);
}

void _pthreadLimit(WordBuilder f, WordBlock thread, ValueId buffer) {
  final get = f.block(), read = f.block(), failed = f.block();
  // pthread_attr_t occupies 56 bytes on x86-64 and 64 on AArch64.
  final me = _linuxCall(thread, 'pthread_self', []);
  final attr = _linuxCall(thread, 'pthread_getattr_np', [me, buffer]);
  thread.end = Branch(
    thread.add(ZeroExtendI32(attr)),
    failed.edge(),
    get.edge(),
  );
  final start = get.offset(buffer, 64);
  final status = _linuxCall(get, 'pthread_attr_getstack', [
    buffer,
    start,
    get.offset(buffer, 72),
  ]);
  _linuxCall(get, 'pthread_attr_destroy', [buffer]);
  get.end = Branch(get.add(ZeroExtendI32(status)), failed.edge(), read.edge());
  read.end = Return(read.add(LoadWord(start, .word)));
  failed.end = Return(_linuxCall(failed, 'abort', []));
}

ValueId _linuxCall(
  WordBlock b,
  String name,
  List<ValueId> args, {
  bool variadic = false,
}) =>
    b.add(CallDirect((library: 'libc', name: name), args, variadic: variadic));
