part of '../dartc_optimize.dart';

/// The owner consults the keep-alive count after main returns. A local
/// handle closed in its opening block cannot contribute to that count.
/// Its code address and the thread check remain observable in C.
Map<Declaration, MirFunction> scopeCallbacks(
  Declaration root,
  Map<Declaration, MirFunction> bodies,
) {
  final main = bodies[root]!;
  if (!main.callees.contains(openCallback)) return bodies;
  for (final body in bodies.values) {
    for (final id in body.callees) {
      if (id == postCallback ||
          id == callbackContext ||
          id == keepCallbackAlive ||
          id == callbackKeepsAlive ||
          body != main && (id == openCallback || id == closeCallback)) {
        return bodies;
      }
    }
  }
  final ops = main.indexDefinitions();
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in main.blocks) {
    final open = <int>{};
    final definitions = <(ValueId, MirOp)>[];
    for (final (id, op) in b.definitions) {
      if (op is! StaticCall ||
          op.target != openCallback && op.target != closeCallback) {
        definitions.add((id, op));
        continue;
      }
      final slot = ops[op.arguments.first];
      if (slot is! IntLiteral) return bodies;
      if (op.target == openCallback) {
        if (ops[op.arguments.last] is! NullLiteral || !open.add(slot.value)) {
          return bodies;
        }
      } else {
        open.remove(slot.value);
      }
      definitions.add((id, NullLiteral()));
    }
    if (open.isNotEmpty) return bodies;
    blocks.add(
      BasicBlock(b.id, b.parameters, definitions, b.end, cold: b.cold),
    );
  }
  return {...bodies, root: main.withBlocks(pruneUnusedTests(blocks))};
}

/// The entry runs once. A private target lives through the unique
/// ordinary exit. Its detach key cannot match an earlier registration,
/// even when the finalizer is shared with callers.
Map<Declaration, MirFunction> scopeRegistrations(
  Map<Declaration, MirFunction> bodies,
) {
  Map<Declaration, MirFunction>? changed;
  for (final body in bodies.values) {
    // A throw or an argument error can close the registry and exit without returning
    // through the frames that hold the private registrations.
    if (body.callees.any(
      const {commandError, parseArgument, throwObject}.contains,
    )) {
      return bodies;
    }
    if (!body.callees.contains(registerResource)) continue;
    final next = _Scope(body, bodies).resolve();
    if (next != null) (changed ??= {...bodies})[body.declaration] = next;
  }
  return changed ?? bodies;
}

