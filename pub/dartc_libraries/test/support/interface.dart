import 'dart:io';

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_sources/dartc_sources.dart' show StandardLibraries;
import 'package:dartc_syntax/dartc_syntax.dart';

/// The file with the lines of the public interface that dart:[name] promises.
File interfaceOf(String name) => File('interface/$name.txt');

/// What [declared] lacks of [promised] and adds to it.
List<String> differences(List<String> promised, List<String> declared) => [
  for (final line in promised.toSet().difference(declared.toSet()))
    'lacks $line',
  for (final line in declared.toSet().difference(promised.toSet()))
    'adds $line',
];

/// Describes the public interfaces of the libraries of a program.
final class Interfaces(final Program _program) {
  Declarations get _declarations => _program.declarations;
  Headers get _headers => _program.headers;
  Types get _types => _program.types;
  late final _texts = _program.texts;

  static final _public = {
    for (final name in StandardLibraries.public) 'dart:$name',
  };

  /// The public interface of [library], with a line for each declaration and
  /// member, in an order that no edit changes. A field is described by its
  /// accessors, and a member that a public supertype declares alike is left
  /// out, since a program cannot tell where else it comes from.
  List<String> linesOf(Library library) =>
      [for (final id in _program.scopes.givenBy(library)) ..._describe(id)]
        ..sort();

  Iterable<String> _describe(DeclarationId id) {
    final name = _nameOf(id);
    return switch (_declarations.kind(id)) {
      .extension => [
        '$name: extension${_variables(id)} on ${_type(_headers.extendedBy(id))}',
        for (final member in _declarations.inside(id))
          if (_isPublicName(member))
            for (final slot in _slotsOf(member))
              _member(name, member, _typeOf(member), slot),
      ],
      // Types that no source can describe.
      .alias when const {'Never', 'dynamic'}.contains(name) => [name],
      .alias => [
        '$name: typedef${_variables(id)} '
            '${_type(_headers.typeOf(id, _headers.thisArguments(id)))}',
      ],
      final kind when kind.isClass => _class(name, ClassId(id.index)),
      _ => [
        for (final slot in _slotsOf(id))
          _member('', id, _typeOf(id), slot).substring(1),
      ],
    };
  }

  // Classes.

  Iterable<String> _class(String name, ClassId id) {
    final library = _declarations.libraryOf(id), type = _headers.thisType(id);
    return [
      '$name: ${_header(id)}',
      for (final constructor in _constructorsOf(id))
        '$name.${_program.names.text(constructor)}: '
            '${_constructor(id, constructor, library)}',
      for (final (key, member) in _membersOf(id))
        if (_line(name, type, key, member) case final line
            when !_isInherited(id, key, line))
          line,
      for (final member in _declarations.inside(id))
        if (_isMember(member) &&
            _declarations.isStatic(member) &&
            _isPublicName(member))
          for (final slot in _slotsOf(member))
            _member(name, member, _typeOf(member), slot),
    ];
  }

  /// The names of the constructors that a program can call, which are none of an
  /// enum but its factories. Nothing outside its library can extend a final
  /// class, so that an abstract one cannot be constructed.
  List<NameId> _constructorsOf(ClassId id) {
    final modifiers = _declarations.modifiers(id);
    if (_declarations.kind(id) == .mixin) return const [];
    final declared = [
      for (final member in _declarations.inside(id))
        if (_declarations.kind(member) == .constructor) member,
    ];
    final isClosed =
        _declarations.kind(id) == .enumeration ||
        modifiers.has(Modifiers.abstract) && modifiers.has(.isFinal);
    return [
      if (declared.isEmpty && !isClosed) NameId.unnamed,
      for (final member in declared)
        if (_isPublicName(member) &&
            (!isClosed || _declarations.modifiers(member).has(.factory)))
          _declarations.name(member),
    ];
  }

  String _constructor(ClassId id, NameId name, Library library) {
    final members = _program.members;
    final declared = members.constructorOf(id, name, library);
    return [
      if (members.isConst(id, name, library)) 'const ',
      if (declared != .none && _declarations.modifiers(declared).has(.factory))
        'factory ',
      _function(declared, members.constructorType(id, name, library)),
    ].join();
  }

  /// The members of the instances of [id] and what each is found by.
  Iterable<(int, DeclarationId)> _membersOf(ClassId id) sync* {
    final keys = <int>{};
    for (final type in _around(id)) {
      final owner = _types.classOf(type);
      for (final member in _declarations.inside(owner)) {
        if (!_isMember(member) ||
            _declarations.isStatic(member) ||
            !_isPublicName(member)) {
          continue;
        }
        for (final slot in _slotsOf(member)) {
          final key = _declarations.keyOf(
            _declarations.name(member),
            _declarations.libraryOf(id),
            slot,
          );
          if (keys.add(key)) yield (key, _program.members.find(id, key));
        }
      }
    }
  }

