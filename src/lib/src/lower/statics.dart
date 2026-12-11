import 'dart:collection';
import 'dart:typed_data';

import 'package:dartc_compiler/heap.dart' show ClassKinds, Objects;
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';

import 'boxes.dart';
import 'dispatch.dart';

/// The object holding the program's global variables.
const globalsSymbol = '.globals';

/// What the collector needs to know of each class.
const classTableSymbol = '.classes';

/// For each class, the type that decides by class that its objects are of.
const _sealedSymbol = '.sealed';

/// What the names of the bits of tests of types start with.
const typeTestsPrefix = '.is.';

/// Where the first global variable is. References come before all others.
const firstGlobal = 8;

/// Objects that exist from the start of the program.
final class StaticData(final HirModule module, final ObjectLayout _layout) {
  final _constants = <HirConstObject, String>{};
  final _objects = <LirStatic>[];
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
    }
    if (_globals.isNotEmpty || module.allocate != null) {
      final words = _Words(firstGlobal + _globals.length * 8);
      for (final global in _globals) {
        _set(words, _offsets[global]!, global.initial);
      }
      _objects.add(words.build(globalsSymbol, isolated: true));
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
    if (bit == 0) _testBytes.add(Uint8List(_layout.classes.length));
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

  /// Every object, once the program's functions are lowered.
  List<LirStatic> get objects => _objects;

  /// The number of globals that hold references.
  int get rootCount =>
      module.globals.where((global) => global.type == .reference).length;

  int offsetOf(HirGlobal global) => _offsets[global]!;

  /// The symbol of an object that has, after a word, for each class the type
  /// of [HirModule.sealedTypes] that its objects are of, or null.
  late final String sealedTypes = () {
    final words = _Words(8 + _layout.classes.length * 8);
    words.data.setUint32(Objects.flagsOffset, Objects.fixedFlag, .little);
    module.sealedTypes.forEach((type, test) {
      final passing = module.tests[test]!, symbol = constant(type);
      for (final class_ in passing) {
        words.references[8 + _layout.numberOf(class_)! * 8] = symbol;
      }
    });
    _objects.add(words.build(_sealedSymbol));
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
    words.data
      ..setUint32(Objects.classOffset, _layout.numberOf(target)!, .little)
      ..setUint32(Objects.flagsOffset, Objects.fixedFlag, .little);
    fields.forEach((field, value) {
      _set(words, _layout.offsetOf(field), value);
    });
    if (elements != null) {
      words.data.setInt64(Objects.lengthOffset, elements.length, .little);
    }
    for (final (i, element) in (elements ?? const []).indexed) {
      if (target.elements == .references) {
        _set(words, Objects.elementsOffset + i * 8, element);
      } else {
        words.data.setUint8(Objects.elementsOffset + i, element as int);
      }
    }
    final symbol = '.const.${_constants.length}';
    // Those it refers to took their numbers already.
    _objects.add(words.build(symbol, isDartConstant: true));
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

  /// For each class, where its record is; then each record: the number of
  /// references in fields that it keeps, its kind, their offsets, and those of
  /// other fields if it is weak.
  ///
  /// The word of the kind also has bit 7 set for arrays of bytes, and the size
  /// of the fields above bit 8, for copying objects.
  LirData classTable() {
    final words = <int>[], starts = <int>[];
    final offsets = HashMap<List<int>, int>(
      hashCode: Object.hashAll,
      equals: (a, b) {
        if (a.length != b.length) return false;
        for (var i = 0; i < a.length; i++) {
          if (a[i] != b[i]) return false;
        }
        return true;
      },
    );
    for (final class_ in _layout.classes) {
      // A number that no class has holds nothing.
      final record = class_ == null ? [0, ClassKinds.plain] : _record(class_);
      starts.add(
        offsets.putIfAbsent(record, () {
          final start = (_layout.classes.length + words.length) * 4;
          words.addAll(record);
          return start;
        }),
      );
    }
    return LirData(
      classTableSymbol,
      Uint32List.fromList([...starts, ...words]).buffer.asUint8List(),
    );
  }

  List<int> _record(HirClass class_) {
    final kept = [
      for (final field in class_.fields)
        if (field.type == .reference && !field.isWeak) field,
    ];
    final weakness = class_.weakness;
    final fields = [
      ...kept,
      if (weakness != null)
        for (final field in class_.fields)
          if (!kept.contains(field)) field,
    ];
    final kind = switch (weakness) {
      .references => ClassKinds.references,
      .properties => ClassKinds.properties,
      .entries => ClassKinds.entries,
      .queues => ClassKinds.queues,
      null when class_.elements == .references => ClassKinds.arrays,
      null => ClassKinds.plain,
    };
    final bytes = class_.elements == .bytes ? ClassKinds.bytesFlag : 0;
    return [
      kept.length,
      kind | bytes | _layout.sizeOf(class_) << ClassKinds.sizeShift,
      for (final field in fields) _layout.offsetOf(field),
    ];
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