final class _Scope(
  final MirFunction body,
  final Map<Declaration, MirFunction> library,
) {
  late final entry = body.blocks.first;
  late final ops = {for (final (id, op) in entry.definitions) id: op};
  final erased = <ValueId>{};
  final claims = <(ValueId, Invoke, bool)>[];
  int detached = 0;
  ValueId? owner, target;

  MirFunction? resolve() {
    if (!_scan() || target == null) return null;
    BasicBlock<MirOp>? exit;
    for (final b in body.blocks) {
      for (final edge in b.end.edges) {
        if (edge.block == entry.id || edge.arguments.any(_hidden)) return null;
      }
      switch (b.end) {
        case Return(:final value):
          if (exit != null || _hidden(value)) return null;
          final tail = b.definitions.reversed.takeWhile(
            (d) => d.$2 is NullLiteral || d.$2 is KeepAlive,
          );
          if (!tail.any(
            (d) => d.$2 is KeepAlive && (d.$2 as KeepAlive).value == target,
          )) {
            return null;
          }
          exit = b;
        case Branch(:final condition) when _hidden(condition):
          return null;
        default:
          break;
      }
      for (final (id, op) in b.definitions) {
        if (erased.contains(id)) continue;
        if (op.inputs.any(erased.contains)) return null;
        if (op.inputs.contains(target) && !_privateUse(op)) return null;
      }
    }
    if (exit == null || claims.any((c) => c.$2.inputs.any(_hidden))) {
      return null;
    }
    return body.withBlocks([
      for (final b in body.blocks)
        if (b == entry || b == exit)
          BasicBlock(
            b.id,
            b.parameters,
            [
              for (final d in b.definitions)
                if (!erased.contains(d.$1)) d,
              if (b == exit)
                for (final (i, (id, call, keyed)) in claims.indexed)
                  if (!keyed || i >= detached) (id, call),
            ],
            b.end,
            cold: b.cold,
          )
        else
          b,
    ]);
  }

  bool _hidden(ValueId id) => target == id || erased.contains(id);

  // A record is private until published. All registrations and matching
  // detaches must precede the first transfer. The last detach consumes
  // every earlier keyed entry. Null keys never participate.
  bool _scan() {
    final definitions = entry.definitions;
    for (var i = 0; i < definitions.length; i++) {
      final (id, op) = definitions[i];
      switch (op) {
        case StaticCall(target: registerResource, arguments: [final record]):
          final slots = _registration(i, record);
          if (slots == null || !_publish(id, slots)) return false;
          final bytes = slots[resourceEntry.charge];
          final amount = ops[bytes];
          if (amount is! IntLiteral || amount.value < 0) return false;
          if (definitions.elementAtOrNull(i + 1) case (
            final bill,
            StaticCall(target: accountExternal, arguments: [final n]),
          )) {
            if (n != bytes) return false;
            erased.add(bill);
            i++;
          } else if (amount.value != 0) {
            return false;
          }
        case StaticCall(
          target: settleResources,
          arguments: [final handle, final key, final mode],
        ):
          final status = ops[mode];
          if (owner != handle ||
              target != key ||
              status is! IntLiteral ||
              status.value != 0) {
            return false;
          }
          detached = claims.length;
          erased.add(id);
        default:
          break;
      }
    }
    return true;
  }

  List<ValueId>? _registration(int end, ValueId record) {
    final defs = entry.definitions;
    if (end < 7 || defs[end - 7].$1 != record) return null;
    final fresh = ops[record];
    if (fresh is! NewInstance || fresh.storage != .heap || fresh.fields != 6) {
      return null;
    }
    final slots = <ValueId>[];
    for (var i = end - 6; i < end; i++) {
      final (id, op) = defs[i];
      if (op is! WriteField ||
          op.receiver != record ||
          op.field != slots.length ||
          op.reference != resourceFields.slots.contains(op.field)) {
        return null;
      }
      slots.add(op.value);
      erased.add(id);
    }
    erased.add(record);
    erased.add(defs[end].$1);
    return slots;
  }

  bool _publish(ValueId id, List<ValueId> fields) {
    final watched = fields[resourceEntry.target];
    final key = fields[resourceEntry.detach];
    final receiver = fields[resourceEntry.owner];
    final callback = fields[resourceEntry.callback];
    final token = fields[resourceEntry.token];
    owner ??= receiver;
    target ??= watched;
    if (receiver != owner || watched != target || receiver == watched) {
      return false;
    }
    if (key != watched && ops[key] is! NullLiteral) return false;
    if ((ops[watched], ops[callback])
        case (
          NewInstance(storage: .unlessEscaping),
          ReadField(receiver: final source, field: 0, reference: false),
        )
        when source == owner) {
      claims.add((id, Invoke(callback, [token]), key == watched));
      return true;
    }
    return false;
  }

  bool _privateUse(MirOp op) => switch (op) {
    KeepAlive() || ReadField(reference: false) => true,
    StaticCall(:final target, arguments: [final receiver, ...final args])
        when receiver == this.target && !args.contains(receiver) =>
      _initializes(library[target]),
    _ => false,
  };

  bool _initializes(MirFunction? f) {
    if (f == null || f.parameters.isEmpty || f.blocks.length != 1) return false;
    final b = f.blocks.single;
    return b.end is Return &&
        b.definitions.every(
          (d) => switch (d.$2) {
            WriteField(:final receiver, :final value, reference: false) =>
              receiver == f.parameters.first && value != receiver,
            NullLiteral() || KeepAlive() => true,
            _ => false,
          },
        ) &&
        b.definitions.any(
          (d) => d.$1 == (b.end as Return).value && d.$2 is NullLiteral,
        );
  }
}
