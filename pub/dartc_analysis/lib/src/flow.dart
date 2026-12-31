import 'package:dartc_syntax/dartc_syntax.dart';

import 'algebra.dart';
import 'ids.dart';
import 'locals.dart';

/// Whether the code at some place can be reached from the last split of the
/// paths through a body, and that split from the one before.
final class const _Reach(final bool isReachable, final _Reach? around) {
  static const start = _Reach(true, null);

  bool get isReachableAtAll =>
      isReachable && (around == null || around!.isReachableAtAll);

  int get depth => around == null ? 0 : around!.depth + 1;
}

/// What is known of one slot.
final class const _Fact({
  /// The types that the value is known to have, each below the one before.
  final List<TypeId> chain = const [],

  /// The types that the program has asked for.
  final List<TypeId> tested = const [],
  final bool isAssigned = false,
  final bool isUnassigned = false,

  /// Whether a function that can run at any time assigns to it.
  final bool isCaptured = false,

  /// Which value this is about. Another one has another number.
  final int version = 0,
}) {
  _Fact copy({
    List<TypeId>? chain,
    List<TypeId>? tested,
    bool? isAssigned,
    bool? isUnassigned,
    bool? isCaptured,
    int? version,
  }) => _Fact(
    chain: chain ?? this.chain,
    tested: tested ?? this.tested,
    isAssigned: isAssigned ?? this.isAssigned,
    isUnassigned: isUnassigned ?? this.isUnassigned,
    isCaptured: isCaptured ?? this.isCaptured,
    version: version ?? this.version,
  );
}

/// What is known at one place of a body.
final class const FlowState._(
  final _Reach _reach,

  /// By slot. Those of locals that are out of scope mean nothing.
  final List<_Fact?> _facts,
) {
  static const start = FlowState._(_Reach.start, []);

  bool get isReachable => _reach.isReachableAtAll;

  _Fact? _of(int slot) => slot < _facts.length ? _facts[slot] : null;

  FlowState _with(int slot, _Fact? fact) {
    final facts = [..._facts];
    while (facts.length <= slot) {
      facts.add(null);
    }
    facts[slot] = fact;
    return FlowState._(_reach, facts);
  }

  FlowState get split => FlowState._(_Reach(true, _reach), _facts);

  FlowState get unsplit {
    final around = _reach.around!;
    final isReachable = _reach.isReachable && around.isReachable;
    return FlowState._(_Reach(isReachable, around.around), _facts);
  }

  /// This state seen from the split that [other] is in.
  FlowState unsplitTo(FlowState other) {
    var state = this;
    for (var i = _reach.depth - other._reach.depth; i > 0; i--) {
      state = state.unsplit;
    }
    return state;
  }

  FlowState get unreachable => _reach.isReachable
      ? FlowState._(_Reach(false, _reach.around), _facts)
      : this;
}

/// What is known of the variables in one member while it is walked through.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/flow-analysis.md)
final class Flow(final Algebra _algebra, final Locals _locals) {
  FlowState now = FlowState.start;

  /// What is known if the last expression is true, and if it is false. That is
  /// the same as [now] if this is null.
  (FlowState, FlowState)? _condition;

  /// Whether [now] is one where the code can be reached.
  bool get isReachable => now.isReachable;

  FlowState get ifTrue => _condition?.$1 ?? now;
  FlowState get ifFalse => _condition?.$2 ?? now;

  void setCondition(FlowState ifTrue, FlowState ifFalse) {
    now = join(ifTrue, ifFalse);
    _condition = (ifTrue, ifFalse);
  }

  bool get hasCondition => _condition != null;

  void forgetCondition() => _condition = null;

  /// Swaps what is known for both answers.
  void invert() {
    if (_condition case (final ifTrue, final ifFalse)) {
      _condition = (ifFalse, ifTrue);
    }
  }

  // Slots.

  int _versions = 0;

  /// The number of the value that a slot has here.
  int version(int slot) => slot == noSlot ? 0 : now._of(slot)?.version ?? 0;

  /// Whether a function that can run at any time sets [local].
  bool isCaptured(LocalId local) => now._of(local.index)?.isCaptured ?? false;

  /// The types of the locals.
  final _declared = <int, TypeId>{};

  /// The slots of properties, by the slot of what has them, and the slots that
  /// depend on each one.
  final _properties = <(int, DeclarationId), int>{};
  final _dependents = <int, List<int>>{};

  /// The slot of `this`.
  static const self = -1;

  static const noSlot = -2;

