part of '../dartc_frontend.dart';

/// The two halves of sixteen bytes, as the libraries hold them.
final _halves = _Record(2, const [], const [_Value.floating, _Value.floating]);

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
