import '../declarations.dart';
import '../headers.dart';
import '../ids.dart';
import '../program.dart';
import '../types.dart';

/// What the type of a field in the memory of C has to be marked with.
enum _Mark(final String kinds) {
  integer('an integer'),
  floating("'Float' or 'Double'"),
  boolean("'Bool'"),
  none(''),
}

/// Finds structs and unions whose fields `dart:ffi` can not lay out as C does.
/// [Struct](https://api.dart.dev/stable/dart-ffi/Struct-class.html)
final class NativeRules(final Program _program) {
  Types get _types => _program.types;
  Headers get _headers => _program.headers;
  Declarations get _declarations => _program.declarations;

  void check(ClassId id) {
    if (!_headers.isInMemoryOfC(id)) return;
    _checkPacking(id);
    var isEmpty = true;
    for (final member in _declarations.inside(id)) {
      if (_declarations.isStatic(member)) continue;
      final isExternal = _declarations.modifiers(member).has(.external);
      if (_declarations.kind(member) == .variable) {
        if (!isExternal) {
          _declarations.fail(member, 'A field in the memory of C is external.');
        }
        _checkField(member);
      } else if (!isExternal || _declarations.kind(member) != .function) {
        continue;
      }
      isEmpty = false;
    }
    if (isEmpty) {
      _declarations.fail(id, 'A struct or union of C has at least one field.');
    }
  }

  void _checkPacking(ClassId id) {
    for (final (i, value) in _program.annotations.of(id).indexed) {
      final type = _program.constants.typeOf(value);
      if (_headers.foreignName(type) != 'Packed') continue;
      if (!const {1, 2, 4, 8, 16}.contains(_field(value, 'memberAlignment'))) {
        _program.annotations.fail(
          id,
          i,
          'Fields are packed to 1, 2, 4, 8 or 16 bytes.',
        );
      }
    }
  }

  int? _field(ConstantId value, String name) {
    final all = _program.constants.constants;
    final field = _fieldOf(value, name);
    return all.kind(field) == .integer ? all.integerOf(field) : null;
  }

  ConstantId _fieldOf(ConstantId value, String name) {
    final id = _types.classOf(_program.constants.typeOf(value));
    final field = _declarations
        .inside(id)
        .firstWhere(
          (member) =>
              _declarations.kind(member) == .variable &&
              _program.names.text(_declarations.name(member)) == name,
        );
    return _program.constants.constants.fieldOf(value, field);
  }

  void _checkField(DeclarationId field) {
    final type = _program.members.erased(_program.members.typeOf(field));
    if (_headers.foreignName(type) == 'Array') return _checkArray(field, type);
    final mark = _markFor(type);
    if (mark == null) {
      _declarations.fail(
        field,
        "A field of C does not have the type '${_program.texts.of(type)}'.",
      );
    }
    final marks = [
      for (final (i, value) in _program.annotations.of(field).indexed)
        if (_markOf(_program.constants.typeOf(value)) case final found?)
          (i, found),
    ];
    if (marks.isEmpty && mark != .none) {
      _declarations.fail(field, 'An annotation has to give ${mark.kinds}.');
    }
    for (final (i, (at, found)) in marks.indexed) {
      if (i == 0 && found == mark && mark != .none) continue;
      _program.annotations.fail(
        field,
        at,
        mark == .none
            ? 'No type of C belongs in front of this field.'
            : 'The type of C has to be ${mark.kinds} here.',
      );
    }
  }

  /// What a field of the type [type] has to be marked with, or null if it can
  /// not be in the memory of C.
  _Mark? _markFor(TypeId type) => switch (_types.kind(type)) {
    .interface when type == _core('int') => .integer,
    .interface when type == _core('double') => .floating,
    .interface when type == _core('bool') => .boolean,
    .interface
        when _headers.foreignName(type) == 'Pointer' ||
            _headers.isInMemoryOfC(_types.classOf(type)) =>
      .none,
    _ => null,
  };

  TypeId _core(String name) => _types.interface(_program.coreClass(name));

  /// What the class of an annotation says of the field behind it. The base
  /// classes of `dart:ffi` say nothing that a field can be.
  _Mark? _markOf(TypeId type) => switch (_headers.foreignName(type)) {
    'Float' || 'Double' => .floating,
    'Bool' => .boolean,
    'Int8' ||
    'Int16' ||
    'Int32' ||
    'Int64' ||
    'Uint8' ||
    'Uint16' ||
    'Uint32' ||
    'Uint64' => .integer,
    _ when _isIntegerOfAbi(type) => .integer,
    'Void' || 'NativeType' || 'Opaque' || 'Handle' => .none,
    _ => null,
  };

  bool _isIntegerOfAbi(TypeId type) =>
      _types.kind(type) == .interface &&
      _headers.foreignName(_headers.superclassOf(_types.classOf(type))) ==
          'AbiSpecificInteger';

  void _checkArray(DeclarationId field, TypeId type) {
    final sizes = [
      for (final (i, value) in _program.annotations.of(field).indexed)
        if (_headers.foreignName(_program.constants.typeOf(value)) ==
            '_ArraySize')
          (i, value),
    ];
    if (sizes.length != 1) {
      _declarations.fail(field, 'An array of C says once how long it is.');
    }
    final (at, size) = sizes.single;
    final (counts, isVariable) = _dimensionsOf(size);
    var element = type, depth = 0;
    for (; _headers.foreignName(element) == 'Array'; depth++) {
      element = _types.arguments(element).single;
    }
    if (depth != counts.length) {
      _program.annotations.fail(field, at, 'The array has $depth dimensions.');
    }
    if (counts.skip(isVariable ? 1 : 0).any((count) => count < 1) ||
        isVariable && counts.first < 0) {
      _program.annotations.fail(
        field,
        at,
        'An array of C has at least one element.',
      );
    }
    if (!_isElement(element)) {
      _declarations.fail(
        field,
        "'${_program.texts.of(element)}' has no size in C.",
      );
    }
  }

  bool _isElement(TypeId type) => switch (_headers.foreignName(type)) {
    'Pointer' => true,
    'Struct' || 'Union' => false,
    _ =>
      _types.kind(type) == .interface &&
          (_headers.isInMemoryOfC(_types.classOf(type)) ||
              switch (_markOf(type)) {
                null || .none => false,
                _ => true,
              }),
  };

  /// How many elements each dimension has, and whether only the program knows
  /// how many the first one has.
  (List<int>, bool) _dimensionsOf(ConstantId size) {
    final all = _program.constants.constants;
    final list = _fieldOf(size, 'dimensions');
    final variable = _field(size, 'variableDimension');
    final counts = all.kind(list) == .list
        ? [?variable, for (final one in all.itemsOf(list)) all.integerOf(one)]
        : [for (var i = 1; i <= 5; i++) ?_field(size, 'dimension$i')];
    return (counts, variable != null);
  }
}