  late int _next = _locals.length;

  /// A slot for a value without a name.
  int temporary() => _next++;

  int property(int target, DeclarationId member) =>
      _properties[(target, member)] ??= () {
        final slot = temporary();
        (_dependents[target] ??= []).add(slot);
        return slot;
      }();

  /// The type of [local], or null if it is only declared later.
  TypeId? declaredType(LocalId local) => _declared[local.index];

  /// The type that a slot has here, if it is not the [declared] one.
  TypeId typeOf(int slot, TypeId declared) {
    final chain = now._of(slot)?.chain;
    return chain == null || chain.isEmpty ? declared : chain.last;
  }

  bool isAssigned(LocalId local) => now._of(local.index)?.isAssigned ?? true;
  bool isUnassigned(LocalId local) =>
      now._of(local.index)?.isUnassigned ?? false;

  /// `late`, `final` and `const` in front of the locals.
  final _modifiers = <int, Modifiers>{};

  /// Why [local] can not be read here, or null if it can.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L707-L719)
  String? whyUnreadable(LocalId local) {
    if (isAssigned(local)) return null;
    final modifiers = _modifiers[local.index]!;
    final isFree =
        !modifiers.has(.isFinal) &&
        (modifiers.has(.late) ||
            _algebra.subtypes.isNullable(_declared[local.index]!));
    if (isFree && !modifiers.has(.late)) return null;
    if (isUnassigned(local)) return 'not assigned yet';
    return modifiers.has(.late) ? null : 'may not be assigned yet';
  }

  /// The variables of the case whose guard is looked at.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2327-L2333)
  final guarding = <LocalId>{};

  /// Why [local] can not be set here, or null if it can.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L694-L702)
  String? whyUnwritable(LocalId local) {
    if (guarding.contains(local)) return 'a guard cannot assign to this';
    final modifiers = _modifiers[local.index]!;
    if (_locals.kind(local) == .function || modifiers.has(.isConst)) {
      return 'cannot assign to this';
    }
    if (!modifiers.has(.isFinal)) return null;
    final isFree = modifiers.has(.late)
        ? !isAssigned(local) || isUnassigned(local)
        : isUnassigned(local);
    return isFree ? null : 'a final variable can only be assigned once';
  }

  /// Whether nothing can set [local] a second time.
  bool isSetOnce(LocalId local) =>
      _modifiers[local.index]?.has(.isFinal) ?? false;

  void fix(LocalId local, {required bool isFixed}) =>
      _modifiers[local.index] = isFixed ? .isFinal : .none;

  void declare(
    LocalId local,
    TypeId type, {
    required bool isInitialized,
    Modifiers modifiers = .none,
  }) {
    _declared[local.index] = type;
    _modifiers[local.index] = modifiers;
    now = now._with(
      local.index,
      _Fact(
        isAssigned: isInitialized,
        isUnassigned: !isInitialized,
        version: ++_versions,
      ),
    );
  }

  // Paths.

  FlowState join(FlowState a, FlowState b) {
    if (identical(a, b)) return a;
    final reach = _Reach(
      a._reach.isReachable || b._reach.isReachable,
      a._reach.around,
    );
    // What cannot be reached does not make less known of the other.
    if (a._reach.isReachable != b._reach.isReachable) {
      return a._reach.isReachable ? a : b;
    }
    if (identical(a._facts, b._facts)) return FlowState._(reach, a._facts);
    final length = a._facts.length > b._facts.length
        ? a._facts.length
        : b._facts.length;
    return FlowState._(reach, [
      for (var i = 0; i < length; i++) _joinFacts(a._of(i), b._of(i)),
    ]);
  }

  _Fact? _joinFacts(_Fact? a, _Fact? b) {
    if (identical(a, b)) return a;
    if (a == null || b == null) {
      final one = (a ?? b)!;
      final version = one.version == 0 ? 0 : ++_versions;
      return one.copy(chain: const [], version: version);
    }
    return _Fact(
      chain: identical(a.chain, b.chain)
          ? a.chain
          : [
              for (final type in a.chain)
                if (b.chain.contains(type)) type,
            ],
      tested: _union(a.tested, b.tested),
      isAssigned: a.isAssigned && b.isAssigned,
      isUnassigned: a.isUnassigned && b.isUnassigned,
      isCaptured: a.isCaptured || b.isCaptured,
      version: a.version == b.version ? a.version : ++_versions,
    );
  }

