part of '../dartc_lowering.dart';

/// A word of the frame, or half of one: the storage that [space] names, from
/// [at] on.
typedef _Slot = (ValueId space, int at);

/// Which bytes of a slot an instruction reads or writes.
typedef _Access = ({_Slot slot, int shift, AccessWidth width});

/// Keeps in registers each word of the frame whose address only loads and
/// stores in this function use.
///
/// The word at the start of a block is what every way there leaves in it, or
/// a parameter where they differ. Only those that a load needs are made.
final class _FrameWords(
  final List<BasicBlock<WordOp>> _blocks,
  final CallSignature _signature,
  final ValueId Function() _fresh,
) {
  final _places = <ValueId, _Slot>{};
  final _spaces = <ValueId>{};

  /// The words that are used by halves.
  final _halved = <_Slot>{};

  /// The loads of which only the low half is read, and those that are only
  /// there to copy a word with halves.
  final _low = <ValueId>{}, _copies = <ValueId>{};
  final _halves = <ValueId, (ValueId, ValueId)>{};
  final _constants = <ValueId, int>{};

  /// What values that copy a word, or extend its low half, come from.
  final _copied = <ValueId, ValueId>{}, _extended = <ValueId, ValueId>{};

  /// The words that some access reads or writes together with others.
  final _shared = <_Slot>{};
  final _ways = <BlockId, List<BlockId>>{};

  /// What each block leaves in a slot it writes.
  final _left = <(BlockId, _Slot), ValueId>{};

  /// What each block that does not write a slot finds there.
  final _found = <(BlockId, _Slot), ValueId>{};
  final _given = <BlockId, List<(ValueId, _Slot)>>{};

  /// Of those, the ones that are the same whichever way was taken.
  final _same = <ValueId, ValueId>{};

  List<BasicBlock<WordOp>> build() {
    _findSpaces();
    if (_spaces.isEmpty) return _blocks;
    _findHalves();
    for (final b in _blocks) {
      for (final edge in b.end.edges) {
        (_ways[edge.block] ??= []).add(b.id);
      }
    }
    final bodies = [for (final b in _blocks) _rewritten(b)];
    _settle();
    return _withoutUnused([
      for (final (i, b) in _blocks.indexed)
        _finished(b, _withoutLostWrites(bodies[i], b.end is Return)),
    ]);
  }

  void _findSpaces() {
    for (final b in _blocks) {
      for (final (id, op) in b.definitions) {
        if (op case StackSpace(traced: [])) {
          _spaces.add(id);
          _places[id] = (id, 0);
        }
      }
    }
    if (_spaces.isEmpty) return;
    for (final b in _blocks) {
      for (final (id, op) in b.definitions) {
        switch (op) {
          case ConstI64(:final bits):
            _constants[id] = bits;
          case ZeroExtendI32(:final value) || SignExtendI32(:final value):
            _extended[id] = value;
          case CopyI64(:final value) when _places.containsKey(value):
            _places[id] = _places[value]!;
          case AddI64(:final left, :final right)
              when _places.containsKey(left) && _constants.containsKey(right):
            final (space, at) = _places[left]!;
            _places[id] = (space, at + _constants[right]!);
          default:
        }
      }
    }
    for (final b in _blocks) {
      for (final (id, op) in b.definitions) {
        if (_places.containsKey(id) || op is RetainReference) continue;
        final range = _range(op);
        for (final v in op.inputs) {
          if (range == null || op is StoreWord && v == op.value) _give(v);
        }
        if (range case ((final space, final at), final width)
            when (at & 7) + width.bytes > 8) {
          _shared.addAll([(space, at & -8), (space, (at & -8) + 8)]);
        }
      }
      b.end.inputs.forEach(_give);
    }
    _places.removeWhere((_, place) => !_spaces.contains(place.$1));
  }

  /// Something else can use the address [v].
  void _give(ValueId v) {
    if (_places[v] case (final space, _)) _spaces.remove(space);
  }

  /// Where in the frame [op] reads or writes.
  (_Slot, AccessWidth)? _range(WordOp op) {
    final (address, width, offset) = switch (op) {
      LoadWord(:final address, :final width, :final offset) => (
        address,
        width,
        offset,
      ),
      LoadF64(:final address, :final offset) => (
        address,
        AccessWidth.word,
        offset,
      ),
      StoreWord(:final address, :final width, :final offset) => (
        address,
        width,
        offset,
      ),
      _ => const (null, AccessWidth.word, 0),
    };
    final place = _places[address];
    if (place == null) return null;
    return ((place.$1, place.$2 + offset), width);
  }

  _Access? _access(WordOp op) {
    final range = _range(op);
    if (range == null) return null;
    final ((space, at), width) = range;
    final inner = at & 7, word = (space, at - inner);
    if (_shared.contains(word)) return null;
    return inner >= 4 && _halved.contains(word)
        ? (slot: _upper(word), shift: inner * 8 - 32, width: width)
        : (slot: word, shift: inner * 8, width: width);
  }

  _Slot _upper(_Slot word) => (word.$1, word.$2 + 4);

  void _findHalves() {
    final words = <ValueId, _Slot>{}, copies = <(_Slot, _Slot)>[];
    final halved = <_Slot>{}, used = <ValueId>{}, whole = <ValueId>{};
    for (final b in _blocks) {
      final own = <ValueId>{};
      for (final (id, op) in b.definitions) {
        final access = _access(op);
        if (access case (:final slot, width: .word32, shift: _)) {
          halved.add(slot);
          if (op is LoadWord) _low.add(id);
        }
        if (access case (:final slot, width: .word, shift: _)) {
          if (op is LoadWord) {
            words[id] = slot;
            own.add(id);
          } else if (op is StoreWord && own.contains(op.value)) {
            copies.add((words[op.value]!, slot));
            continue;
          }
        }
        for (final (i, v) in op.inputs.indexed) {
          used.add(v);
          if (!_readsLow(op, i)) whole.add(v);
        }
      }
      used.addAll(b.end.inputs);
      whole.addAll(_wholeResults(b.end));
    }
    _low.removeAll(whole);
    _halve(halved, copies);
    words.forEach((id, slot) {
      if (_halved.contains(slot) && !used.contains(id)) _copies.add(id);
    });
  }

  /// A copy of a word with halves gives the other one halves too.
  void _halve(Set<_Slot> words, List<(_Slot, _Slot)> copies) {
    var next = words;
    while (next.isNotEmpty) {
      _halved.addAll(next);
      next = {
        for (final (from, to) in copies)
          if (_halved.contains(from) != _halved.contains(to)) ...[from, to],
      };
    }
  }

  /// Whether [op] ignores the upper half of its input at [index]. C reads a
  /// single from the low half of a register for doubles.
  bool _readsLow(WordOp op, int index) => switch (op) {
    ConvertFloat(narrow: false) || ZeroExtendI32() || SignExtendI32() => true,
    StoreWord(:final width) => index == 1 && width != .word,
    CallAddress(:final abi?) => abi.doubles.contains(index - 1),
    _ => false,
  };

  Iterable<ValueId> _wholeResults(Transfer end) {
    final lanes = _signature.resultLanes;
    return end is Return && lanes.isNotEmpty
        ? [
            for (final (i, v) in end.inputs.indexed)
              if (lanes[i] != .floating) v,
          ]
        : end.inputs;
  }

  List<(ValueId, WordOp)> _rewritten(BasicBlock<WordOp> block) {
    final out = <(ValueId, WordOp)>[], held = <_Slot, ValueId>{};
    ValueId add(WordOp op) {
      final id = _fresh();
      out.add((id, op));
      return id;
    }

    for (final (id, op) in block.definitions) {
      if (op case RetainReference(:final value)
          when _places.containsKey(value)) {
        continue;
      }
      final access = _access(op);
      if (access == null) {
        out.add((id, op));
        continue;
      }
      final (:slot, :shift, :width) = access;
      ValueId now(_Slot at) =>
          held[at] ?? (_found[(block.id, at)] ??= _fresh());
      if (width == .word && _halved.contains(slot)) {
        final upper = _upper(slot);
        if (op is StoreWord) {
          final (low, high) =
              _halves[op.value] ?? (op.value, add(ShiftRightI64(op.value, 32)));
          held[slot] = low;
          held[upper] = high;
        } else {
          final (low, high) = _halves[id] = (now(slot), now(upper));
          if (_copies.contains(id)) continue;
          final placed = add(ShiftLeftI64(high, add(ConstI64(32))));
          out.add((id, OrI64(add(ZeroExtendI32(low)), placed)));
        }
      } else if (op is StoreWord) {
        held[slot] = width == .word
            ? _copied[op.value] ?? op.value
            : width == .word32
            ? _extended[op.value] ?? _copied[op.value] ?? op.value
            : _insert(now(slot), op.value, shift, width, add);
      } else if (width == .word || _low.contains(id)) {
        out.add((id, CopyI64(_copied[id] = now(slot))));
      } else {
        out.add((id, _extract(now(slot), shift, width, add)));
      }
    }
    held.forEach((slot, value) => _left[(block.id, slot)] = value);
    return out;
  }

  WordOp _extract(
    ValueId word,
    int shift,
    AccessWidth width,
    ValueId Function(WordOp) add,
  ) {
    final bits = width.bytes * 8;
    if (shift + bits == 64) return ShiftRightI64(word, shift);
    final low = shift == 0 ? word : add(ShiftRightI64(word, shift));
    return width == .word32
        ? ZeroExtendI32(low)
        : AndI64(low, add(ConstI64((1 << bits) - 1)));
  }

  ValueId _insert(
    ValueId word,
    ValueId value,
    int shift,
    AccessWidth width,
    ValueId Function(WordOp) add,
  ) {
    final part = add(_extract(value, 0, width, add));
    final placed = shift == 0
        ? part
        : add(ShiftLeftI64(part, add(ConstI64(shift))));
    final mask = ((1 << width.bytes * 8) - 1) << shift;
    return add(OrI64(add(AndI64(word, add(ConstI64(~mask)))), placed));
  }

  /// Drops what writes bytes that are written again before anything reads them,
  /// or that nothing reads until the function [returns].
  List<(ValueId, WordOp)> _withoutLostWrites(
    List<(ValueId, WordOp)> definitions,
    bool returns,
  ) {
    final kept = <(ValueId, WordOp)>[], changed = <_Slot, bool>{};
    for (final d in definitions.reversed) {
      if (_range(d.$2) case ((final space, final at), final width)) {
        final bytes = [for (var i = 0; i < width.bytes; i++) (space, at + i)];
        final writes = d.$2 is StoreWord;
        if (writes && !bytes.any((b) => changed[b] ?? !returns)) continue;
        for (final b in bytes) {
          changed[b] = !writes;
        }
      }
      kept.add(d);
    }
    return kept.reversed.toList();
  }

  /// What [_found] still asks for comes from the ways into its block.
  void _settle() {
    final pending = _found.keys.toList();
    while (pending.isNotEmpty) {
      final (block, slot) = pending.removeLast();
      (_given[block] ??= []).add((_found[(block, slot)]!, slot));
      for (final from in _ways[block] ?? const <BlockId>[]) {
        if (_left.containsKey((from, slot)) ||
            _found.containsKey((from, slot))) {
          continue;
        }
        _found[(from, slot)] = _fresh();
        pending.add((from, slot));
      }
    }
    _join();
  }

  ValueId _leaves(BlockId block, _Slot slot) =>
      _left[(block, slot)] ?? _found[(block, slot)]!;

  void _join() {
    for (var again = true; again;) {
      again = false;
      _given.forEach((block, given) {
        final ways = _ways[block] ?? const <BlockId>[];
        for (final (id, slot) in given) {
          if (_same.containsKey(id)) continue;
          final values = {for (final from in ways) _last(_leaves(from, slot))}
            ..remove(id);
          if (values.length != 1) continue;
          _same[id] = values.single;
          again = true;
        }
      });
    }
  }

  ValueId _last(ValueId v) {
    var at = v;
    while (_same.containsKey(at)) {
      at = _same[at]!;
    }
    return at;
  }

  BasicBlock<WordOp> _finished(
    BasicBlock<WordOp> block,
    List<(ValueId, WordOp)> definitions,
  ) {
    final given = _given[block.id] ?? const [];
    final isFirst = block.id == _blocks.first.id;
    Iterable<(ValueId, _Slot)> joined(BlockId id) =>
        (_given[id] ?? const []).where((g) => !_same.containsKey(g.$1));
    return BasicBlock(
      block.id,
      [
        ...block.parameters,
        if (!isFirst)
          for (final (id, _) in joined(block.id)) id,
      ],
      [
        // Nothing has written these bytes yet.
        if (isFirst)
          for (final (id, _) in given) (id, ConstI64(0)),
        for (final (id, _) in given)
          if (_same.containsKey(id)) (id, CopyI64(_last(id))),
        ...definitions,
      ],
      block.end.mapEdges(
        (edge) => Edge(edge.block, [
          ...edge.arguments,
          for (final (_, slot) in joined(edge.block))
            _last(_leaves(block.id, slot)),
        ]),
      ),
      cold: block.cold,
    );
  }
}

/// Drops the values that nothing uses.
List<BasicBlock<WordOp>> _withoutUnused(List<BasicBlock<WordOp>> blocks) {
  final uses = <ValueId, int>{}, pure = <ValueId, WordOp>{};
  for (final b in blocks) {
    for (final (id, op) in b.definitions) {
      if (op.effects.result != .none && op.effects.writes.isEmpty) {
        pure[id] = op;
      }
      for (final v in op.inputs) {
        uses[v] = (uses[v] ?? 0) + 1;
      }
    }
    for (final v in b.end.inputs) {
      uses[v] = (uses[v] ?? 0) + 1;
    }
  }
  final pending = [...pure.keys.where((id) => !uses.containsKey(id))];
  final unused = {...pending};
  while (pending.isNotEmpty) {
    for (final v in pure[pending.removeLast()]!.inputs) {
      final left = uses[v] = uses[v]! - 1;
      if (left == 0 && pure.containsKey(v)) {
        unused.add(v);
        pending.add(v);
      }
    }
  }
  return [
    for (final b in blocks)
      BasicBlock(
        b.id,
        b.parameters,
        b.definitions.where((d) => !unused.contains(d.$1)),
        b.end,
        cold: b.cold,
      ),
  ];
}
