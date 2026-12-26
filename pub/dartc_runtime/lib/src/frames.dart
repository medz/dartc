part of '../dartc_runtime.dart';

/// Given a byte offset into the image, return its frame description or zero.
const _lookupFrame = Declaration(library: 'dartc:runtime', name: 'lookupFrame');

/// The `count` words of writable data from the word `first` on, which the
/// collector starts from.
typedef RootWords = ({String symbol, int first, int count});

/// Roots additional to live Dart frames. A suspended call publishes its
/// frame record, with the previous record in the preceding word.
final class const HeapRoots({
  final List<RootWords> globals = const [],
  final String? suspended,
});

/// Select the instructions the frame reader needs from the references
/// actually live at calls. The allocator captures registers but adds no
/// roots. A client without caller maps requests the full reader.
final class FrameUses {
  new() : _registers = {}, _slots = false, _wide = false;
  new all() : _registers = null, _slots = true, _wide = true;

  final Set<int>? _registers;
  bool _slots, _wide;
  int _large = 0;
  bool get _compact => _registers?.any((r) => r < 4) ?? true;
  bool get _explicit =>
      _registers?.any((r) => r >= 4 || (_large & (1 << r)) != 0) ?? true;
  bool get _saves => _registers?.isNotEmpty ?? true;
  bool get _masks => _slots && _saves;

  void include(List<int> slots, List<int> registers, Map<int, int> saved) {
    _registers!.addAll(registers);
    _slots |= slots.isNotEmpty;
    for (final MapEntry(key: r, value: d) in saved.entries) {
      if (d > 128) _large |= 1 << r;
    }
    _wide |= slots.any(_long) || saved.values.any(_long);
  }

  static bool _long(int bytes) => bytes >= 8 * FrameTable._group;
}

/// A digit with its high bit set contributes seven bits to the XOR of
/// consecutive program offsets. The terminal byte shares its seven bits
/// between a PC gap and the offset bits left free by instruction alignment.
/// The largest gap alone advances without pointing to a program. The offsets
/// within the first [_near] bytes have one digit, so the programs with the most
/// frames for their length are there. The others follow in the order of their
/// first use, as those of one function often lie close together then.
final class FrameTable(final int unit, {FrameUses? uses}) {
  static const _slice = 2048, _near = 128;
  late final _skip = 127 ~/ unit;
  final FrameUses _uses = uses ?? FrameUses.all();
  final _starts = <int>[];
  final _keys = BytesBuilder();
  final _programs = BytesBuilder();
  final _shared = <String, int>{};
  final _pcs = <int>[], _frames = <String>[];

  /// How many frames have each description, in the order of the first use.
  final _counts = <String, int>{};
  int _previous = 0, _plan = 0;

  void _prefix(int offset) {
    if (offset >= 128) _prefix(offset >> 7);
    _keys.addByte(128 | (offset & 127));
  }

  // Distances are positive word counts. Long distances use a full word32.
  static const _group = 64,
      _bank = 128,
      _wide = 160,
      _register = 161,
      _save = 176,
      _compact = 192;

  void add(int pc, List<int> slots, List<int> registers, Map<int, int> saved) {
    assert(pc >= (_pcs.lastOrNull ?? 0) && pc % unit == 0);
    assert(_uses._registers?.containsAll(registers) ?? true);
    assert(_uses._slots || slots.isEmpty);
    final text = String.fromCharCodes(_description(slots, registers, saved));
    _counts[text] = (_counts[text] ?? 0) + 1;
    _frames.add(text);
    _pcs.add(pc);
  }

  void _key(int pc, int offset) {
    while (_starts.length <= pc ~/ _slice) {
      _previous = _starts.length * _slice;
      _plan = 0;
      _starts.add(_keys.length);
    }
    var gap = (pc - _previous) ~/ unit;
    _previous = pc;
    while (gap >= _skip) {
      _keys.addByte(_skip);
      gap -= _skip;
    }
    final xor = offset ^ _plan;
    if (xor >= unit) _prefix(xor ~/ unit);
    _plan = offset;
    _keys.addByte(gap + (xor % unit) * (_skip + 1));
  }

