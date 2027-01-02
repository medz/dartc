part of '../dartc_frontend.dart';

List<int> _tracedLanes(_Kind kind, int slot) => [
  for (final (i, lane) in kind.lanes.indexed)
    if (lane.traced) slot + i,
];

/// Looks at a source in its order, but stops a block at a statement behind which
/// nothing runs.
abstract class _ReachableNodes(final Source source) {
  void see(Node node) {
    if (source.kind(node) == .block) {
      _stops(node);
    } else {
      parts(node);
    }
  }

  void parts(Node node) => eachPart(source.tree, node, see);

  bool _stops(Node statement) {
    final tree = source.tree;
    switch (source.kind(statement)) {
      case .block:
        return source.all(tree.leftPlace(statement)).any(_stops);
      case .branch:
        see(source.left(statement));
        final parts = tree.rightPlace(statement), other = tree.nodeAt(parts, 1);
        final yes = _stops(tree.nodeAt(parts, 0));
        final no = !other.isNone && _stops(other);
        return yes && no;
      case .returning || .rethrowing:
        see(statement);
        return true;
      case .expressionStatement:
        see(statement);
        return _neverCompletes(source.type(source.left(statement)));
      default:
        see(statement);
        return false;
    }
  }
}

/// Which variables of the source of one [root] are written, and which of
/// them its closures share.
final class _CapturePlan(
  final Element root,
  super.source,
  final _Closures closures,
) extends _ReachableNodes {
  /// What each local function captures, its nested ones included.
  var free = <LocalFunctionElement, Set<Element>>{};
  var writes = <VariableElement, List<int>>{};

  /// What each variable starts with that has an initializer, but for constants,
  /// whose lists cannot grow.
  var initializers = <VariableElement, Node>{};

  /// What the first read of each late variable evaluates.
  var lateInitializers = <VariableElement, Node>{};
  final _lateReads = <(VariableElement, int)>[];
  final _inside = <LocalFunctionElement>[];

  /// Whether the names of a pattern are those of variables that it sets.
  bool _isSet = false;

  /// The places of all writes in order, each with its variable by the number
  /// in [writes]. Nothing is added once the plan is finished.
  late final _places = [
    for (final (i, places) in writes.values.indexed)
      for (final at in places) (at, i),
  ]..sort((a, b) => a.$1 - b.$1);
  late final _written = writes.keys.toList();

  late final _firsts = <Node, int>{};

  /// The first of the nodes that [node] is made of, which are all those from
  /// there up to itself.
  int _firstOf(Node node) => _firsts[node] ??= () {
    var first = node.index;
    void see(Node part) {
      if (part.index < first) first = part.index;
      eachPart(source.tree, part, see);
    }

    see(node);
    return first;
  }();

  /// The variables that [node] writes, in the order of [writes].
  Iterable<VariableElement> writtenIn(Node node) {
    if (_places.isEmpty) return const [];
    final first = _firstOf(node);
    var low = 0, high = _places.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_places[middle].$1 < first) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    final found = <int>{};
    for (var i = low; i < _places.length && _places[i].$1 <= node.index; i++) {
      found.add(_places[i].$2);
    }
    return (found.toList()..sort()).map((i) => _written[i]);
  }

  void finish() {
    _shareInitializers();
    _countReads();
    final captured = {for (final used in free.values) ...used};
    closures.captured.addAll(captured);
    closures.boxed.addAll(
      captured.whereType<VariableElement>().where(
        (v) => v.isLate || writes.containsKey(v),
      ),
    );
    // Most plans have nothing in these and last as long as the program.
    if (free.isEmpty) free = const {};
    if (writes.isEmpty) writes = const {};
    if (initializers.isEmpty) initializers = const {};
    if (lateInitializers.isEmpty) lateInitializers = const {};
  }

  /// A closure that reads a late variable evaluates its initializer.
  void _shareInitializers() {
    for (final MapEntry(key: closure, value: used) in free.entries.toList()) {
      final pending = used.toList();
      while (pending.isNotEmpty) {
        final init = lateInitializers[pending.removeLast()];
        if (init == null) continue;
        final before = {...used};
        _inside
          ..clear()
          ..add(closure);
        _InitializerNames(this, init).see(init);
        _inside.clear();
        pending.addAll(used.difference(before));
      }
    }
  }

  /// A read of a late variable can write it, and all that its initializer
  /// writes. That can read another one, so the reads are followed until no
  /// variable is added.
  void _countReads() {
    for (final (v, at) in _lateReads) {
      final reached = {v}, pending = [v];
      while (pending.isNotEmpty) {
        final init = lateInitializers[pending.removeLast()]!;
        final first = _firstOf(init);
        bool within(int at) => first <= at && at <= init.index;
        reached.addAll([
          for (final MapEntry(:key, :value) in writes.entries)
            if (value.any(within)) key,
        ]);
        pending.addAll([
          for (final (read, at) in _lateReads)
            if (within(at) && reached.add(read)) read,
        ]);
      }
      for (final written in reached) {
        (writes[written] ??= []).add(at);
      }
    }
  }

  /// Every function between [e] and its use captures it. A function has
  /// itself as its first argument.
  void _use(Element? e, Element? owner) {
    if (e == null) return;
    for (final f in _inside.reversed) {
      if (f == owner || f == e) return;
      (free[f] ??= {}).add(e);
    }
  }

  void _useName(Node node, Meaning meaning) {
    switch (meaning.kind) {
      case .local:
        final e = source.local(meaning.local);
        if (lateInitializers.containsKey(e)) {
          _lateReads.add((e as VariableElement, node.index));
        }
        _use(e, e.enclosingElement);
      case .instance || .extension:
        _useThis();
      default:
        break;
    }
  }

  /// The receiver, which goes by the class whose source this is.
  void _useThis() {
    if (root.enclosingElement case final InstanceElement owner) {
      _use(owner, null);
    }
  }

  void _writeTo(Element variable, Node node) {
    if (variable is! VariableElement) return;
    (writes[variable] ??= []).add(node.index);
    _use(variable, variable.enclosingElement);
  }

  /// What the assignment [node] sets, if it is a name.
  void _write(Node node) {
    final target = source.left(node);
    if (source.kind(target) != .name) return;
    final meaning = source.body.written(target);
    meaning.kind == .local
        ? _writeTo(source.local(meaning.local), node)
        : _useName(target, meaning);
  }

  @override
  void see(Node node) {
    final kind = source.kind(node), tree = source.tree;
    switch (kind) {
      case .thisExpression || .superExpression:
        _useThis();
      case .name:
        _useName(node, source.body.meaning(node));
      case _ when kind.isAssignment || kind.isIncrement:
        _write(node);
        parts(node);
      case .assignPattern:
        final around = _isSet;
        _isSet = true;
        see(source.left(node));
        _isSet = around;
        see(source.right(node));
      case .namePattern when _isSet:
        if (source.localAt(node) case final set?) _writeTo(set, node);
      case .forIn || .awaitForIn:
        final target = tree.nodeAt(tree.leftPlace(node), 0);
        if (source.kind(target) == .name) {
          if (source.written(target) case final VariableElement set) {
            _writeTo(set, node);
          }
        }
        parts(node);
      case .forLoop:
        // In the order of the source, which is that of the variables.
        final head = tree.leftPlace(node);
        for (final part in [
          tree.nodeAt(head, 0),
          tree.nodeAt(head, 1),
          ...source.all(tree.placeAt(head, 2)),
          source.right(node),
        ]) {
          if (!part.isNone) see(part);
        }
      case .function when source.functions.containsKey(node):
        final child = source.functions[node]!;
        _inside.add(child);
        see(child.body);
        _inside.removeLast();
      case .variable when !source.right(node).isNone:
        if (source.localAt(node) case final LocalVariableElement variable) {
          final init = source.right(node);
          if (!variable.modifiers.has(.isConst)) initializers[variable] = init;
          if (variable.isLate) lateInitializers[variable] = init;
        }
        parts(node);
      default:
        super.see(node);
    }
  }
}

/// The names in the [initializer] of a late variable, which count as uses where
/// that is read, but for those that it declares itself.
final class _InitializerNames(final _CapturePlan plan, final Node initializer)
    extends _ReachableNodes {
  this : super(plan.source);

  void _use(Element e, Element? owner) {
    final node = switch (e) {
      LocalFunctionElement(:final node) => node,
      LocalVariableElement(:final node) => node,
      _ => Node.none,
    };
    final isOwn =
        plan._firstOf(initializer) <= node.index &&
        node.index <= initializer.index;
    if (!isOwn) plan._use(e, owner);
  }

  @override
  void see(Node node) {
    switch (source.kind(node)) {
      case .thisExpression:
        plan._useThis();
      case .name:
        final meaning = source.body.meaning(node);
        switch (meaning.kind) {
          case .local:
            final e = source.local(meaning.local);
            _use(e, e.enclosingElement);
          case .instance || .extension:
            plan._useThis();
          default:
            break;
        }
      case .function when source.functions.containsKey(node):
        for (final e
            in plan.free[source.functions[node]] ?? const <Element>{}) {
          _use(e, null);
        }
      default:
        super.see(node);
    }
  }
}
