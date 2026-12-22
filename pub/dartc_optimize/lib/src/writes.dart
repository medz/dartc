part of '../dartc_optimize.dart';

/// What a call to [body] can write that its caller knows, or null if that can
/// be anything. What [body] makes itself was not there before.
CallWrites? _writesOf(MirFunction body) {
  final parameters = {for (final (i, p) in body.parameters.indexed) p: i};
  final made = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions)
        if (op is NewInstance || op is NewArray) id,
  };
  final fields = <(int?, int)>{}, reads = <(int?, int)>{};
  var elements = false, repeats = true, throws = false;
  void touch(Set<(int?, int)> places, ValueId owner, int field) {
    if (!made.contains(owner)) places.add((parameters[owner], field));
  }

  void pass(
    Set<(int?, int)> from,
    Set<(int?, int)> to,
    List<ValueId> arguments,
  ) {
    for (final (argument, field) in from) {
      argument == null
          ? to.add((null, field))
          : touch(to, arguments[argument], field);
    }
  }

  for (final b in body.blocks) {
    // A path that does not return gives nothing to repeat.
    repeats &=
        _failureIn(b) != null ||
        b.end is! Catch && b.definitions.every((d) => _repeats(d.$2));
    for (final (_, op) in b.definitions) {
      switch (op) {
        case WriteField(:final receiver, :final field):
          touch(fields, receiver, field);
        case ReadField(:final receiver, :final field):
          touch(reads, receiver, field);
        case WriteElement(:final array) ||
            MoveElements(to: final array) ||
            ClearElements(:final array):
          elements |= !made.contains(array);
        case StaticCall(:final arguments, :final writes?):
          pass(writes.fields, fields, arguments);
          elements |= writes.elements;
          writes.reads == null
              ? throws = true
              : pass(writes.reads!, reads, arguments);
        case StaticCall(:final target) when endings.contains(target):
          throws = true;
        default:
          if (op.effects.calls) return null;
          elements |= op.effects.writes.contains(MemoryKind.elements);
      }
    }
  }
  return (
    fields: fields,
    elements: elements,
    repeats: repeats,
    reads: throws ? null : reads,
  );
}

/// What is known of the calls into the runtime. The storage it takes back has
/// no elements any more.
const _runtimeWrites = <Declaration, CallWrites>{
  releaseStorage: (fields: {}, elements: true, repeats: false, reads: {}),
};

/// Whether [op] gives the same again until something is written, and writes
/// nothing itself. The collector clears weak fields and C has threads.
bool _repeats(MirOp op) => switch (op) {
  ReadField(weak: true) || ForeignRead() => false,
  WriteField(:final memo) => memo,
  StaticCall(:final writes) => writes != null && writes.repeats,
  _ => op.effects.writes.isEmpty && op.effects.allocates.isEmpty,
};

/// The class of the object that [body] gives on every path that returns.
int? _classOf(MirFunction body) {
  final results = {
    for (final b in body.blocks)
      if (b.end case Return(:final value)) value,
  };
  final classes = <int?>{};
  for (final b in body.blocks) {
    for (final (id, op) in b.definitions) {
      if (!results.remove(id)) continue;
      classes.add(switch (op) {
        NewInstance(:final classTag) || StaticCall(:final classTag) => classTag,
        _ => null,
      });
    }
  }
  return results.isEmpty ? classes.singleOrNull : null;
}
