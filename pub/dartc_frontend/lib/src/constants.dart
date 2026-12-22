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
    final cls = _objects.at(owner.thisType);
    if (cls.fields.isNotEmpty) throw const _OutsideSlice();
    _objects.created.add(cls);
    return _constants.add(cls.tag, [_bits(owner.constants.indexOf(field))]);
  }

  /// The words of [value] in the lanes of a field of [kind].
  List<_Word> _constantField(DartObject value, _Kind kind) {
    if (kind is _Record) {
      final (:positional, :named) = value.toRecordValue()!;
      final fields = [
        ...positional,
        for (final f in kind.type.namedFields) named[f.name]!,
      ];
      return [
        for (final (i, f) in fields.indexed)
          ..._constantField(f, kind.fields[i]),
      ];
    }
    if (kind is! _Numbers) return [_constantWord(value, kind)];
    final (lane, bits) = switch ((value.toIntValue(), value.toDoubleValue())) {
      (final n?, _) => (_Numbers.integerLane, n),
      (_, final n?) => (_Numbers.floatingLane, _doubleBits(n)),
      _ => (_Numbers.nullLane, 0),
    };
    return [_bits(lane), _bits(bits)];
  }

  /// Preserve the variable's declared representation, including singletons
  /// and the low bits of a small integer in a general field.
  _Word _constantWord(DartObject value, _Kind kind) {
    if (value.isNull) return _bits(0);
    if (value.toStringValue() case final text?) {
      return _address(_string(text).symbol);
    }
    final general = kind == _Value.managed;
    if (value.toBoolValue() case final flag?) {
      if (kind == _Value.boolean) return _bits(flag ? 1 : 0);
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
    return _constantObject(_constantClass(value), value, general: general);
  }

  _Class _constantClass(DartObject value) {
    final type = value.type;
    if (type is! InterfaceType) throw const _OutsideSlice();
    return _objects.at(type);
  }

  _Word _constantObject(_Class c, DartObject value, {bool general = false}) {
    if (general) _generalInstances = _generalInstances.union(c.kind);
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
    _objects.created.add(c);
    final fields = <_Word>[];
    final names = <String>{};
    for (final MapEntry(key: field, value: (:kind, slot: _, size: _, type: _))
        in c.fields.entries) {
      // The constant evaluator exposes fields by name, so a shadowed
      // superclass field cannot be recovered unambiguously.
      if (!names.add(field.name!)) throw const _OutsideSlice();
      final data = value.getField(field.name!);
      if (data == null) throw const _OutsideSlice();
      fields.addAll(_constantField(data, kind));
    }
    return _address(_constants.add(c.tag, fields));
  }
}

extension on _Builder {
  /// A constant has the kind of its value, whatever its variable declares.
  _Typed _constant(DartObject? value) {
    if (value == null) throw const _OutsideSlice();
    if (value.isNull) return _null;
    if (value.toBoolValue() case final flag?) return _flag(flag);
    if (value.toIntValue() case final n?) return _number(n);
    if (value.toDoubleValue() case final n?) return _double(n);
    if (!executable) throw const _OutsideSlice();
    if (value.toStringValue() case final text?) return _text(text);
    final c = sources._constantClass(value);
    final word = sources._constantObject(c, value);
    return .of(c.kind, _define(ConstantReference(word.reference!)));
  }

  _Typed _enumValue(FieldElement field) => .of(
    objects.at((field.enclosingElement as EnumElement).thisType).kind,
    _define(ConstantReference(sources._enumConstant(field))),
  );
}