  /// Adds the description [text] once. The bytes of a description tell where it
  /// stops, so it can be the last part of another. Hardly any end of more than
  /// 32 bytes occurs twice.
  void _place(String text) {
    if (_shared.containsKey(text)) return;
    final start = _shared[text] = _programs.length;
    _programs.add(text.codeUnits);
    for (var i = max(1, text.length - 32); i < text.length; i++) {
      _shared.putIfAbsent(text.substring(i), () => start + i);
    }
  }

  static int _order(int difference, String a, String b) =>
      difference != 0 ? difference : a.compareTo(b);

  List<int> _description(
    List<int> slots,
    List<int> registers,
    Map<int, int> saved,
  ) {
    final ops = <int>[];
    for (var i = 0; i < slots.length;) {
      final first = slots[i++];
      final start = first ~/ 8;
      if (_uses._masks && start <= _bank - _group && i + 1 < slots.length) {
        var mask = 1, j = i;
        while (j < slots.length &&
            slots[j] > slots[j - 1] &&
            slots[j] < first + 64) {
          mask |= 1 << ((slots[j++] - first) ~/ 8);
        }
        if (j > i + 1) {
          ops.add(_group + start - 1);
          ops.add(mask);
          i = j;
          continue;
        }
      }
      _distance(ops, first);
    }
    if (_uses._masks && _dense(saved, registers)) {
      var mask = 0;
      for (final r in registers) {
        mask |= 1 << r;
      }
      ops.add(_bank + saved.length * 2 + (mask >> 8));
      ops.add(mask & 255);
      return ops;
    }
    for (final r in registers) {
      ops.add(_register + r);
    }
    for (final MapEntry(key: r, value: bytes) in saved.entries) {
      if (!(_uses._registers?.contains(r) ?? true)) continue;
      if (r < 4 && bytes <= 128) {
        assert(bytes > 0 && bytes % 8 == 0);
        ops.add(_compact + (bytes ~/ 8 - 1) * 4 + r);
        continue;
      }
      assert(_uses._explicit);
      ops.add(_save + r);
      _distance(ops, bytes);
    }
    ops.add(0);
    return ops;
  }

  static bool _dense(Map<int, int> saved, List<int> regs) {
    if (saved.length >= 16 || saved.isEmpty && regs.length < 2) return false;
    for (var i = 0; i < saved.length; i++) {
      if (saved[i] != (saved.length - i) * 8) return false;
    }
    var last = -1;
    for (final r in regs) {
      if (r <= last || r >= 9) return false;
      last = r;
    }
    return true;
  }

  void _distance(List<int> ops, int bytes) {
    assert(bytes > 0 && bytes % 8 == 0);
    final words = bytes ~/ 8;
    if (words < _group) {
      ops.add(words);
    } else {
      assert(_uses._wide);
      ops.add(_wide);
      for (var shift = 0; shift < 32; shift += 8) {
        ops.add((words >> shift) & 255);
      }
    }
  }

  Uint8List finish() {
    var room = _near;
    final often = _counts.keys.toList()
      ..sort(
        (a, b) => _order(_counts[b]! * a.length - _counts[a]! * b.length, a, b),
      );
    final near = often.takeWhile((text) => (room -= text.length) >= 0).toList()
      ..sort((a, b) => _order(b.length - a.length, a, b));
    [...near, ..._counts.keys].forEach(_place);
    for (final (i, pc) in _pcs.indexed) {
      _key(pc, _shared[_frames[i]]!);
    }
    final header = 4 * (_starts.length + 2);
    final data = BytesBuilder(copy: false)
      ..add(
        Uint32List.fromList([
          _starts.length,
          for (final start in _starts) header + start,
          header + _keys.length,
        ]).buffer.asUint8List(),
      )
      ..add(_keys.takeBytes())
      ..add(_programs.takeBytes());
    return data.takeBytes();
  }
}

