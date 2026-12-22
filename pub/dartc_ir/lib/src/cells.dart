part of '../mir.dart';

/// Words outside every object: cells of a frame and library variables.
sealed class CellOp() extends MirOp {
  @override
  CellOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    NewCells(:final count, :final live) =>
      live.isEmpty ? this : NewCells(count, live.map(use)),
    ReadCell o => ReadCell(use(o.area), o.slot),
    WriteCell o => WriteCell(use(o.area), o.slot, use(o.value)),
    ReadBinding() => this,
    WriteBinding o => WriteBinding(o.word, use(o.value)),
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

/// Frame cells disjoint from [live] areas borrowed across this allocation.
final class NewCells(final int count, [Iterable<ValueId> live = const []])
    extends CellOp {
  final List<ValueId> live = live.isEmpty ? const [] : .unmodifiable(live);
}

final class ReadCell(final ValueId area, final int slot) extends CellOp;

final class WriteCell(final ValueId area, final int slot, final ValueId value)
    extends CellOp;

/// A word of a library variable in the current isolate. A lazy variable
/// also has a word recording whether it has been bound.
typedef BindingWord = ({Declaration getter, bool bound});

final class ReadBinding(final BindingWord word) extends CellOp;

final class WriteBinding(final BindingWord word, final ValueId value)
    extends CellOp;

/// Records, whose words never change.
sealed class RecordOp() extends MirOp {
  @override
  RecordOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    ConstructRecord o => ConstructRecord(o.fields.map(use)),
    ProjectRecord o => ProjectRecord(use(o.record), o.index),
  };

  @override
  Effects get effects => switch (this) {
    ConstructRecord() => .local,
    ProjectRecord() => .none,
  };
}

/// Field values in positional then named order, after source-order evaluation.
final class ConstructRecord(Iterable<ValueId> fields) extends RecordOp {
  final List<ValueId> fields = .unmodifiable(fields);
}

/// Reads a field at its index in the record's shape.
final class ProjectRecord(final ValueId record, final int index)
    extends RecordOp;
