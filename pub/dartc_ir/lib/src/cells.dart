part of '../mir.dart';

/// Words outside every object: cells of a frame and library variables.
sealed class CellOp() extends MirOp {
  @override
  CellOp _reading(ValueId Function(ValueId) use) => switch (this) {
    ReadCell o => ReadCell(use(o.area), o.slot),
    WriteCell o => WriteCell(use(o.area), o.slot, use(o.value)),
    NewCells() || ReadBinding() => this,
    WriteBinding o => WriteBinding(o.word, use(o.value), isUpper: o.isUpper),
  };

  @override
  Object get form => switch (this) {
    NewCells(:final count) => (NewCells, count),
    ReadCell(:final slot) => (ReadCell, slot),
    WriteCell(:final slot) => (WriteCell, slot),
    ReadBinding(:final word) => (ReadBinding, word),
    WriteBinding(:final word) => (WriteBinding, word),
  };

  @override
  Effects get effects => switch (this) {
    NewCells() => .local,
    ReadCell() => const Effects(reads: [.cells]),
    WriteCell() => const Effects(writes: [.cells], result: .none),
    ReadBinding() => const Effects(reads: [.variables]),
    WriteBinding() => const Effects(writes: [.variables], result: .none),
  };
}

/// Cells of the frame.
final class NewCells(final int count) extends CellOp;

final class ReadCell(final ValueId area, final int slot) extends CellOp;

final class WriteCell(final ValueId area, final int slot, final ValueId value)
    extends CellOp;

/// A word of a library or static variable in the current isolate. The
/// collector starts from the [traced] ones.
final class const BindingWord(
  final Declaration getter,
  final int lane, {
  required final bool traced,
}) {
  @override
  bool operator ==(Object other) =>
      other is BindingWord &&
      other.lane == lane &&
      other.traced == traced &&
      other.getter == getter;

  @override
  int get hashCode => getter.hashCode + lane;
}

final class ReadBinding(final BindingWord word) extends CellOp;

/// One that [isUpper] is as with [WriteField].
final class WriteBinding(
  final BindingWord word,
  final ValueId value, {
  final bool isUpper = false,
}) extends CellOp;

/// Records, whose words never change.
sealed class RecordOp() extends MirOp {
  @override
  RecordOp _reading(ValueId Function(ValueId) use) => switch (this) {
    ConstructRecord o => ConstructRecord(o.fields.map(use)),
    ProjectRecord o => ProjectRecord(use(o.record), o.index),
  };

  @override
  Object get form => switch (this) {
    ConstructRecord(:final fields) => (ConstructRecord, fields.length),
    ProjectRecord(:final index) => (ProjectRecord, index),
  };

  @override
  Effects get effects => switch (this) {
    ConstructRecord() => .local,
    ProjectRecord() => .none,
  };
}

/// Field values in positional then named order, after source-order evaluation.
final class ConstructRecord(Iterable<ValueId> fields) extends RecordOp {
  final List<ValueId> fields = .unmodifiableOf(fields);
}

/// Reads a field at its index in the record's shape.
final class ProjectRecord(final ValueId record, final int index)
    extends RecordOp;