/// Only the bytes between consecutive slice starts can match the PC.
/// Each iteration consumes one byte, including an offset digit or skip.
LirFunction _frameLookup(
  int unit, {
  required String anchor,
  FeatureSpace? features,
}) {
  final f = WordBuilder(_lookupFrame);
  final first = f.block(1), offset = first.parameters.single;
  if (features == null) {
    _findFrame(f, first, offset, first.add(DataAddress(heapSafepoints)), unit);
    return f.finish();
  }
  final find = f.block(2),
      own = f.block(),
      address = first.add(AddI64(offset, first.add(DataAddress(anchor))));
  final (inside, module, at) = features.locate(f, first, address, own.edge());
  inside.end = Jump(find.edge([at, features.table(inside, module, .frames)]));
  own.end = Jump(find.edge([offset, own.add(DataAddress(heapSafepoints))]));
  final [pc, table] = find.parameters;
  _findFrame(f, find, pc, table, unit);
  return f.finish();
}

void _findFrame(
  WordBuilder f,
  WordBlock entry,
  ValueId offset,
  ValueId table,
  int unit,
) {
  final slice = f.block(), probe = f.block(4);
  final read = f.block(), step = f.block(), hit = f.block();
  final digit = f.block(), miss = f.block();
  final n = entry.add(LoadWord(table, .word32));
  final pc = entry.add(UnsignedDivideI64(offset, entry.number(unit)));
  final scale = entry.number(FrameTable._slice ~/ unit);
  final bucket = entry.add(UnsignedDivideI64(pc, scale));
  entry.end = Branch(
    entry.add(SignedLessI64(bucket, n)),
    slice.edge(),
    miss.edge(),
  );
  final low = slice.add(SubProductI64(pc, bucket, scale));
  final range = slice.advance(table, bucket, 4);
  final limit = slice.add(LoadWord(range, .word32, 8));
  final zero = slice.number(0);
  slice.end = Jump(
    probe.edge([slice.add(LoadWord(range, .word32, 4)), low, zero, zero]),
  );
  final [i, remaining, plan, delta] = probe.parameters;
  probe.end = Branch(
    probe.add(SignedLessI64(i, limit)),
    read.edge(),
    miss.edge(),
  );
  final byte = read.add(LoadWord(read.add(AddI64(table, i)), .byte));
  final next = read.offset(i, 1);
  final radix = read.number(128);
  final joined = read.add(AddI64(byte, read.add(MulI64(delta, radix))));
  read.end = Branch(
    read.add(SignedLessI64(byte, radix)),
    step.edge(),
    digit.edge(),
  );
  final prefix = digit.add(SubI64(joined, radix));
  digit.end = Jump(probe.edge([next, remaining, plan, prefix]));
  final span = 128 ~/ unit;
  final limitGap = step.number(span - 1);
  final gap = unit == 1 ? byte : step.add(AndI64(byte, limitGap));
  final key = unit == 1
      ? delta
      : step.add(UnsignedDivideI64(joined, step.number(span)));
  final program = step.add(XorI64(plan, key));
  final rest = step.add(SubI64(remaining, gap));
  final skip = step.add(EqualI64(byte, limitGap));
  step.end = Branch(
    step.add(SelectI64(skip, byte, rest)),
    probe.edge([next, rest, program, zero]),
    hit.edge(),
  );
  final end = hit.advance(table, n, 4);
  final plans = hit.add(AddI64(table, hit.add(LoadWord(end, .word32, 4))));
  hit.end = Return(hit.add(AddI64(plans, program)));
  miss.end = Return(miss.number(0));
}

