import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'ids.dart';
import 'types.dart';

/// Writes types as programs do.
final class TypeTexts(
  final Names _names,
  final Types _types,
  final Declarations _declarations,
) {
  /// How many type parameters each function type around has.
  final _around = <int>[];

  String of(TypeId type) => switch (_types.kind(type)) {
    .none => 'nothing',
    .dynamicType => 'dynamic',
    .voidType => 'void',
    .never => 'Never',
    .nullType => 'Null',
    .unknown => '_',
    .interface =>
      _names.text(_declarations.name(_types.classOf(type))) +
          _list(_types.arguments(type)),
    .alias =>
      _names.text(_declarations.name(_types.aliasOf(type))) +
          _list(_types.aliasArguments(type)),
    .futureOr => 'FutureOr<${of(_types.partOf(type))}>',
    .nullable => '${of(_types.partOf(type))}?',
    .variable => _names.text(_types.nameOf(_types.variableOf(type))),
    .promoted =>
      '${_names.text(_types.nameOf(_types.variableOf(type)))} & '
          '${of(_types.promotionOf(type))}',
    .bound => _boundName(
      _around.length - 1 - _types.depthOf(type),
      _types.indexOf(type),
    ),
    .function => _function(_types.shapeOf(type)),
    .record => _record(type),
  };

  String _list(List<TypeId> types) =>
      types.isEmpty ? '' : '<${types.map(of).join(', ')}>';

  /// A name for a type parameter of a function type, which has lost its own:
  /// `A`, `B`, and so on, over all function types around.
  String _boundName(int level, int index) {
    var number = index;
    for (var i = 0; i < level; i++) {
      number += _around[i];
    }
    return number < 26 ? String.fromCharCode(0x41 + number) : 'T${number - 26}';
  }

  String _function(FunctionShape shape) {
    final count = shape.variableCount;
    if (count > 0) _around.add(count);
    final level = _around.length - 1, required = shape.required;
    final variables = [
      for (var i = 0; i < count; i++)
        switch (of(shape.bound(i))) {
          'Object?' || 'Object??' => _boundName(level, i),
          final bound => '${_boundName(level, i)} extends $bound',
        },
    ];
    final positional = [
      for (var i = 0; i < shape.positionalCount; i++) of(shape.positional(i)),
    ];
    final parameters = [
      ...positional.take(required),
      if (required < positional.length)
        '[${positional.skip(required).join(', ')}]',
      if (shape.namedCount > 0)
        _named([for (var i = 0; i < shape.namedCount; i++) shape.named(i)]),
    ];
    final text =
        '${of(shape.result)} Function'
        '${count == 0 ? '' : '<${variables.join(', ')}>'}'
        '(${parameters.join(', ')})';
    if (count > 0) _around.removeLast();
    return text;
  }

  String _named(List<NamedType> named) {
    final texts = [
      for (final NamedType(:name, :type, :isRequired) in named)
        (_names.text(name), of(type), isRequired),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return '{${[for (final (name, type, isRequired) in texts) '${isRequired ? 'required ' : ''}$type $name'].join(', ')}}';
  }

  String _record(TypeId type) {
    final positional = _types.positionalFields(type);
    final count = _types.namedFields(type);
    final fields = [
      for (var i = 0; i < positional; i++) of(_types.typeAt(type, i)),
      if (count > 0)
        _named([for (var i = 0; i < count; i++) _types.namedField(type, i)]),
    ];
    final comma = positional == 1 && count == 0 ? ',' : '';
    return '(${fields.join(', ')}$comma)';
  }
}
