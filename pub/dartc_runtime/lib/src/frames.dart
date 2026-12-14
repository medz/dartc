part of '../dartc_runtime.dart';

/// Given a byte offset into the image, return its frame description or zero.
const lookupFrame = (library: 'dartc:runtime', name: 'lookupFrame');

/// Roots additional to live Dart frames. A suspended call publishes its
/// frame record, with the previous record in the preceding word.
final class const HeapRoots({
  final String? globals,
  final int first = 0,
  final int count = 0,
  final String? suspended,
  // Untyped slots can also hold an immediate word.
  final bool untyped = false,
});

/// Select the instructions the frame reader needs from the references
/// actually live at calls. The allocator captures registers but adds no
/// roots. A client without caller maps requests the full reader.
final class FrameUses {
  new() : _registers = {}, _slots = false, _wide = false;
  new all() : _registers = null, _slots = true, _wide = true;

  final Set<int>? _registers;
  bool _slots, _wide;
  bool get _saves => _registers?.isNotEmpty ?? true;
  bool get _links => (_registers?.length ?? 16) > 2;

  void include(List<int> slots, List<int> registers, Map<int, int> saved) {
    _registers!.addAll(registers);
    _slots |= slots.isNotEmpty;
    _wide |= slots.any(_long) || saved.values.any(_long);
  }

  static bool _long(int bytes) => bytes >= 8 * FrameTable._wide;
}

/// Each slice starts at a known PC. Bytes below 127 advance by a
/// distance in instruction units and select a plan. A 127 skips that
/// distance without a plan. High bytes prefix the XOR of successive plan
/// offsets, starting at zero in every slice.
final class FrameTable(final int unit, {FrameUses? uses}) {
  static const _slice = 2048, _skip = 127;
  final FrameUses _uses = uses ?? FrameUses.all();
  final _starts = <int>[];
  final _keys = BytesBuilder();
  final _programs = BytesBuilder();
  final _shared = <String, int>{};
  final _saves = <String, int>{};
  int _previous = 0, _plan = 0;

  void _prefix(int offset) {
    if (offset >= 128) _prefix(offset >> 7);
    _keys.addByte(128 | (offset & 127));
  }

  // Distances are positive word counts. Long distances use a full word32.
  static const _wide = 224, _register = 225, _link = 239, _save = 240;

  void add(int pc, List<int> slots, List<int> registers, Map<int, int> saved) {
    assert(pc >= _previous && pc % unit == 0);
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
    final ops = <int>[];
    void distance(int bytes) {
      assert(bytes > 0 && bytes % 8 == 0);
      final words = bytes ~/ 8;
      if (words < _wide) {
        ops.add(words);
      } else {
        assert(_uses._wide);
        ops.add(_wide);
        for (var shift = 0; shift < 32; shift += 8) {
          ops.add((words >> shift) & 255);
        }
      }
    }

    slots.forEach(distance);
    for (final r in registers) {
      ops.add(_register + r);
    }
    final suffix = ops.length;
    for (final MapEntry(key: r, value: bytes) in saved.entries) {
      if (!(_uses._registers?.contains(r) ?? true)) continue;
      ops.add(_save + r);
      distance(bytes);
    }
    ops.add(0);
    final offset = _shared.putIfAbsent(String.fromCharCodes(ops), () {
      final start = _programs.length;
      // Most frames use one of very few save sequences. A back reference
      // to the first occurrence costs five bytes and ends at its stop.
      if (_uses._links && ops.length - suffix > 5) {
        final at = _programs.length + suffix;
        final first = _saves.putIfAbsent(
          String.fromCharCodes(ops, suffix),
          () => at,
        );
        if (first != at) {
          ops.length = suffix;
          ops.add(_link);
          for (var shift = 0; shift < 32; shift += 8) {
            ops.add(((at - first) >> shift) & 255);
          }
        }
      }
      _programs.add(ops);
      return start;
    });
    if (offset != _plan) _prefix(offset ^ _plan);
    _plan = offset;
    _keys.addByte(gap);
  }