  List<TypeId> _around(ClassId id) => [
    // The type of the language that stands for it has no members.
    if (id != _headers.futureOr) _headers.thisType(id),
    ..._headers.supertypesOf(id),
  ];

  bool _isMember(DeclarationId id) =>
      _declarations.kind(id) == .function ||
      _declarations.kind(id) == .variable ||
      _declarations.kind(id) == .constant ||
      _declarations.kind(id) == .enumValues;

  /// Whether a public supertype of [id] declares the member of [key] with the
  /// same [line].
  bool _isInherited(ClassId id, int key, String line) =>
      _headers.supertypesOf(id).any((type) {
        final owner = _types.classOf(type);
        if (!_isPublic(owner)) return false;
        final own = _declarations.find(owner, key);
        final name = line.substring(0, line.indexOf('.'));
        return own != .none &&
            !_declarations.isStatic(own) &&
            _line(name, type, key, own) == line;
      });

  String _line(String name, TypeId type, int key, DeclarationId member) =>
      _member(
        name,
        member,
        _program.members.typeFound(type, key, member),
        Slot.values[key & 3],
      );

  String _header(ClassId id) {
    final modifiers = _declarations.modifiers(id);
    // A private supertype is not a promise, so the public ones that it brings
    // stand for it.
    final supertypes = {
      for (final type in _headers.supertypesOf(id))
        if (_isPublic(_types.classOf(type)) &&
            _types.classOf(type) != _headers.object)
          _type(type),
    }.toList()..sort();
    final isFinal = modifiers.has(.isFinal);
    return [
      if (_declarations.kind(id) == .classLike) ...[
        if (modifiers.has(Modifiers.abstract | .sealed) && !isFinal) 'abstract',
        if (modifiers.has(.base)) 'base',
        if (modifiers.has(.interface)) 'interface',
        if (isFinal) 'final',
        if (modifiers.has(.sealed)) 'sealed',
        if (modifiers.has(.mixin)) 'mixin',
      ],
      '${switch (_declarations.kind(id)) {
        .classLike => 'class',
        .enumeration => 'enum',
        .mixin => 'mixin',
        _ => 'extension type',
      }}${_variables(id)}',
      if (supertypes.isNotEmpty) 'is ${supertypes.join(', ')}',
    ].join(' ');
  }

  // Members.

  /// What reads and what sets the variable or accessor [id].
  Iterable<Slot> _slotsOf(DeclarationId id) {
    final modifiers = _declarations.modifiers(id);
    if (_declarations.kind(id) != .variable) {
      return [modifiers.has(.setter) ? .set : .get];
    }
    final isSet =
        !modifiers.has(Modifiers.isFinal | .isConst) ||
        modifiers.has(.late) && !modifiers.has(.isConst) && _isUnset(id);
    return [.get, if (isSet) .set];
  }

  bool _isUnset(DeclarationId id) =>
      _declarations.fileOf(id).tree.rightNode(_declarations.nodeOf(id)).isNone;

  String _member(String owner, DeclarationId id, TypeId type, Slot slot) {
    final modifiers = _declarations.modifiers(id);
    final name = _nameOf(id),
        start = _declarations.isStatic(id) ? 'static ' : '';
    if (slot == .set) {
      return '$owner.$name=: ${start}set void (${_type(type)})';
    }
    if (_declarations.isMethod(id)) {
      return '$owner.$name: $start${_function(id, type)}';
    }
    final isConstant =
        _declarations.kind(id) != .function &&
        (_declarations.kind(id) != .variable || modifiers.has(.isConst));
    final value = isConstant
        ? ' = ${_constant(_program.constants.of(id))}'
        : '';
    return '$owner.$name: ${start}get ${_type(_result(type))}$value';
  }

  TypeId _typeOf(DeclarationId id) => _program.members.typeOf(id);

  /// The text of the function [id] with the [type] that it has here.
  String _function(DeclarationId id, TypeId type) {
    final variables = id == .none
        ? const <TypeId>[]
        : _headers.thisArguments(id);
    final shape = _types.shapeOf(
      variables.isEmpty ? type : _types.instantiate(type, variables),
    );
    return '${_type(_result(shape.result))} '
        '${id == .none ? '' : _variables(id)}'
        '${_parameters(shape, id)}';
  }

  /// The types of the parameters of [shape], with the names of those that a
  /// call names, and the default values that [id] declares.
  String _parameters(FunctionShape shape, DeclarationId id) {
    final values = id == .none ? const <int, String>{} : _defaultsOf(id);
    String valued(String text, int name) =>
        values[name] == null ? text : '$text = ${values[name]}';
    final positional = [
      for (var i = 0; i < shape.positionalCount; i++)
        valued(_type(shape.positional(i)), i),
    ];
    final named = [
      for (var i = 0; i < shape.namedCount; i++)
        if (shape.named(i) case NamedType(
          :final name,
          :final type,
          :final isRequired,
        ))
          valued(
            '${isRequired ? 'required ' : ''}${_type(type)} '
            '${_program.names.text(name)}',
            name.index + 1 << 8,
          ),
    ]..sort();
    final optional = positional.skip(shape.required);
    return '(${[...positional.take(shape.required), if (optional.isNotEmpty) '[${optional.join(', ')}]', if (named.isNotEmpty) '{${named.join(', ')}}'].join(', ')})';
  }

  /// The default values that [id] declares, by the place of a parameter, or by
  /// a larger number for its name.
  Map<int, String> _defaultsOf(DeclarationId id) {
    final file = _declarations.fileOf(id), tree = file.tree;
    final right = tree.rightPlace(_declarations.nodeOf(id));
    final list = _declarations.kind(id) == .constructor
        ? ConstructorParts(right).parameters(tree)
        : FunctionParts(right).parameters(tree);
    final reader = _headers.readerOf(id), found = <int, String>{};
    for (var i = 0; i < tree.count(list); i++) {
      final node = tree.itemNode(list, i);
      final parts = ParameterParts(tree.rightPlace(node));
      final value = parts.byDefault(tree);
      if (value.isNone) continue;
      final constant = ConstantExpressions(
        _program.constants,
        id,
        _program.constants.bodyOf(id),
        isContext: true,
      ).valueOf(value);
      final modifiers = parts.modifiers(tree), isNamed = modifiers.has(.named);
      final name = reader.argumentName(tree.leftName(node), modifiers);
      found[isNamed ? name.index + 1 << 8 : i] = _constant(constant);
    }
    return found;
  }

  // Types and values.

  String _type(TypeId type) => _texts.of(_headers.expand(type));

  /// The type parameters that [id] declares.
  String _variables(DeclarationId id) {
    final (first, count) = _headers.variablesOf(id);
    if (count == 0) return '';
    return '<${[for (var i = 0; i < count; i++)
      if (VariableId(first.index + i) case final variable) '${_program.names.text(_types.nameOf(variable))}'
            '${_types.writtenBoundOf(variable) != _headers.objectOrNull ? ' extends ${_type(_types.boundOf(variable))}' : ''}'].join(', ')}>';
  }

  /// The first public supertype stands for a private class.
  TypeId _result(TypeId type) {
    if (_types.kind(type) != .interface) return type;
    final id = _types.classOf(type);
    if (!_program.names.isPrivate(_declarations.name(id))) return type;
    return _headers
            .supertypesOf(id)
            .where(
              (type) =>
                  _isPublic(_types.classOf(type)) &&
                  _types.classOf(type) != _headers.object,
            )
            .map((above) => _headers.supertypeOf(type, _types.classOf(above)))
            .firstOrNull ??
        type;
  }

  /// The value of a scalar or String. Another object shows only its class, and
  /// one of a private class only that it is private.
  String _constant(ConstantId value) {
    final constants = _program.constants.constants;
    switch (constants.kind(value)) {
      case .nullValue:
        return 'null';
      case .falseValue:
        return 'false';
      case .trueValue:
        return 'true';
      case .integer:
        return '${constants.integerOf(value)}';
      case .floating:
        return '${constants.floatOf(value)}';
      case .text:
        return "'${constants.textOf(value)}'";
      default:
        final type = _program.constants.typeOf(value);
        return _types.kind(type) == .interface &&
                !_isPublic(_types.classOf(type))
            ? 'private'
            : _type(type);
    }
  }

  String _nameOf(DeclarationId id) =>
      _program.names.text(_declarations.name(id));

  bool _isPublicName(DeclarationId id) =>
      !_program.names.isPrivate(_declarations.name(id));

  /// Whether a program can name [id].
  bool _isPublic(DeclarationId id) =>
      _isPublicName(id) &&
      switch ('${_declarations.libraryOf(id).uri}') {
        // The parts of a Dart SDK that its libraries share.
        'dart:_internal' => false,
        'dart:_http' => _nameOf(id) != 'ServerSocketBase',
        // dart:typed_data and dart:isolate export all their public classes.
        'dart:typed_data/views.dart' || 'dart:isolate/internal.dart' => true,
        final uri => _public.contains(uri),
      };
}
