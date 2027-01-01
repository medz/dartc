part of '../dartc_object.dart';

/// Writes numbers in groups of seven bits, the lowest first. All but the last
/// group of one have the top bit.
final class _CodeWriter() {
  final _out = BytesBuilder();

  Uint8List get bytes => _out.toBytes();

  void _number(int value) {
    var rest = value;
    for (; rest >>> 7 != 0; rest >>>= 7) {
      _out.addByte(rest & 0x7f | 0x80);
    }
    _out.addByte(rest);
  }

  /// A number that can be less than zero, whose sign goes last.
  void _signed(int value) => _number(value << 1 ^ value >> 63);

  void _all<T>(Iterable<T> values, void Function(T) write) {
    _number(values.length);
    values.forEach(write);
  }

  void _text(String text) => _all(text.codeUnits, _number);

  void fragment(Fragment f) {
    assert(!f._continues, 'Only its place in a program makes one go on.');
    _text(f.symbol);
    _number(f.code.length);
    _out.add(f.code);
    final symbols = {for (final r in f.relocations) r.symbol}.toList();
    _all(symbols, _text);
    _all(f.relocations, (r) {
      _number(r.offset);
      _number(r.kind.index);
      _number(symbols.indexOf(r.symbol));
      _signed(r.addend);
    });
    _all(f.safepoints, (p) {
      _number(p.offset);
      _all(p.slots, _signed);
      _all(p.registers, _number);
      _all(p.saved.entries, (e) {
        _number(e.key);
        _signed(e.value);
      });
    });
    _all(f.loops, (span) {
      _number(span.$1);
      _number(span.$2);
    });
    _all([?f.exit], (exit) {
      _number(exit.$1);
      _signed(exit.$2);
    });
    _all(f.frames, (frame) {
      _number(frame.start);
      _number(frame.end);
      _all(frame.steps, _step);
    });
  }

  /// All [fragments], and what the lines of their calls share: each only once.
  List<Object> fragments(
    List<Fragment> fragments,
    PackedLine Function(Object line) pack,
  ) {
    final lines = <Object, int>{};
    _all(fragments, (f) {
      fragment(f);
      _all(f.lines, (call) {
        final (shared, number) = pack(call.line);
        _number(call.offset << 1 | (call.isNoted ? 1 : 0));
        _number(lines.putIfAbsent(shared, () => lines.length));
        _signed(number);
      });
    });
    return lines.isEmpty ? const [] : .unmodifiable(lines.keys);
  }

  void _step(FrameStep step) {
    final (kind, numbers) = switch (step) {
      PushStep(:final register) => (0, [register]),
      AllocateStep(:final bytes) => (1, [bytes]),
      VectorStep(:final register, :final offset) => (2, [register, offset]),
      SaveStep(:final first, :final offset, :final moved) => (
        3,
        [first, offset, moved],
      ),
      RecordStep(:final offset) => (4, [offset]),
      TouchStep() => (5, const <int>[]),
    };
    _number(step.end);
    _number(kind);
    numbers.forEach(_signed);
    if (step is SaveStep) _number((step.second ?? -1) + 1);
  }
}

/// Reads what a [_CodeWriter] wrote.
final class _CodeReader(final Uint8List _bytes) {
  var _at = 0;

  int _number() {
    var value = 0, shift = 0;
    while (true) {
      final byte = _bytes[_at++];
      value |= (byte & 0x7f) << shift;
      if (byte < 0x80) return value;
      shift += 7;
    }
  }

  int _signed() {
    final value = _number();
    return value >>> 1 ^ -(value & 1);
  }

  List<int> _numbers() => [for (var i = _number(); i > 0; i--) _number()];

  String _text() => String.fromCharCodes(_numbers());

  Fragment fragment(String Function(String symbol) named) {
    final symbol = named(_text()), length = _number(), start = _at;
    _at += length;
    final code = Uint8List.sublistView(_bytes, start, _at);
    final symbols = [for (var i = _number(); i > 0; i--) named(_text())];
    return Fragment._(
      symbol,
      code.asUnmodifiableView(),
      .unmodifiableOf([
        for (var i = _number(); i > 0; i--)
          Relocation(
            _number(),
            RelocationKind.values[_number()],
            symbols[_number()],
            _signed(),
          ),
      ]),
      [
        for (var i = _number(); i > 0; i--)
          Safepoint(
            _number(),
            [for (var i = _number(); i > 0; i--) _signed()],
            registers: _numbers(),
            saved: {for (var i = _number(); i > 0; i--) _number(): _signed()},
          ),
      ],
      loops: [for (var i = _number(); i > 0; i--) (_number(), _number())],
      exit: _number() == 0 ? null : (_number(), _signed()),
      frames: [
        for (var i = _number(); i > 0; i--)
          CodeFrame(_number(), _number(), [
            for (var i = _number(); i > 0; i--) _step(),
          ]),
      ],
    );
  }

  List<Fragment> fragments(
    List<Object> lines,
    Object Function(PackedLine line) open,
  ) => [
    for (var i = _number(); i > 0; i--)
      fragment(Fragment._asNamed)._withLines([
        for (var i = _number(); i > 0; i--)
          switch (_number()) {
            final at => (
              offset: at >> 1,
              line: open((lines[_number()], _signed())),
              isNoted: at.isOdd,
            ),
          },
      ]),
  ];

  FrameStep _step() {
    final end = _number(), kind = _number();
    if (kind == 5) return TouchStep(end);
    final first = _signed();
    if (kind == 0) return PushStep(end, first);
    if (kind == 1) return AllocateStep(end, first);
    if (kind == 4) return RecordStep(end, first);
    final offset = _signed();
    if (kind == 2) return VectorStep(end, first, offset);
    final moved = _signed(), second = _number();
    return SaveStep(
      end,
      first,
      second: second == 0 ? null : second - 1,
      offset: offset,
      moved: moved,
    );
  }
}