  Uint8List finish() {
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
LirFunction frameLookup(int unit) {
  final f = WordBuilder(lookupFrame);
  final entry = f.block(1), slice = f.block(), probe = f.block(4);
  final read = f.block(), step = f.block(), hit = f.block();
  final digit = f.block(), miss = f.block();
  final table = entry.add(DataAddress(heapSafepoints));
  final n = entry.add(LoadWord(table, .word32));
  final pc = entry.add(
    UnsignedDivideI64(entry.parameters.single, entry.number(unit)),
  );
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
  read.end = Branch(
    read.add(SignedLessI64(byte, radix)),
    step.edge(),
    digit.edge(),
  );
  final value = digit.add(SubI64(byte, radix));
  final prefix = digit.add(AddI64(digit.add(MulI64(delta, radix)), value));
  digit.end = Jump(probe.edge([next, remaining, plan, prefix]));
  final offset = step.add(XorI64(plan, delta));
  final rest = step.add(SubI64(remaining, byte));
  final skip = step.add(EqualI64(byte, step.number(FrameTable._skip)));
  step.end = Branch(
    step.add(SelectI64(skip, byte, rest)),
    probe.edge([next, rest, offset, zero]),
    hit.edge(),
  );
  final end = hit.advance(table, n, 4);
  final plans = hit.add(AddI64(table, hit.add(LoadWord(end, .word32, 4))));
  hit.end = Return(hit.add(AddI64(plans, offset)));
  miss.end = Return(miss.number(0));
  return f.finish();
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
    entry.end = Jump(
      walk.edge([
        entry.add(FrameAddress()),
        if (link != null)
          entry.add(LoadWord(entry.add(DataAddress(link)), .word)),
      ]),
    );
    final record = walk.parameters.first;
    final text = walk.add(DataAddress(anchor));
    final pc = walk.add(SubI64(walk.add(LoadWord(record, .word, 8)), text));
    final descriptor = walk.add(CallDirect(lookupFrame, [pc]));
    final caller = walk.add(LoadWord(record, .word));
    next.end = Jump(
      walk.edge([caller, if (link != null) walk.parameters.last]),
    );

    final at = op.parameters.single;
    final code = op.add(LoadWord(at, .byte));
    op.end = Branch(code, action.edge(), next.edge());
    final read = f.block(2);
    if (bank == null) {
      action.end = Jump(read.edge([at, action.number(0)]));
    } else {
      final reg = frames._slots ? f.block() : action;
      if (frames._slots) {
        action.end = Branch(
          action.add(SignedLessI64(code, action.number(FrameTable._register))),
          read.edge([at, action.number(0)]),
          reg.edge(),
        );
      }
      _register(reg, bank, at, code, op, visit, read);
    }
    _distance(read, caller, op, visit);
    final [addressOfRoot, following] = visit.parameters;
    _visit(visit, addressOfRoot, resumeFrame.edge());
    resumeFrame.end = Jump(op.edge([following]));
    final done = finish();
    final outer = link == null ? done : f.block();
    walk.end = Branch(descriptor, op.edge([descriptor]), outer.edge());
    if (link != null) {
      final suspended = walk.parameters.last;
      final previous = f.block();
      outer.end = Branch(suspended, previous.edge(), done.edge());
      previous.end = Jump(
        walk.edge([suspended, previous.add(LoadWord(suspended, .word, -8))]),
      );
    }
  }

  void _register(
    WordBlock reg,
    ValueId bank,
    ValueId at,
    ValueId code,
    WordBlock op,
    WordBlock visit,
    WordBlock read,
  ) {
    final advance = reg.offset(at, 1);
    final location = frames._links ? f.block() : reg;
    if (frames._links) {
      final jump = f.block();
      reg.end = Branch(
        reg.add(EqualI64(code, reg.number(FrameTable._link))),
        jump.edge(),
        location.edge(),
      );
      jump.end = Jump(
        op.edge([jump.add(SubI64(at, jump.add(LoadWord(advance, .word32))))]),
      );
    }
    final restore = f.block(), record = f.block();
    location.end = Branch(
      location.add(SignedLessI64(code, location.number(FrameTable._save))),
      restore.edge(),
      record.edge(),
    );
    ValueId address(WordBlock b, int first) =>
        b.advance(bank, b.offset(code, -first), 8);
    final source = address(restore, FrameTable._register);
    restore.end = Jump(
      visit.edge([restore.add(LoadWord(source, .word)), advance]),
    );
    record.end = Jump(read.edge([advance, address(record, FrameTable._save)]));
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

  WordBlock _globals(WordBlock done) {
    if (roots.count == 0) return done;
    final entry = f.block(), loop = f.block(1), root = f.block();
    final first = entry.offset(
      entry.add(DataAddress(roots.globals!)),
      roots.first,
    );
    final limit = entry.offset(first, 8 * roots.count);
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