  static List<TypeId> _union(List<TypeId> a, List<TypeId> b) =>
      identical(a, b) || b.every(a.contains) ? a : {...a, ...b}.toList();

  FlowState joinAll(Iterable<FlowState> states) => states.reduce(join);

  /// [state] where some of the variables could have been [written], or closures
  /// made that write [captured] ones.
  FlowState unsure(
    FlowState state,
    Set<LocalId> written, [
    Set<LocalId> captured = const {},
  ]) {
    if (written.isEmpty && captured.isEmpty) return state;
    final facts = [...state._facts];
    for (final local in {...written, ...captured}) {
      if (local.index >= facts.length) continue;
      final isCaptured = captured.contains(local);
      facts[local.index] = facts[local.index]?.copy(
        chain: const [],
        isUnassigned: false,
        isCaptured: isCaptured ? true : null,
        version: ++_versions,
      );
      _forget(facts, local.index);
    }
    return FlowState._(state._reach, facts);
  }

  /// Takes back what is known of the properties of a slot that has another
  /// value.
  void _forget(List<_Fact?> facts, int slot) {
    for (final next in _dependents[slot] ?? const <int>[]) {
      while (facts.length <= next) {
        facts.add(null);
      }
      facts[next] = _Fact(isAssigned: true, version: ++_versions);
      _forget(facts, next);
    }
  }

  /// [state] with the types that were tested in [other], too.
  FlowState inheritTested(FlowState state, FlowState other) =>
      FlowState._(state._reach, [
        for (var i = 0; i < state._facts.length; i++)
          switch ((state._facts[i], other._of(i))) {
            (final own?, final next?)
                when !next.tested.every(own.tested.contains) =>
              own.copy(tested: _union(own.tested, next.tested)),
            (final own, _) => own,
          },
      ]);

  /// [state] with what is known [after] a condition, of the slots that still
  /// have the values that they had at its end, where [before] was known. The
  /// specification says nothing of this. What the condition itself assigned is
  /// known to be assigned, but keeps its declared type, so that no type that is
  /// inferred from it depends on this.
  FlowState learned(FlowState state, FlowState before, FlowState after) {
    if (identical(before._facts, after._facts)) return state;
    var result = state;
    for (var i = 0; i < after._facts.length; i++) {
      final next = after._facts[i], first = before._of(i);
      if (next == null || identical(next, first)) continue;
      final own = state._of(i) ?? const _Fact();
      if (own.version != (first?.version ?? 0) || own.isCaptured) continue;
      final chain = next.version == own.version
          ? _rebased(own.chain, next.chain)
          : own.chain;
      final isAssigned = own.isAssigned || next.isAssigned;
      final isUnassigned = own.isUnassigned || next.isUnassigned;
      if (chain.length == own.chain.length &&
          isAssigned == own.isAssigned &&
          isUnassigned == own.isUnassigned) {
        continue;
      }
      final fact = own.copy(
        chain: chain,
        tested: _union(own.tested, next.tested),
        isAssigned: isAssigned,
        isUnassigned: isUnassigned,
      );
      result = result._with(i, fact);
    }
    return result;
  }

  /// The state behind a `finally` block, which assigns to the variables in
  /// [written].
  FlowState attachFinally(
    FlowState afterTry,
    FlowState afterFinally,
    Set<LocalId> written,
  ) {
    final length = afterTry._facts.length > afterFinally._facts.length
        ? afterTry._facts.length
        : afterFinally._facts.length;
    final facts = [
      for (var i = 0; i < length; i++)
        switch ((afterTry._of(i), afterFinally._of(i))) {
          (final before?, final after?) => after.copy(
            chain: i < _locals.length && written.contains(LocalId(i))
                ? after.chain
                : _rebased(before.chain, after.chain),
            isAssigned: before.isAssigned || after.isAssigned,
          ),
          (final before, final after) => before ?? after,
        },
    ];
    final state = FlowState._(afterTry._reach, facts);
    return afterFinally._reach.isReachable ? state : state.unreachable;
  }

  List<TypeId> _rebased(List<TypeId> base, List<TypeId> next) => base.isEmpty
      ? next
      : [
          ...base,
          for (final type in next)
            if (type != base.last && _isSubtype(type, base.last)) type,
        ];

  bool _isSubtype(TypeId a, TypeId b) => _algebra.subtypes.isSubtype(a, b);

  // Promotion.

