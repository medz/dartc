part of '../mir.dart';

/// A block that a [MirWriter] still writes. [end] has to be set before the
/// function is finished.
final class OpenBlock._(final BlockId id, final List<ValueId> parameters) {
  final _definitions = <(ValueId, MirOp)>[];

  /// Whether the program seldom comes here.
  bool cold = false;
  late Transfer end;
}

/// Writes one function. It alone hands out the numbers of values and blocks,
/// and whoever writes neither reads the function again nor keeps an operation,
/// so how it is stored is known only here.
base class MirWriter() {
  final _blocks = <OpenBlock>[];
  int _values = 0;

  /// Where [add] writes. It can change at any time, also back to a block that
  /// has something already.
  late OpenBlock current;

  /// The block that the function starts in, whose parameters are its own.
  OpenBlock get entry => _blocks.first;

  /// A new block, which others can lead to before it has any code. The first
  /// one is the [entry].
  OpenBlock block([int parameters = 0]) {
    final block = OpenBlock._(
      BlockId(_blocks.length),
      .generate(parameters, (_) => value()),
    );
    _blocks.add(block);
    return block;
  }

  /// The number of a new value, for a parameter that a block gets later.
  ValueId value() => ValueId(_values++);

  /// Adds [operation] to the [current] block and gives its value.
  ValueId add(MirOp operation) {
    final id = value();
    current._definitions.add((id, operation));
    return id;
  }

  /// What gives [value], if that is in the [current] block.
  MirOp? operationOf(ValueId value) {
    for (final (id, operation) in current._definitions.reversed) {
      if (id == value) return operation;
    }
    return null;
  }

  /// The function with all blocks, in the order in which they were made. The
  /// writer is empty after that.
  MirFunction finish(Declaration declaration, CallSignature signature) {
    final blocks = [
      for (final block in _blocks)
        BasicBlock(
          block.id,
          block.parameters,
          block._definitions,
          block.end,
          cold: block.cold,
        ),
    ];
    _blocks.clear();
    return MirFunction(
      declaration,
      coolDominated(blocks),
      signature: signature,
    );
  }
}
