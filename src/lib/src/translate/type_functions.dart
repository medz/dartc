import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/source.dart';

import 'builder.dart';
import 'classes.dart';
import 'closure.dart';
import 'conversions.dart';
import 'scope.dart';
import 'type_table.dart';

/// The functions for closures of each class that the runtime calls [name].
final class _ClosureTable(
  final String name,
  final HirValue Function(FunctionBuilder builder, Closure closure) build,
) {
  late final selector = HirSelector(name, const [], .reference);
  final entries = <HirClass, HirFunction>{};
}

final class _IndexColumn(final HirElement element, final HirConstObject data) {
  HirValue load(FunctionBuilder builder, HirValue array, HirValue index) {
    final offset = element.size == 1
        ? index
        : builder.add(
            HirIntBinary(.multiply, index, builder.add(HirConst(element.size))),
          );
    return builder.add(HirLoadElement(element, array, offset));
  }
}

/// Makes the functions that tell the runtime about the program's types.
final class TypeFunctions(
  final ProgramScope _scope,
  final SourceUnit _unit,
  final ClassTable _classes,
  final TypeTable _types,
) {
  /// Gives the type of an object.
  final HirSelector typeOf = HirSelector('typeOf', const [], .reference);
  final _typeOf = <HirClass, HirFunction>{};
  final _named = <String, HirFunction>{};
  var _typedClasses = 0, _typedClosures = 0;

  /// The immutable arrays of class names and supertype argument descriptors.
  HirClass? tableClass;

  /// The immutable integer columns of the supertype table.
  HirClass? supertypeIndexClass;

  /// What tells something about functions that are values.
  late final _ofFunctions = [
    _ClosureTable('receiverOf', _receiverOf),
    _ClosureTable('typesOf', _typesOf),
    _texts('functionName', (closure) => closure.text),
    _texts('calledName', (closure) => closure.name),
  ];

  /// What gives [text]. Functions with type arguments give that of the function
  /// that got them.
  _ClosureTable _texts(String name, String Function(Closure closure) text) {
    late final _ClosureTable table;
    return table = _ClosureTable(name, (builder, closure) {
      final part = closure.part;
      if (part == null) return builder.add(_scope.text(text(closure)));
      final inner = builder.add(HirLoad(part.function, builder.inputs.single));
      return builder.call(HirVirtualCall(table.selector, inner, const []))!;
    });
  }

  /// What the selectors call, by class.
  Map<HirSelector, Map<HirClass, HirFunction>> get dispatch => {
    if (_named.containsKey(typeOf.name)) typeOf: _typeOf,
    for (final table in _ofFunctions)
      if (_named.containsKey(table.name)) table.selector: table.entries,
  };

  final functions = <HirFunction>[];
  final _constants = <HirConstObject?, HirFunction>{};
  HirFunction? _identity;

  /// What calls functions of C after collections, and as the isolate ends, if
  /// anything does.
  HirFunction? _finalizeNative, finalizeAll;

  /// Has functions of C called after collections and as the isolate ends.
  void addNativeFinalizers(HirFunction Function(String) runtime) {
    _finalizeNative ??= runtime('finalizeNative');
    finalizeAll ??= runtime('finalizeAll');
  }

  /// The function that the runtime calls [name].
  HirFunction named(String name) => _named.putIfAbsent(name, () {
    final table = _ofFunctions.where((table) => table.name == name);
    final function = switch (name) {
      _ when name == 'typeOf' || table.isNotEmpty => HirFunction(
        name,
        const [.reference],
        .reference,
        false,
      ),
      'findSupertype' => HirFunction(
        name,
        const [.integer, .integer],
        .integer,
        false,
      ),
      'afterCollection' ||
      'beforeEnd' => HirFunction(name, const [], null, false),
      'functionNumber' ||
      'recordNumber' ||
      'futureNumber' => HirFunction(name, const [], .integer, false),
      _ => HirFunction(name, const [.integer], .reference, false),
    };
    if (function.parameters case [.reference]) {
      final selector = name == 'typeOf' ? typeOf : table.single.selector;
      _define(function, (builder) {
        final [object] = builder.inputs;
        final result = builder.call(HirVirtualCall(selector, object, const []));
        builder.end(HirReturn(result));
      });
    }
    return function;
  });

  void _define(HirFunction function, void Function(FunctionBuilder) build) {
    final builder = FunctionBuilder(_unit, function, const []);
    build(builder);
    builder.finish();
    functions.add(function);
  }

  /// Adds entries for new classes. Returns whether there were any.
  bool update(List<InterfaceElement> classes, List<Closure> closures) {
    var changed = false;
    if (_named.containsKey(typeOf.name)) {
      while (_typedClasses < classes.length) {
        final class_ = classes[_typedClasses++];
        _typeOf[_classes.classOf(class_)] = _entry(class_.displayName, (
          builder,
        ) {
          if (class_ == _scope.recordClass) {
            final type = HirCall(_scope.runtime('recordType'), builder.inputs);
            return builder.call(type)!;
          }
          if (class_.typeParameters.isEmpty) {
            return _types.value(builder, _toldType(class_))!;
          }
          // Tests of generic objects ask often, so the type is made once.
          builder.setReceiver(builder.inputs.single, _scope.levelOf(class_));
          final arguments = class_.thisType.typeArguments;
          return builder.call(
            HirCall(_scope.runtime('interfaceType'), [
              builder.add(HirConst(_types.numberOf(class_))),
              _types.listValue(builder, arguments)!,
            ]),
          )!;
        });
        changed = true;
      }
      while (_typedClosures < closures.length) {
        final closure = closures[_typedClosures++];
        _typeOf[closure.class_] = _entry(
          closure.class_.name,
          closure.typeValue,
        );
        changed = true;
      }
    }
    for (final table in _ofFunctions) {
      if (!_named.containsKey(table.name)) continue;
      for (var i = table.entries.length; i < closures.length; i++) {
        final closure = closures[i];
        table.entries[closure.class_] = _entry(
          '${table.name} ${closure.class_.name}',
          (builder) => table.build(builder, closure),
        );
        changed = true;
      }
    }
    return changed;
  }

  HirValue _receiverOf(FunctionBuilder builder, Closure closure) {
    final object = builder.inputs.single;
    if (closure.part case final part?) {
      return builder.add(HirLoad(part.function, object));
    }
    // Others without types stand for themselves, which only they equal.
    if (!closure.isTearOff) {
      return closure.types == null ? object : builder.add(HirNull());
    }
    final receiver = closure.leading(builder, object).single;
    return Conversions(_scope, builder).coerce(receiver, .reference);
  }

  HirValue _typesOf(FunctionBuilder builder, Closure closure) => builder.add(
    closure.types == null
        ? HirNull()
        : HirLoad(closure.types!, builder.inputs.single),
  );

  /// The type of objects of [class_], which can be the only class of those of
  /// another one that programs know.
  static InterfaceType _toldType(InterfaceElement class_) {
    final provider = class_.library.typeProvider;
    if (!class_.library.isDartCore) return class_.thisType;
    return switch (class_.name) {
      '_Mint' => provider.intType,
      '_Double' => provider.doubleType,
      '_OneByteString' || '_TwoByteString' => provider.stringType,
      _ => class_.thisType,
    };
  }

  HirFunction _entry(
    String name,
    HirValue Function(FunctionBuilder builder) build,
  ) {
    final function = HirFunction(
      'type of $name',
      const [.reference],
      .reference,
      false,
    );
    final builder = FunctionBuilder(_unit, function, const []);
    final result = build(builder);
    builder
      ..end(HirReturn(result))
      ..finish();
    if (function.blocks.length == 1) {
      switch (function.entry.instructions) {
        case [] when result == builder.inputs.single:
          if (_identity case final previous?) return previous;
          _identity = function;
        case [final value]
            when value == result && (value is HirStatic || value is HirNull):
          final key = value is HirStatic ? value.object : null;
          if (_constants[key] case final previous?) return previous;
          _constants[key] = function;
      }
    }
    functions.add(function);
    return function;
  }

  /// Makes the functions left, now that all classes in types are known.
  void finish() {
    for (final MapEntry(key: name, value: function) in _named.entries) {
      switch (name) {
        case 'functionNumber' || 'recordNumber' || 'futureNumber':
          _define(function, (builder) {
            final number = _types.numberOf(switch (name) {
              'recordNumber' => _scope.recordClass.interfaces.single.element,
              'futureNumber' => _scope.futureClass,
              _ => _scope.functionClass,
            });
            builder.end(HirReturn(builder.add(HirConst(number))));
          });
        case 'afterCollection' || 'beforeEnd':
          _define(function, (builder) {
            final finalize = name == 'beforeEnd'
                ? finalizeAll
                : _finalizeNative;
            if (finalize != null) builder.call(HirCall(finalize, const []));
            builder.end(HirReturn());
          });
      }
    }
    final classes = _types.classes;
    if (_named['findSupertype'] case final function?) {
      _supertypes(function, classes);
    }
    if (_named['className'] case final function?) {
      _lookup(function, [
        for (final class_ in classes) _scope.text(_nameOf(class_)).object,
      ]);
    }
  }

  void _supertypes(HirFunction search, List<InterfaceElement> classes) {
    final rows = <SupertypeRow, int>{};
    int indexOf(SupertypeRow row) =>
        rows.putIfAbsent(row, () => rows.length + 1);
    final heads = [
      // Discovering a supertype can append another class to the same list.
      for (var i = 0; i < classes.length; i++)
        _types.supertypeHead(classes[i], indexOf),
    ];
    _findSupertype(search, heads, rows.keys);
    if (_named['supertypeArguments'] case final lookup?) {
      final pool = <HirConstObject, int>{};
      final indexes = [
        0,
        for (final row in rows.keys)
          switch (row.arguments) {
            final object? => pool.putIfAbsent(object, () => pool.length + 1),
            null => 0,
          },
      ];
      _define(lookup, (builder) {
        if (pool.isEmpty) {
          builder.end(HirReturn(builder.add(HirNull())));
          return;
        }
        final column = _supertypeIndex(indexes);
        final row = builder.inputs.single;
        final index = column.load(
          builder,
          builder.add(HirStatic(column.data)),
          row,
        );
        final arguments = _referenceAt(builder, [null, ...pool.keys], index);
        builder.end(HirReturn(arguments));
      });
    }
  }

  void _findSupertype(
    HirFunction function,
    List<int> heads,
    Iterable<SupertypeRow> rows,
  ) => _define(function, (builder) {
    final zero = builder.add(HirConst(0));
    if (rows.isEmpty) {
      builder.end(HirReturn(zero));
      return;
    }
    final [owner, wanted] = builder.inputs;
    final headColumn = _supertypeIndex(heads);
    final numberColumn = _supertypeIndex([
      0,
      for (final row in rows) row.number,
    ]);
    final tailColumn = _supertypeIndex([0, for (final row in rows) row.tail]);
    final head = headColumn.load(
      builder,
      builder.add(HirStatic(headColumn.data)),
      owner,
    );
    final numbers = builder.add(HirStatic(numberColumn.data));
    final tails = builder.add(HirStatic(tailColumn.data));
    final loop = builder.continuation(const [.integer]);
    builder.jump(loop, head);
    final row = builder.enter(loop)!;
    builder.branch(
      builder.add(HirCompare(.equal, row, zero)),
      () => builder.end(HirReturn(zero)),
      () {
        final number = numberColumn.load(builder, numbers, row);
        builder.branch(
          builder.add(HirCompare(.equal, number, wanted)),
          () => builder.end(HirReturn(row)),
          () => builder.jump(loop, tailColumn.load(builder, tails, row)),
        );
      },
    );
  });

  _IndexColumn _supertypeIndex(List<int> values) {
    final class_ = supertypeIndexClass ??= HirClass(
      'supertype indexes',
      null,
      const [],
      .bytes,
    );
    final bits = values.reduce((a, b) => a > b ? a : b).bitLength;
    final element = switch (bits) {
      <= 8 => HirElement.uint8,
      <= 16 => HirElement.uint16,
      <= 32 => HirElement.uint32,
      _ => HirElement.int64,
    };
    final bytes = [
      for (final value in values)
        for (var shift = 0; shift < element.size * 8; shift += 8)
          (value >>> shift) & 255,
    ];
    return _IndexColumn(element, HirConstObject(class_, const {}, bytes));
  }

  HirValue _referenceAt(
    FunctionBuilder builder,
    List<HirConstObject?> entries,
    HirValue index,
  ) {
    final target = tableClass ??= HirClass(
      'type metadata',
      null,
      const [],
      .references,
    );
    final table = builder.add(
      HirStatic(HirConstObject(target, const {}, entries)),
    );
    return builder.add(HirLoadElement(.reference, table, index));
  }

  void _lookup(HirFunction function, List<HirConstObject?> entries) =>
      _define(function, (builder) {
        final entry = entries.firstOrNull;
        final value = entries.length < 2
            ? builder.add(entry == null ? HirNull() : HirStatic(entry))
            : _referenceAt(builder, entries, builder.inputs.single);
        builder.end(HirReturn(value));
      });

  /// What [class_] is called, as those that implement a class of the SDK are
  /// not seen.
  static String _nameOf(InterfaceElement class_) {
    final name = class_.displayName;
    return switch ('${class_.library.uri}') {
      'dart:core' => switch (name) {
        '_Mint' => 'int',
        '_Double' => 'double',
        '_OneByteString' || '_TwoByteString' => 'String',
        '_GrowableList' || '_List' || '_ImmutableList' => 'List',
        _ => name,
      },
      'dart:async' => name == '_Future' ? 'Future' : name,
      'dart:typed_data' => switch (_typedData.firstMatch(name)) {
        null => name,
        final match => '${match[1] ?? match[2]}List',
      },
      _ => name,
    };
  }

  /// The names of the classes of typed data that is not part of other.
  static final _typedData = RegExp(
    r'^_(?:((?:Int|Uint|Float)[0-9x]+(?:Clamped)?)List'
    r'|External((?:Int|Uint|Float)[0-9x]+(?:Clamped)?)Array)$',
  );
}
