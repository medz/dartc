part of '../dartc_frontend.dart';

/// A constant's fields in layout order. A referenced constant takes the
/// place of a raw word at final link. No entry points into the mutable heap.
typedef ConstantData = ({
  int tag,
  String? text,
  List<({int bits, String? reference})> fields,
});

typedef _Word = ({int bits, String? reference});

_Word _bits(int value) => (bits: value, reference: null);
_Word _address(String symbol) => (bits: 0, reference: symbol);
int _doubleBits(double n) => (ByteData(8)..setFloat64(0, n)).getInt64(0);

/// Intern immutable data by class and field identity. Children already
/// have a canonical index, so one lookup never compares a whole subtree.
/// [Constant objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12590-L12606)
final class _Constants() {
  final data = <String, ConstantData>{};
  final _keys = <(int, String), String>{};

  // A constant can reach the same evaluated child by many paths.
  // Visit that child once. Distinct expressions still use the structural
  // key in add, including the exact bits of each numeric field.
  final objects = Map<DartObject, _Word>.identity();

  String add(int tag, List<_Word> fields, {String? text}) {
    final key = text ?? fields.map((v) => v.reference ?? v.bits).join(',');
    return _keys.putIfAbsent((tag, key), () {
      final symbol = 'dartc.constant.${data.length}';
      data[symbol] = (tag: tag, text: text, fields: fields);
      return symbol;
    });
  }
}

extension on LibraryMir {
  ConstantReference _string(String text) {
    final tags = _generalTags;
    final wide = text.codeUnits.any((u) => u > 0xff);
    return ConstantReference(
      _constants.add(wide ? tags.wide : tags.narrow, const [], text: text),
      text: text,
    );
  }

  String _enumConstant(FieldElement field) {
    final owner = field.enclosingElement as EnumElement;
    final cls = _objects.of(owner);
    if (cls.fields.isNotEmpty) throw const _OutsideSlice();
    return _constants.add(cls.tag, [_bits(owner.constants.indexOf(field))]);
  }

  /// Preserve the variable's declared representation, including singletons
  /// and the low bits of a small integer in a general field.
  _Word _constantField(DartObject value, _Kind kind) {
    if (value.isNull) return _bits(0);
    if (value.toStringValue() case final text?) {
      return _address(_string(text).symbol);
    }
    final general = kind == _Value.managed;
    if (value.toBoolValue() case final flag?) {
      if (!general) return _bits(flag ? 1 : 0);
      _generalScalars.add(.boolean);
      return _bits(flag ? trueWord : falseWord);
    }
    if (value.toIntValue() case final n?) {
      if (!general) return _bits(n);
      _generalScalars.add(.integer);
      if ((n << 1) >> 1 == n) return _bits((n << 1) | 1);
      return _address(_constants.add(_generalTags.integer, [_bits(n)]));
    }
    if (value.toDoubleValue() case final n?) {
      final bits = _bits(_doubleBits(n));
      if (!general) return bits;
      _generalScalars.add(.floating);
      return _address(_constants.add(_generalTags.floating, [bits]));
    }
    final type = value.type;
    if (type is! InterfaceType || type.typeArguments.isNotEmpty) {
      throw const _OutsideSlice();
    }
    final c = _objects.of(type.element);
    if (general) _generalClasses.add(c);
    if (c.element is EnumElement) {
      if (value.variable
          case FieldElement(isEnumConstant: true) && final field) {
        return _address(_enumConstant(field));
      }
      throw const _OutsideSlice();
    }
    return _constants.objects.putIfAbsent(value, () => _instanceData(c, value));
  }

  _Word _instanceData(_Class c, DartObject value) {
    final fields = <_Word>[];
    final names = <String>{};
    for (final field in c.fields.keys) {
      // The constant evaluator exposes fields by name, so a shadowed
      // superclass field cannot be recovered unambiguously.
      if (!names.add(field.name!)) throw const _OutsideSlice();
      final data = value.getField(field.name!);
      if (data == null) throw const _OutsideSlice();
      fields.add(_constantField(data, _objects.fieldKind(field)!));
    }
    return _address(_constants.add(c.tag, fields));
  }
}

extension on _Builder {
  ValueId _constant(DartObject? value, _Kind? kind) {
    if (value == null || kind == null || !_representable(kind)) {
      throw const _OutsideSlice();
    }
    if (value.isNull) return _define(NullLiteral());
    if (value.toStringValue() case final text?) return _stringConstant(text);
    final word = sources._constantField(value, kind);
    if (word.reference case final symbol?) {
      return _define(ConstantReference(symbol));
    }
    return _define(IntLiteral(word.bits));
  }
}
