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
  new() : _registers = {}, _slots = false, _wide = false, _count = 0;
  new all() : _registers = null, _slots = true, _wide = true, _count = 0;

  final Set<int>? _registers;
  bool _slots, _wide;
  int _count;
  final _forms = <String>{};
  bool get _saves => _registers?.isNotEmpty ?? true;
  bool get _links => _index && (_registers?.length ?? 16) > 2;
  // Each narrow index saves two bytes, each distinct plan needs a
  // four-byte offset. The alternative lookup costs twelve instructions.
  bool get _index => _registers == null || _count * 2 > 48 + _forms.length * 4;

  void include(List<int> slots, List<int> registers, Map<int, int> saved) {
    _count++;
    _registers!.addAll(registers);
    _forms.add('$slots $registers $saved');
    _slots |= slots.isNotEmpty;
    _wide |= slots.any(_long) || saved.values.any(_long);
  }

  static bool _long(int bytes) => bytes >= 8 * FrameTable._wide;
}

/// The high bits of a return PC identify a slice of one-byte search keys.
/// Each key selects a shared sequence of roots followed by register saves.
/// Offsets are relative to the code anchor, in [unit] bytes.
final class FrameTable(final int unit, {FrameUses? uses}) {
  final FrameUses _uses = uses ?? FrameUses.all();
  final _starts = <int>[];
  final _keys = BytesBuilder();
  final _programs = BytesBuilder();
  final _indices = <int>[];
  final _shared = <String, int>{};
  final _saves = <String, int>{};
  final _addresses = <int>[];

  // Distances are positive word counts. Long distances use a full word32.
  static const _wide = 224, _register = 225, _link = 239, _save = 240;

  void add(int pc, List<int> slots, List<int> registers, Map<int, int> saved) {
    assert(pc >= 0 && pc % unit == 0);
    final key = pc ~/ unit;
    while (_starts.length <= key >> 8) {
      _starts.add(_indices.length);
    }
    _keys.addByte(key & 255);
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
    _indices.add(
      _shared.putIfAbsent(String.fromCharCodes(ops), () {
        final id = _addresses.length;
        _addresses.add(_programs.length);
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
        return id;
      }),
    );
  }

  Uint8List finish() {
    final n = _indices.length;
    final keys = _keys.takeBytes();
    // A short index saves space only if enough callers share plans.
    final indirect =
        _uses._index && _addresses.length <= 65536 && 2 * _addresses.length < n;
    final column = 4 * (_starts.length + 3) + n;
    final directory = indirect ? column + n * 2 : 0;
    final records = indirect
        ? directory + _addresses.length * 4
        : column + n * 4;
    final offsets = indirect ? _addresses : _indices.map((i) => _addresses[i]);
    final data = BytesBuilder(copy: false)
      ..add(
        Uint32List.fromList([_starts.length, directory, ..._starts, n]).buffer
            .asUint8List(),
      )
      ..add(keys);
    if (indirect) data.add(Uint16List.fromList(_indices).buffer.asUint8List());
    data
      ..add(
        Uint32List.fromList([for (final i in offsets) records + i]).buffer
            .asUint8List(),
      )
      ..add(_programs.takeBytes());
    return data.takeBytes();
  }
}

/// A slice has at most 256 distinct return addresses. Native callers have
/// no entry, including callers outside the image on either side.
LirFunction frameLookup(int unit, {FrameUses? uses}) {
  final f = WordBuilder(lookupFrame);
  final entry = f.block(1), slice = f.block(), probe = f.block(1);
  final key = f.block(), hit = f.block(), miss = f.block();
  final table = entry.add(DataAddress(heapSafepoints));
  final n = entry.add(LoadWord(table, .word32));
  final pc = entry.add(
    UnsignedDivideI64(entry.parameters.single, entry.number(unit)),
  );
  final scale = entry.number(256);
  final bucket = entry.add(UnsignedDivideI64(pc, scale));
  entry.end = Branch(
    entry.add(SignedLessI64(bucket, n)),
    slice.edge(),
    miss.edge(),
  );
  final low = slice.add(SubProductI64(pc, bucket, scale));
  final index = slice.offset(table, 8);
  final keys = slice.add(
    AddI64(slice.offset(index, 4), slice.add(MulI64(n, slice.number(4)))),
  );
  final range = slice.advance(index, bucket, 4);
  final limit = slice.add(LoadWord(range, .word32, 4));
  slice.end = Jump(probe.edge([slice.add(LoadWord(range, .word32))]));
  final i = probe.parameters.single;
  probe.end = Branch(
    probe.add(SignedLessI64(i, limit)),
    key.edge(),
    miss.edge(),
  );
  final byte = key.add(LoadWord(key.add(AddI64(keys, i)), .byte));
  key.end = Branch(
    key.add(EqualI64(byte, low)),
    hit.edge(),
    probe.edge([key.offset(i, 1)]),
  );
  final offsets = hit.add(AddI64(keys, hit.add(LoadWord(keys, .word32, -4))));
  final direct = uses != null && !uses._index ? hit : f.block();
  direct.end = Return(direct.add(AddI64(table, _word32(direct, offsets, i))));
  if (direct != hit) {
    final directory = hit.add(LoadWord(table, .word32, 4));
    final indexed = f.block();
    hit.end = Branch(directory, indexed.edge(), direct.edge());
    // A 16-bit id is the upper half of the word ending at this index.
    final word = indexed.advance(indexed.offset(offsets, -2), i, 2);
    final id = indexed.add(
      UnsignedDivideI64(
        indexed.add(LoadWord(word, .word32)),
        indexed.number(65536),
      ),
    );
    final offset = _word32(indexed, indexed.add(AddI64(table, directory)), id);
    indexed.end = Return(indexed.add(AddI64(table, offset)));
  }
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
