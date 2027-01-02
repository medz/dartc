part of '../dartc_driver.dart';

/// The functions of a program that are not as they were when the code in [_kept]
/// was made, or that follow from such a one.
final class _Changed(
  final ObjectPlan _plan,
  final MirProgram _read,
  final Map<Declaration, BuiltFunction> _functions,
  final Map<Declaration, _KeptCode> _kept,
  final Set<Declaration> _heapless,
  final _LastTime _last,
) {
  final made = <Declaration, _KeptCode>{};

  /// Some of them, open. Where many change, most are opened again once they are
  /// to become code: all at once take much memory.
  final _opened = <Declaration, MirFunction>{};
  static const _mostOpen = 1 << 12;

  /// What each of them starts.
  final _starts = <Declaration, Map<Declaration, int>>{};

  /// What is started, in the parts that it goes on with.
  final _parts = <Declaration, MirFunction>{}, _edges = <int, InstanceEdges>{};
  late Suspensions _suspensions;

  void find() {
    final entries = _read.facts.entries;
    _functions.forEach((id, function) {
      if (entries.containsKey(id) || !identical(_kept[id]?.source, function)) {
        _open(id);
      }
    });
    final started = _startedNow();
    final others = {
      for (final id in _starts.keys)
        if (started.containsKey(id)) id,
    };
    final isSame = identical(started, _last.started);
    _last.started = started;
    if (!isSame || others.isNotEmpty) {
      for (final MapEntry(key: id, value: own) in _kept.entries) {
        if (_starts.containsKey(id) || !_functions.containsKey(id)) continue;
        // Who starts one makes its activation.
        if (own.startedAs != started[id] ||
            own.starts.keys.any(others.contains)) {
          _open(id);
        }
      }
    }
    _suspensions = Suspensions(
      const [],
      _edges,
      keepsLines: _plan.tracesErrors,
      started: started,
    );
    _finish(started, _starts.keys.toList());
    if (_plan.tracesErrors) _keepFrames(started);
  }

  /// The class tags of all functions that something starts.
  Map<Declaration, int> _startedNow() {
    final last = _last.started;
    if (last != null &&
        _starts.entries.every((entry) {
          final before = _kept[entry.key]?.starts ?? const {};
          return entry.value.length == before.length &&
              entry.value.entries.every((e) => before[e.key] == e.value);
        })) {
      return last;
    }
    final started = <Declaration, int>{};
    for (final id in _functions.keys) {
      started.addAll(_starts[id] ?? _kept[id]?.starts ?? const {});
    }
    return started;
  }

  /// Those that are [made] and that the program runs from [root] on. Nothing
  /// else becomes code, which could then refer to what has none yet. What the
  /// program only ran before counts too.
  List<Declaration> reached(Declaration root) {
    final more = <Declaration>{}, pending = <Declaration>[];
    void visit(Declaration id) {
      if (!_functions.containsKey(id)) {
        if (_plan._isMissing(id, _functions)) _refuse(root, id);
      } else if (!_kept.containsKey(id) && more.add(id)) {
        pending.add(id);
      }
    }

    visit(root);
    for (final MapEntry(key: id, value: own) in made.entries) {
      if (_kept.containsKey(id)) own.callees.forEach(visit);
    }
    while (pending.isNotEmpty) {
      made[pending.removeLast()]!.callees.forEach(visit);
    }
    return [
      for (final id in made.keys)
        if (_kept.containsKey(id) || more.contains(id)) id,
    ];
  }

  /// Throws what is wrong with [missing] if the program does run it.
  void _refuse(Declaration root, Declaration missing) {
    final reached = _references((id) => (made[id] ?? _kept[id])?.callees, [
      root,
    ]);
    if (!reached.contains(missing)) return;
    // The code that this made is not kept.
    _last
      ..started = null
      ..circles = null;
    throw _read.facts.refusals[missing]!;
  }

  void _open(Declaration id) {
    final body = _bodyOf(id);
    if (_opened.length < _mostOpen) _opened[id] = body;
    _starts[id] = {
      for (final block in body.blocks)
        for (final (_, op) in block.definitions)
          if (op case Activate(:final target, :final classTag))
            target: classTag,
    };
  }

  MirFunction _bodyOf(Declaration id) {
    final facts = _read.facts;
    final body = placeOnHeap(
      settleThrowsApart(
        _pruneIntegerBranches(_functions[id]!.code.open(_read.operations)),
        facts.failures,
        hasBody: _functions.containsKey,
        readsTraces: facts.readsTraces,
      ),
    );
    if (!facts.startsIsolates || !_functions.containsKey(endInterrupted)) {
      return body;
    }
    final own = {id: body};
    _pollInterrupts(own, _heapless, each: true);
    return own[id]!;
  }

  /// The function [id], ready to become code. It is given only once.
  MirFunction take(Declaration id) {
    final body = _expanded(id);
    _opened.remove(id);
    return _plan.tracesErrors ? keepFrame(body, _last.circles!) : body;
  }

  MirFunction _expanded(Declaration id) =>
      _suspensions.expand(_parts[id] ?? _opened[id] ?? _bodyOf(id));

  /// Tells of the functions [ids] all that is to be known before they are code.
  void _finish(Map<Declaration, int> started, List<Declaration> ids) {
    final code = _plan._code;
    void split(Declaration id) {
      if (started.containsKey(id) && _functions.containsKey(id)) {
        _parts[id] ??= _suspensions.split(_opened[id] ?? _bodyOf(id));
      }
    }

    for (final id in ids) {
      split(id);
      _starts[id]!.keys.forEach(split);
    }
    for (final id in ids) {
      final body = _expanded(id);
      _plan._nameBody(id);
      code._signatures?[id] = body.parameters.length;
      made[id] = _KeptCode(
        source: _read.facts.entries.containsKey(id) ? null : _functions[id],
        startedAs: started[id],
        starts: _starts[id]!.isEmpty ? const {} : _starts[id]!,
        activation: _edges[started[id]],
        last: _plan.tracesErrors ? [...lastCallees(body)] : const [],
        callees: body.callees,
        words: switch (body.bindingWords) {
          // Most have none.
          final words when words.isEmpty => const {},
          final words => {...words},
        },
        shapes: [
          for (final block in body.blocks)
            if (block.collects)
              for (final (_, op) in block.definitions) ...op.effects.allocates,
        ],
        table: TableOp.of(body),
        entersC: code._entersC(body),
      );
    }
  }

  /// Has calls that end a function keep its frame where that is right now, which
  /// can be another answer for a function that is the same.
  void _keepFrames(Map<Declaration, int> started) {
    _KeptCode codeOf(Declaration id) => (made[id] ?? _kept[id])!;
    // No circle goes through what does not end in a call itself.
    bool isNoWay(Declaration? id) =>
        id != null && ((made[id] ?? _kept[id])?.last.isEmpty ?? true);
    bool has(List<Declaration?> all, List<Declaration?> those) =>
        those.every((id) => all.contains(id) || isNoWay(id));
    bool hasSame(List<Declaration?> a, List<Declaration?> b) =>
        has(a, b) && has(b, a);
    final last = _last.circles;
    final isSame =
        last != null &&
        made.entries.every(
          (e) => hasSame(e.value.last, _kept[e.key]?.last ?? const []),
        );
    final circles = _last.circles = isSame
        ? last
        : circlesOf({for (final id in _functions.keys) id: codeOf(id).last});
    // Whether the calls that kept the frame before are those that do now.
    bool isAsBefore(Declaration id) => codeOf(id).last.every(
      (callee) =>
          (circles[callee] == circles[id]) == (last![callee] == last[id]),
    );
    for (final id in made.keys) {
      circles[id] ??= -1 - circles.length;
    }
    final more = [
      if (!isSame)
        for (final id in _functions.keys)
          if (!made.containsKey(id) && !isAsBefore(id)) id,
    ];
    more.forEach(_open);
    _finish(started, more);
  }
}