extension _Frames on _Collector {
  /// From a young frame outwards, a root register belongs to the nearest
  /// callee that saved it. Apply the current saves only after its roots.
  void _walk(WordBlock entry, WordBlock Function() finish) {
    if (!frames._slots && !frames._saves) {
      entry.end = Jump(finish().edge());
      return;
    }
    final link = roots.suspended;
    final walk = f.block(link == null ? 1 : 2), next = f.block();
    final op = f.block(1), action = f.block();
    final visit = f.block(2), resumeFrame = f.block();
    final bank = frames._saves ? entry.add(StackSpace(16 * 8)) : null;
    final innermost = entry.add(FrameAddress());
    entry.end = Jump(
      walk.edge([
        innermost,
        if (link != null)
          entry.add(LoadWord(entry.add(DataAddress(link)), .word)),
      ]),
    );
    final record = walk.parameters.first;
    final text = walk.add(DataAddress(anchor));
    final pc = walk.add(SubI64(walk.add(LoadWord(record, .word, 8)), text));
    final descriptor = walk.add(CallDirect(_lookupFrame, [pc]));
    final caller = walk.add(LoadWord(record, .word));
    next.end = Jump(
      walk.edge([caller, if (link != null) walk.parameters.last]),
    );

    final at = op.parameters.single;
    final code = op.add(LoadWord(at, .byte));
    final decode = frames._masks ? f.block() : action;
    op.end = Branch(code, decode.edge(), next.edge());
    if (frames._masks) {
      _masks(decode, action, caller, bank!, at, code, op, next);
    }
    final read = frames._slots || frames._explicit ? f.block(2) : null;
    if (bank == null) {
      action.end = Jump(read!.edge([at, action.number(0)]));
    } else {
      final reg = frames._slots ? f.block() : action;
      if (frames._slots) {
        action.end = Branch(
          action.add(SignedLessI64(code, action.number(FrameTable._register))),
          read!.edge([at, action.number(0)]),
          reg.edge(),
        );
      }
      _register(reg, bank, caller, at, code, op, visit, read);
    }
    if (read != null) _distance(read, caller, op, visit);
    final [addressOfRoot, following] = visit.parameters;
    _visit(visit, addressOfRoot, resumeFrame.edge());
    resumeFrame.end = Jump(op.edge([following]));
    final done = finish();
    final outer = f.block();
    walk.end = Branch(descriptor, op.edge([descriptor]), outer.edge());
    final stack = outer.distance(innermost, record);
    outer.add(StoreWord(heap, stack, .word, _scanned));
    if (link == null) {
      outer.end = Jump(done.edge());
    } else {
      final suspended = walk.parameters.last;
      final previous = f.block();
      outer.end = Branch(suspended, previous.edge(), done.edge());
      previous.end = Jump(
        walk.edge([suspended, previous.add(LoadWord(suspended, .word, -8))]),
      );
    }
  }

  void _masks(
    WordBlock decode,
    WordBlock plain,
    ValueId caller,
    ValueId bank,
    ValueId at,
    ValueId code,
    WordBlock op,
    WordBlock next,
  ) {
    final mask = f.block(),
        loop = f.block(1),
        take = f.block(),
        slot = f.block();
    final register = f.block(), mark = f.block(1), end = f.block();
    final restore = f.block(2), write = f.block();
    final index = decode.offset(code, -FrameTable._group);
    decode.end = Branch(
      decode.add(
        UnsignedLessI64(
          index,
          decode.number(FrameTable._wide - FrameTable._group),
        ),
      ),
      mask.edge(),
      plain.edge(),
    );
    final slots = mask.add(SignedLessI64(code, mask.number(FrameTable._bank)));
    final tail = mask.offset(code, -FrameTable._bank);
    final bit = mask.add(AndI64(tail, mask.number(1)));
    final high = mask.add(
      SelectI64(slots, mask.number(0), mask.scaled(bit, 256)),
    );
    final low = mask.add(LoadWord(at, .byte, 1));
    mask.end = Jump(loop.edge([mask.add(OrI64(high, low))]));
    final bits = loop.parameters.single;
    loop.end = Branch(bits, take.edge(), end.edge());
    final i = take.add(CountZerosI64(bits, trailing: true));
    final more = take.add(AndI64(bits, take.offset(bits, -1)));
    take.end = Branch(slots, slot.edge(), register.edge());
    final word = slot.add(AddI64(i, slot.offset(index, 1)));
    slot.end = Jump(mark.edge([slot.advance(caller, word, -8)]));
    final ptr = register.advance(bank, i, 8);
    register.end = Jump(mark.edge([register.add(LoadWord(ptr, .word))]));
    _visit(mark, mark.parameters.single, loop.edge([more]));
    final n = end.add(UnsignedDivideI64(tail, end.number(2)));
    end.end = Branch(
      slots,
      op.edge([end.offset(at, 2)]),
      restore.edge([n, caller]),
    );
    final [left, p] = restore.parameters;
    restore.end = Branch(left, write.edge(), next.edge());
    final j = write.offset(left, -1), source = write.offset(p, -8);
    write.add(StoreWord(write.advance(bank, j, 8), source, .word));
    write.end = Jump(restore.edge([j, source]));
  }

