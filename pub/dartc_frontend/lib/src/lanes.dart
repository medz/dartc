part of '../dartc_frontend.dart';

/// The two halves of sixteen bytes, as the libraries hold them.
final _halves = _Record(2, const [], const [_Value.floating, _Value.floating]);

/// The sixteen bytes of an object of [cls], one of the classes of lanes, where a
/// field or a variable holds them in its own words. Whoever reads them gets the
/// object, which mostly nothing needs then.
final class _Lanes(final _Class cls) implements _Kind {
  /// [kind], with the lanes in its own words where it always has some.
  static _Kind within(_Kind kind) => switch (kind) {
    _Late(:final value) => _Late(within(value)),
    _Instances(nullable: false, classes: [final cls], types: [])
        when cls.element.isLanes =>
      _Lanes(cls),
    _ => kind,
  };

  @override
  List<Lane> get lanes => _halves.lanes;

  @override
  String get key => 'lanes of ${cls.element.name}';

  @override
  bool operator ==(Object other) => other is _Lanes && other.cls == cls;

  @override
  int get hashCode => cls.hashCode;
}

/// Whether the word at [lane] of a value of [kind] is the second of lanes.
bool _isUpper(_Kind kind, int lane) => switch (kind) {
  _Lanes() => lane == 1,
  _Late(:final value, :final _flagged) => _isUpper(
    value,
    _flagged ? lane - 1 : lane,
  ),
  _ => false,
};

/// What some functions of `primitives.dart` compute from the same lanes of two
/// operands.
const _laneArithmetic = <String, (LaneArithmetic, AccessWidth)>{
  'addSingles': (.addFloating, .word32),
  'subtractSingles': (.subtractFloating, .word32),
  'multiplySingles': (.multiplyFloating, .word32),
  'divideSingles': (.divideFloating, .word32),
  'equalSingles': (.equalFloating, .word32),
  'lessSingles': (.lessFloating, .word32),
  'atMostSingles': (.lessOrEqualFloating, .word32),
  'addDoubles': (.addFloating, .word),
  'subtractDoubles': (.subtractFloating, .word),
  'multiplyDoubles': (.multiplyFloating, .word),
  'divideDoubles': (.divideFloating, .word),
  'lessDoubles': (.lessFloating, .word),
  'addInts': (.add, .word32),
  'subtractInts': (.subtract, .word32),
  'equalInts': (.equal, .word32),
  'greaterInts': (.greater, .word32),
  'andLanes': (.and, .word),
  'orLanes': (.or, .word),
  'xorLanes': (.xor, .word),
};

extension on _Builder {
  /// [value] as an expression gives it: an object for lanes.
  _Typed _outOfWords(_Typed value) {
    final kind = value.kind;
    if (kind is! _Lanes) return value;
    final object = _allocate(kind.cls), type = kind.cls.type;
    _toFields(object, 0, value, size: kind.lanes.length);
    return _Typed(kind.cls.kind, [object], type, type);
  }

  ValueId _lanesOf(_Typed halves) {
    final [low, high] = _as(halves, _halves).lanes;
    return _define(JoinedHalves(low, high));
  }

  _Typed _halvesOf(ValueId lanes) => _Typed(_halves, [
    for (final i in [0, 1]) _define(HalfOf(lanes, i)),
  ]);

  _Typed _lanesPrimitive(String name, List<_Typed> args) {
    ValueId lanes([int i = 0]) => _lanesOf(args[i]);
    ValueId word(int i) => _as(args[i], _Value.integer).word;
    if (name == 'signsOfSingles' || name == 'signsOfDoubles') {
      final AccessWidth width = name == 'signsOfDoubles' ? .word : .word32;
      return _integer(_define(SignsOf(width, lanes())));
    }
    final op = switch (name) {
      'rootSingles' => LanesRoot(.word32, lanes()),
      'rootDoubles' => LanesRoot(.word, lanes()),
      'lowDoubles' => DoublesOf(lanes(), upper: false),
      'highDoubles' => DoublesOf(lanes(), upper: true),
      'singlesOf' => SinglesOf(lanes()),
      'shiftInts' => ShiftedLanes(.left, lanes(), word(1)),
      'shiftIntsRight' => ShiftedLanes(.rightSigned, lanes(), word(1)),
      'shiftBitsRight' => ShiftedLanes(.right, lanes(), word(1)),
      'chooseBits' => ChosenLanes(lanes(), lanes(1), lanes(2)),
      'shuffleLanes' => ShuffledLanes(lanes(), lanes(1), word(2)),
      _ => switch (_laneArithmetic[name]) {
        (final operation, final width) => LanesArithmetic(
          operation,
          width,
          lanes(),
          lanes(1),
        ),
        null => throw const _OutsideSlice(),
      },
    };
    return _halvesOf(_define(op));
  }
}
