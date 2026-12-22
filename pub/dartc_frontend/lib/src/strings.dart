part of '../dartc_frontend.dart';

/// Members of String, and of the view of its units that `codeUnits` gives.
/// The view needs only its owner. No list identity or mutable list operations
/// are available through it.
extension on _Builder {
  ValueId _units(ValueId text) => _define(StringLength(text, _tags.wide));

  _Typed? _stringProperty(_Typed receiver, String name) {
    final text = receiver.word;
    return switch (name) {
      'length' => _integer(_units(text)),
      'isEmpty' => _boolean(_define(_isZero(_units(text)))),
      'isNotEmpty' => _boolean(_define(IntLess(_literal(0), _units(text)))),
      'codeUnits' when receiver.kind == _Value.string => .of(
        _Value.units,
        text,
      ),
      _ => null,
    };
  }

  void _stringBounds(MirOp test) =>
      _require(_define(test), .range, 'RangeError', cold: true);

  _Typed _unit(ValueId text, ValueId index) {
    _stringBounds(IntBelow(index, _units(text)));
    return _integer(_define(StringUnit(text, index, _tags.wide)));
  }

  /// [String indexing](https://github.com/medz/dartc/blob/3edd276e172a8afaf4b1258893dcf00277bc60c2/src/sdk/std/lib/core/string.dart#L192-L224)
  /// returns one unit, even when that splits a surrogate pair.
  _Typed _unitText(ValueId text, ValueId index) {
    _stringBounds(IntBelow(index, _units(text)));
    return _slice(text, index, _define(IntAdd(index, _literal(1))));
  }

  /// `codeUnitAt` and `substring`.
  /// [Arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13051-L13057)
  /// are all evaluated before checking the half-open interval.
  _Typed _stringCall(ValueId text, String name, List<_Argument> args) {
    final intType = element.library.typeProvider.intType;
    ValueId position(_Typed value) =>
        _as(_checked(intType, value), _Value.integer).word;
    final start = position(args.first.value);
    if (name == 'codeUnitAt') return _unit(text, start);
    final length = _units(text);
    var end = length;
    if (args.length == 2) {
      final last = args.last.value, absent = _isNull(last);
      end = last.kind == _Value.nullValue
          ? length
          : absent == null
          ? position(last)
          : _choose(
              absent,
              () => _integer(length),
              () => _integer(position(_present(last, intType))),
            ).word;
    }
    // Unsigned start <= end <= length also excludes both negative bounds.
    _stringBounds(_not(IntBelow(end, start)));
    if (end != length) _stringBounds(_not(IntBelow(length, end)));
    return _slice(text, start, end);
  }

  _Typed _slice(ValueId text, ValueId start, ValueId end) => .of(
    _Value.string,
    _define(
      StaticCall(sliceString, [
        text,
        start,
        end,
      ], signature: stringSignatures[sliceString]!),
    ),
  );
}