  /// [state] where the value of [slot] was found to have [type], too. Its type
  /// until then is [current].
  FlowState promote(FlowState state, int slot, TypeId type, TypeId current) {
    final fact = state._of(slot) ?? const _Fact(isAssigned: true);
    if (fact.isCaptured || _isSubtype(current, type)) return state;
    final better = _intersected(type, current);
    if (better == TypeId.none) return state;
    final next = state._with(
      slot,
      fact.copy(
        chain: [...fact.chain, better],
        tested: _union(fact.tested, [type]),
      ),
    );
    return _algebra.subtypes.isBottom(better) ? next.unreachable : next;
  }

  /// [state] where [type] is one that the value of [slot] was tested for,
  /// whatever the answer was. An assignment finds that type again, as in
  /// `if (x is! int) x = 0;`. A test for null of what is never null says
  /// nothing.
  FlowState test(FlowState state, int slot, TypeId type, TypeId current) {
    final fact = state._of(slot) ?? const _Fact(isAssigned: true);
    if (fact.isCaptured || fact.tested.contains(type)) return state;
    final subtypes = _algebra.subtypes;
    if (subtypes.isNull(type) && subtypes.isObject(current)) return state;
    return state._with(slot, fact.copy(tested: [...fact.tested, type]));
  }

  /// The type of a value of [current] that has [type], too, if there is one.
  TypeId _intersected(TypeId type, TypeId current) {
    if (_isSubtype(type, current)) return type;
    final types = _algebra.types;
    switch (types.kind(current)) {
      case .variable:
        final variable = types.variableOf(current);
        if (_isSubtype(type, types.boundOf(variable))) {
          return types.promoted(variable, type);
        }
      case .promoted:
        if (_isSubtype(type, types.promotionOf(current))) {
          return types.promoted(types.variableOf(current), type);
        }
      // The specification says nothing of these, but such a value is not null.
      case .nullable when !_algebra.subtypes.canBeNull(type):
        return _intersected(type, types.partOf(current));
      default:
        break;
    }
    return TypeId.none;
  }

  /// Tells that the first value of [local] has the type [written].
  void initialize(LocalId local, TypeId written) {
    final slot = local.index, fact = now._of(slot)!;
    if (_modifiers[slot]!.has(.isFinal)) return;
    now = now._with(slot, fact.copy(chain: _chainOf(local, fact, written)));
  }

  /// Tells that [local] has a new value of the type [written].
  void assign(LocalId local, TypeId written, {bool isUnassigned = false}) {
    final slot = local.index, fact = now._of(slot) ?? const _Fact();
    final facts = [...now._with(slot, fact)._facts];
    facts[slot] = fact.copy(
      chain: fact.isCaptured ? fact.chain : _chainOf(local, fact, written),
      isAssigned: true,
      isUnassigned: isUnassigned,
      version: ++_versions,
    );
    _forget(facts, slot);
    now = FlowState._(now._reach, facts);
  }

  List<TypeId> _chainOf(LocalId local, _Fact fact, TypeId written) {
    final chain = [
      for (final type in fact.chain)
        if (_isSubtype(written, type)) type,
    ];
    final declared = _declared[local.index]!;
    final current = chain.isEmpty ? declared : chain.last;
    if (written == current) return chain;
    final subtypes = _algebra.subtypes;
    final ofInterest = {
      if (subtypes.nonNull(declared) != declared) subtypes.nonNull(declared),
      for (final type in fact.tested) ...[type, subtypes.nonNull(type)],
    }..removeWhere((type) => _isSubtype(current, type));
    if (ofInterest.contains(written)) return [...chain, written];
    final possible = [
      for (final type in ofInterest)
        if (_isSubtype(written, type) && _isSubtype(type, current)) type,
    ];
    final best = [
      for (final type in possible)
        if (possible.every((other) => _isSubtype(type, other))) type,
    ];
    return best.length == 1 ? [...chain, best.single] : chain;
  }

  /// What is left of [type] for a value that does not have the type [tested].
  TypeId factor(TypeId type, TypeId tested) {
    if (_isSubtype(type, tested)) return TypeId.never;
    final types = _algebra.types;
    switch (types.kind(type)) {
      case .nullable:
        final part = factor(types.partOf(type), tested);
        return _isSubtype(TypeId.nullType, tested)
            ? part
            : types.nullable(part);
      case .futureOr:
        final part = types.partOf(type);
        final future = types.interface(_algebra.classes.future, [part]);
        if (_isSubtype(future, tested)) return factor(part, tested);
        return _isSubtype(part, tested) ? factor(future, tested) : type;
      default:
        return type;
    }
  }
}
