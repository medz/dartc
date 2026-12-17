import 'dart:typed_data';

import 'package:dartc_compiler/native.dart' show ManagedHeap;
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';

import 'boxes.dart';
import 'dispatch.dart';

/// The object holding the program's global variables.
const globalsSymbol = ManagedHeap.bindings;

/// For each class, the type that decides by class that its objects are of.
const _sealedSymbol = '.sealed';

/// What the names of the bits of tests of types start with.
const typeTestsPrefix = '.is.';

/// Where the first global variable is. References come before all others.
const firstGlobal = 8;

/// Objects that exist from the start of the program.
final class StaticData(
  final HirModule module,
  final ObjectLayout _layout,
  final LirModule output,
) {
  final _constants = <HirConstObject, String>{};
  final _tests = <HirTypeTest, ClassTest>{};
  int _sparseTests = 0;
  final _testBytes = <Uint8List>[];
  final _offsets = <HirGlobal, int>{};

  late final List<HirGlobal> _globals = [
    ...module.globals.where((global) => global.type == .reference),
    ...module.globals.where((global) => global.type != .reference),
  ];

  this {
    for (final (i, global) in _globals.indexed) {
      _offsets[global] = firstGlobal + i * 8;
      global.place?.call(_offsets[global]!);
    }
    if (_globals.isNotEmpty) {
      final words = _Words(firstGlobal + _globals.length * 8);
      for (final global in _globals) {
        _set(words, _offsets[global]!, global.initial);
      }
      output.addObject(words.build(globalsSymbol, isolated: true));
    }
  }

  /// Where it is found which classes pass [test].
  ClassTest test(HirTypeTest test) => _tests.putIfAbsent(test, () {
    final passing = module.tests[test]!;
    if (passing.isEmpty) return ClassRange(0, 0);
    var first = _layout.classes.length, last = -1;
    for (final class_ in passing) {
      final number = _layout.numberOf(class_)!;
      if (number < first) first = number;
      if (number > last) last = number;
    }
    if (last - first + 1 == passing.length) {
      return ClassRange(first, passing.length);
    }
    final index = _sparseTests++, bit = index % 8;
    if (bit == 0) {
      output.stable.add(_testSymbol(_testBytes.length));
      _testBytes.add(Uint8List(_layout.classes.length));
    }
    final bytes = _testBytes.last, mask = 1 << bit;
    for (final class_ in passing) {
      bytes[_layout.numberOf(class_)!] |= mask;
    }
    return TestBit(_testSymbol(index ~/ 8), bit);
  });

  static String _testSymbol(int number) => '$typeTestsPrefix$number';

  /// The tables that tests read, once the program's functions are lowered.
  List<LirData> get tables => [
    for (final (i, bytes) in _testBytes.indexed) LirData(_testSymbol(i), bytes),
  ];

  /// The number of globals that hold references.
  int get rootCount =>
      module.globals.where((global) => global.type == .reference).length;

  int offsetOf(HirGlobal global) => _offsets[global]!;

  /// The symbol of an object that has, after a word, for each class the type
  /// of [HirModule.sealedTypes] that its objects are of, or null.
  late final String sealedTypes = () {
    final words = _Words(8 + _layout.classes.length * 8);
    module.sealedTypes.forEach((type, test) {
      final passing = module.tests[test]!, symbol = constant(type);
      for (final class_ in passing) {
        words.references[8 + _layout.numberOf(class_)! * 8] = symbol;
      }
    });
    output.addObject(words.build(_sealedSymbol));
    return _sealedSymbol;
  }();

  /// The bits of the reference that [object] is, if it is an integer that needs
  /// no object.
  int? bitsOf(HirConstObject object) => object.target == module.integers
      ? BoxLowering.bitsOf(object.fields.values.single! as int)
      : null;

  /// The symbol of [object].
  String constant(HirConstObject object) => _constants.putIfAbsent(object, () {
    final HirConstObject(:target, :fields, :elements) = object;
    final elementBytes = target.elements == .references ? 8 : 1;
    final words = _Words(
      _layout.sizeOf(target) + (elements?.length ?? 0) * elementBytes,
    );
    words.data.setUint32(
      ManagedHeap.format.tag,
      _layout.numberOf(target)!,
      .little,
    );
    fields.forEach((field, value) {
      _set(words, _layout.offsetOf(field), value);
    });
    if (elements != null) {
      words.data.setInt64(ManagedHeap.format.count, elements.length, .little);
    }
    for (final (i, element) in (elements ?? const []).indexed) {
      if (target.elements == .references) {
        _set(words, ManagedHeap.format.payload + i * 8, element);
      } else {
        words.data.setUint8(ManagedHeap.format.payload + i, element as int);
      }
    }
    final symbol = '.const.${_constants.length}';
    // Those it refers to took their numbers already.
    output.addObject(words.build(symbol, isDartConstant: true));
    return symbol;
  });

  void _set(_Words words, int offset, Object? value) {
    switch (value) {
      case HirConstObject():
        if (bitsOf(value) case final bits?) {
          words.data.setInt64(offset, bits, .little);
        } else {
          words.references[offset] = constant(value);
        }
      case int():
        words.data.setInt64(offset, value, .little);
      case double():
        words.data.setFloat64(offset, value, .little);
      case bool():
        words.data.setInt64(offset, value ? 1 : 0, .little);
      default:
        break;
    }
  }

  ManagedHeap heap(bool everyAllocation, String? suspended) {
    int slot(HirClass c, HirObserver role) =>
        c.fields.indexed.singleWhere((p) => p.$2.observer == role).$1;
    return ManagedHeap(
      {
        for (final (tag, c) in _layout.classes.indexed)
          if (c != null)
            tag: .new(
              c.fields.length,
              [
                for (final (i, field) in c.fields.indexed)
                  if (field.type == .reference && !field.isWeak) i,
              ],
              stride: switch (c.elements) {
                null => 0,
                .references => 8,
                .bytes => 1,
              },
              weak: switch (c.weakness) {
                null => null,
                .references => .reference(slot(c, .target)),
                .properties => .property(slot(c, .key), slot(c, .value)),
                .entries => .attachment(
                  target: slot(c, .target),
                  detach: slot(c, .detach),
                  owner: slot(c, .owner),
                  callback: slot(c, .callback),
                  token: slot(c, .token),
                  charge: slot(c, .charge),
                ),
              },
            ),
      },
      roots: .new(
        globals: rootCount == 0 ? null : globalsSymbol,
        first: firstGlobal,
        count: rootCount,
        suspended: suspended,
      ),
      integerTag: module.integers == null
          ? null
          : _layout.numberOf(module.integers!),
      everyAllocation: everyAllocation,
    );
  }
}

final class _Words(int bytes) {
  final ByteData data = ByteData(bytes);
  final Map<int, String> references = {};

  LirStatic build(
    String name, {
    bool isDartConstant = false,
    bool isolated = false,
  }) => LirStatic(
    name,
    data.buffer.asUint8List(),
    references: references,
    isDartConstant: isDartConstant,
    isolated: isolated,
  );
}
