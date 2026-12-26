part of '../dartc_optimize.dart';

/// What a call to [body] can write that its caller knows, or null if that can
/// be anything. What [body] makes itself was not there before. A call that
/// does not tell what it writes does what is [known] of its function.
CallWrites? _writesOf(
  MirFunction body, [
  CallWrites? Function(Declaration)? known,
]) {
  final parameters = {for (final (i, p) in body.parameters.indexed) p: i};
  final made = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions)
        if (op is NewInstance || op is NewArray) id,
  };
  final fields = <(int, int)>{}, reads = <(int, int)>{};
  var elements = false, repeats = true, throws = false;
  void touch(Set<(int, int)> places, ValueId owner, int field) {
    if (!made.contains(owner)) places.add((parameters[owner] ?? -1, field));
  }

  void pass(Set<(int, int)> from, Set<(int, int)> to, List<ValueId> arguments) {
    for (final (argument, field) in from) {
      argument < 0
          ? to.add((argument, field))
          : touch(to, arguments[argument], field);
    }
  }

  for (final b in body.blocks) {
    // A path that nothing takes is no more to be run early than one that throws.
    throws |= b.end is Unreachable;
    // A path that does not return gives nothing to repeat.
    repeats &=
        failureIn(b) != null ||
        b.end is! Catch && b.definitions.every((d) => _repeats(d.$2, known));
    for (final (_, op) in b.definitions) {
      final writes = op is StaticCall
          ? op.writes ?? known?.call(op.target)
          : null;
      switch (op) {
        case WriteField(:final receiver, :final field):
          touch(fields, receiver, field);
        case ReadField(:final receiver, :final field):
          touch(reads, receiver, field);
        case WriteElement(:final array) ||
            MoveElements(to: final array) ||
            ClearElements(:final array):
          elements |= !made.contains(array);
        case StaticCall(:final arguments) when writes != null:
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

extension on LeafInliner {
  /// Finds what a call to [first] can write, and to all that it leads to.
  /// Functions that call each other start with nothing, and what one is found
  /// to write only adds to what those that call it do.
  void _settle(Declaration first) {
    bool isOpen(Declaration id) =>
        !_writes.containsKey(id) && _settled.add(id) && bodyOf(id) != null;
    if (!isOpen(first)) return;
    final found = <Declaration, CallWrites?>{};
    final callers = <Declaration, Set<Declaration>>{};
    final open = [first];
    while (open.isNotEmpty) {
      final id = open.removeLast();
      found[id] = const (fields: {}, elements: false, repeats: true, reads: {});
      for (final target in _called(bodyOf(id)!)) {
        (callers[target] ??= {}).add(id);
        if (isOpen(target)) open.add(target);
      }
    }
    CallWrites? known(Declaration id) =>
        found.containsKey(id) ? found[id] : _writes[id];
    final pending = [...found.keys], isPending = pending.toSet();
    void ask(Iterable<Declaration> ids) => pending.addAll([
      ...ids.where((id) => found.containsKey(id) && isPending.add(id)),
    ]);
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      isPending.remove(id);
      final before = found[id];
      if (before == null) continue;
      final now = _writesOf(bodyOf(id)!, known);
      if (now != null) {
        if (_isAsLarge(before, now)) continue;
        found[id] = now;
        ask(callers[id] ?? const {});
        continue;
      }
      // No more is known of what calls one that can write anything, unless that
      // never comes back.
      final lost = [id];
      while (lost.isNotEmpty) {
        final next = lost.removeLast(), others = callers[next] ?? const {};
        if (!found.containsKey(next) || found[next] == null) continue;
        found[next] = null;
        endings.contains(next) ? ask(others) : lost.addAll(others);
      }
    }
    for (final MapEntry(:key, :value) in found.entries) {
      if (value != null) _writes[key] = value;
    }
  }

  Iterable<Declaration> _called(MirFunction body) => {
    for (final b in body.blocks)
      if (b.names)
        for (final (_, op) in b.definitions)
          if (op case StaticCall(:final target, writes: null)) target,
  };

  /// Notes that [body] tells nothing of what a call to it writes, unless one that
  /// it calls can still tell more.
  void _giveUp(MirFunction body) {
    final asked = _called(body).every(
      (id) =>
          !_writes.containsKey(id) &&
          (_settled.contains(id) || !_bodies.containsKey(id)),
    );
    if (asked) _settled.add(body.declaration);
  }

  /// Whether [now] says no more than [before], which it includes.
  bool _isAsLarge(CallWrites before, CallWrites now) =>
      before.fields.length == now.fields.length &&
      before.elements == now.elements &&
      before.repeats == now.repeats &&
      before.reads?.length == now.reads?.length;
}

/// What is known of the calls into the runtime. The storage it takes back has
/// no elements any more.
final _runtimeWrites = <Declaration, CallWrites>{
  releaseStorage: (fields: {}, elements: true, repeats: false, reads: {}),
};

/// Whether [op] gives the same again until something is written, and writes
/// nothing itself. The collector clears weak fields and C has threads.
bool _repeats(MirOp op, [CallWrites? Function(Declaration)? known]) =>
    switch (op) {
      ReadField(weak: true) || ForeignRead() => false,
      WriteField(:final memo) => memo,
      StaticCall(:final target, :final writes) =>
        (writes ?? known?.call(target))?.repeats ?? false,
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