  void _register(
    WordBlock reg,
    ValueId bank,
    ValueId caller,
    ValueId at,
    ValueId code,
    WordBlock op,
    WordBlock visit,
    WordBlock? read,
  ) {
    final advance = reg.offset(at, 1);
    final restore = f.block(), record = f.block();
    reg.end = Branch(
      reg.add(SignedLessI64(code, reg.number(FrameTable._save))),
      restore.edge(),
      record.edge(),
    );
    ValueId address(WordBlock b, int first) =>
        b.advance(bank, b.offset(code, -first), 8);
    final source = address(restore, FrameTable._register);
    restore.end = Jump(
      visit.edge([restore.add(LoadWord(source, .word)), advance]),
    );
    if (frames._explicit) {
      final wide = frames._compact ? f.block() : record;
      if (frames._compact) {
        final small = f.block();
        record.end = Branch(
          record.add(SignedLessI64(code, record.number(FrameTable._compact))),
          wide.edge(),
          small.edge(),
        );
        _shortSave(small, bank, caller, code, advance, op);
      }
      wide.end = Jump(read!.edge([advance, address(wide, FrameTable._save)]));
    } else {
      _shortSave(record, bank, caller, code, advance, op);
    }
  }

  void _shortSave(
    WordBlock b,
    ValueId bank,
    ValueId caller,
    ValueId code,
    ValueId advance,
    WordBlock op,
  ) {
    final r = b.add(AndI64(code, b.number(3)));
    final k = b.add(UnsignedDivideI64(code, b.number(4)));
    final addr = b.advance(
      caller,
      b.offset(k, 1 - FrameTable._compact ~/ 4),
      -8,
    );
    b.add(StoreWord(b.advance(bank, r, 8), addr, .word));
    b.end = Jump(op.edge([advance]));
  }

  void _distance(
    WordBlock read,
    ValueId caller,
    WordBlock op,
    WordBlock visit,
  ) {
    final [at, target] = read.parameters;
    final distance = read.add(LoadWord(at, .byte));
    final next = read.offset(at, 1);
    var place = read, words = distance, after = next;
    if (frames._wide) {
      final wide = f.block();
      place = f.block(2);
      read.end = Branch(
        read.add(EqualI64(distance, read.number(FrameTable._wide))),
        wide.edge(),
        place.edge([distance, next]),
      );
      wide.end = Jump(
        place.edge([wide.add(LoadWord(next, .word32)), wide.offset(next, 4)]),
      );
      words = place.parameters.first;
      after = place.parameters.last;
    }
    final ptr = place.add(
      SubI64(caller, place.add(MulI64(words, place.number(8)))),
    );
    if (!frames._saves) {
      place.end = Jump(visit.edge([ptr, after]));
      return;
    }
    final save = frames._slots ? f.block() : place;
    if (frames._slots) {
      place.end = Branch(target, save.edge(), visit.edge([ptr, after]));
    }
    save.add(StoreWord(target, ptr, .word));
    save.end = Jump(op.edge([after]));
  }

  WordBlock _globals(WordBlock done) => roots.globals.fold(done, _words);

  WordBlock _words(WordBlock done, RootWords words) {
    final entry = f.block();
    final start = entry.add(DataAddress(words.symbol));
    final first = entry.offset(start, 8 * words.first);
    final limit = entry.offset(first, 8 * words.count);
    if (features.inline) {
      // They wait like the elements of an array.
      final top = entry.read(heap, _workTop);
      entry.write(top, 0, limit);
      entry.write(top, 8, entry.offset(first, 1));
      entry.write(heap, _workTop, entry.offset(top, 16));
      entry.end = Jump(done.edge());
      return entry;
    }
    final loop = f.block(1), root = f.block();
    entry.end = Jump(loop.edge([first]));
    final slot = loop.parameters.single;
    loop.end = Branch(
      loop.add(SignedLessI64(slot, limit)),
      root.edge(),
      done.edge(),
    );
    _visit(root, slot, loop.edge([root.offset(slot, 8)]));
    return entry;
  }
}
