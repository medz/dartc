/// Finds versions of packages that fit together, or tells why there are none.
/// [PubGrub](https://github.com/dart-lang/pub/blob/master/doc/solver.md)
library;

import 'versions.dart';

part 'reasons.dart';

/// A version of a package, and what it needs.
abstract interface class Candidate() {
  Version get version;

  /// Why nobody can use it here, or null.
  String? get problem;

  /// The packages that it needs, and which versions of each.
  Map<Object, Versions> get needs;
}

/// Where the solver finds the versions of packages, each a `P`. Two that are
/// equal are the same package. Its text names it.
abstract interface class Catalog<P extends Object>() {
  /// All versions of [package], from the lowest on.
  Future<List<Candidate>> versionsOf(P package);

  /// Whether both are ways to get what has one name, so that only one can be.
  bool areRivals(P one, P other);

  /// The version of [package] to take if it fits.
  Version? favoriteOf(P package);
}

/// Gives the version of every package that [root] needs, itself included.
/// Throws a [SolveFailure] if there are none.
Future<Map<P, Candidate>> solveFor<P extends Object>(
  P root,
  Catalog<P> catalog,
) => _Solver<P>(root, catalog)._run();

final class SolveFailure(final String message) implements Exception {
  @override
  String toString() => message;
}

/// Which versions of a package are chosen: one of [versions], or perhaps none
/// at all.
final class _Term(final Versions versions, {required final bool orNone}) {
  _Term operator &(_Term other) =>
      _Term(versions & other.versions, orNone: orNone && other.orNone);

  _Term operator |(_Term other) =>
      _Term(versions | other.versions, orNone: orNone || other.orNone);

  _Term get opposite => _Term(versions.others, orNone: !orNone);

  bool get isImpossible => versions.isEmpty && !orNone;
  bool get isCertain => versions.isAny && orNone;

  /// Whether [other] is true whenever this is.
  bool implies(_Term other) => (this & other.opposite).isImpossible;
  bool excludes(_Term other) => (this & other).isImpossible;
}

/// Terms that are never all true.
final class _Conflict<P>(final Map<P, _Term> terms, final _Reason reason);

/// What is known about a package, because [reason] implies it, or because
/// somebody chose it.
final class _Step<P>(
  final P package,
  final _Term term,

  /// How many choices came before, and with this one.
  final int depth,
  final _Conflict<P>? reason,
);

final class _Solver<P extends Object>(
  final P _root,
  final Catalog<P> _catalog,
) {
  final _conflicts = <P, List<_Conflict<P>>>{};
  final _steps = <_Step<P>>[];

  /// What all steps say together.
  final _known = <P, _Term>{};
  final _chosen = <P, Candidate>{};
  final _versions = <P, List<Candidate>>{};

  /// The versions of each package whose needs are among the conflicts.
  final _covered = <(P, Object), Versions>{};

  Future<Map<P, Candidate>> _run() async {
    _add(
      _Conflict({
        _root: _Term(Versions.any, orNone: false).opposite,
      }, const _External('it is the root')),
    );
    P? next = _root;
    while (next != null) {
      _propagate(next);
      next = await _choose();
    }
    return _chosen;
  }

  void _add(_Conflict<P> conflict) {
    for (final package in conflict.terms.keys) {
      (_conflicts[package] ??= []).add(conflict);
    }
  }

  void _take(_Step<P> step) {
    _steps.add(step);
    final known = _known[step.package];
    _known[step.package] = known == null ? step.term : known & step.term;
  }

  /// Takes all that follows from what is known about [package].
  void _propagate(P package) {
    final changed = {package};
    while (changed.isNotEmpty) {
      final next = changed.first;
      changed.remove(next);
      // Newer conflicts say more.
      for (final conflict in [...?_conflicts[next]].reversed) {
        final (follows, open) = _follow(conflict);
        if (!follows) continue;
        if (open != null) {
          _derive(open, conflict);
          changed.add(open);
          continue;
        }
        final cause = _learn(conflict);
        final (_, turned) = _follow(cause);
        _derive(turned as P, cause);
        changed
          ..clear()
          ..add(turned);
        break;
      }
    }
  }

  void _derive(P package, _Conflict<P> reason) => _take(
    _Step(package, reason.terms[package]!.opposite, _chosen.length, reason),
  );

  /// Whether all terms of [conflict] are true, or all but that of one package,
  /// which it then gives.
  (bool, P?) _follow(_Conflict<P> conflict) {
    P? open;
    for (final MapEntry(key: package, value: term) in conflict.terms.entries) {
      final known = _known[package];
      if (known != null) {
        if (known.excludes(term)) return (false, null);
        if (known.implies(term)) continue;
      }
      if (open != null) return (false, null);
      open = package;
    }
    return (true, open);
  }

  /// Finds what of [conflict], whose terms are all true, was wrong from the
  /// start, and goes back to where that was not known yet.
  _Conflict<P> _learn(_Conflict<P> conflict) {
    var found = conflict;
    while (true) {
      if (_isFinal(found)) throw SolveFailure(_tell(found, _root));
      // The step that made it true, and the depth at which all others were.
      var last = -1, before = 1;
      late P package;
      for (final MapEntry(key: other, value: term) in found.terms.entries) {
        final at = _madeTrue(other, term);
        if (at > last) {
          if (last >= 0 && _steps[last].depth > before) {
            before = _steps[last].depth;
          }
          last = at;
          package = other;
        } else if (_steps[at].depth > before) {
          before = _steps[at].depth;
        }
      }
      final step = _steps[last];
      // What the step alone does not say of the term came from others.
      final rest = step.term & found.terms[package]!.opposite;
      if (!rest.isImpossible) {
        final depth = _steps[_madeTrue(package, rest.opposite)].depth;
        if (depth > before) before = depth;
      }
      if (before < step.depth || step.reason == null) {
        _goBack(before);
        if (!identical(found, conflict)) _add(found);
        return found;
      }
      final terms = {...found.terms}..remove(package);
      void join(P other, _Term term) {
        final known = terms[other];
        terms[other] = known == null ? term : known & term;
      }

      step.reason!.terms.forEach((other, term) {
        if (other != package) join(other, term);
      });
      if (!rest.isImpossible) join(package, rest.opposite);
      terms.removeWhere((_, term) => term.isCertain);
      found = _Conflict(terms, _Derived(found, step.reason!));
    }
  }

  bool _isFinal(_Conflict<P> conflict) =>
      conflict.terms.isEmpty ||
      conflict.terms.length == 1 &&
          conflict.terms.keys.first == _root &&
          !conflict.terms.values.first.orNone;

  /// The first step with which [term] of [package] was true.
  int _madeTrue(P package, _Term term) {
    _Term? known;
    for (final (i, step) in _steps.indexed) {
      if (step.package != package) continue;
      known = known == null ? step.term : known & step.term;
      if (known.implies(term)) return i;
    }
    throw StateError('Nothing implies the term of $package');
  }

  void _goBack(int depth) {
    final gone = <P>{};
    while (_steps.isNotEmpty && _steps.last.depth > depth) {
      final step = _steps.removeLast();
      gone.add(step.package);
      if (step.reason == null) _chosen.remove(step.package);
    }
    _known.removeWhere((package, _) => gone.contains(package));
    for (final step in _steps) {
      if (!gone.contains(step.package)) continue;
      final known = _known[step.package];
      _known[step.package] = known == null ? step.term : known & step.term;
    }
  }

  /// Chooses a version of a package that is needed. Gives a package about which
  /// more is known now, or null if all have a version.
  Future<P?> _choose() async {
    final open = {
      for (final MapEntry(key: package, value: term) in _known.entries)
        if (!term.orNone && !_chosen.containsKey(package))
          package: term.versions,
    };
    if (open.isEmpty) return null;
    // Asks for all at once, as that waits for a server.
    await Future.wait([
      for (final package in open.keys)
        if (!_versions.containsKey(package)) _load(package),
    ], eagerError: true);
    // That with the fewest ways to go on shows soonest if there is none.
    late P package;
    var fitting = const <Candidate>[];
    int? fewest;
    open.forEach((other, versions) {
      final all = _fitting(other, versions);
      if (fewest == null || all.length < fewest!) {
        (package, fitting, fewest) = (other, all, all.length);
      }
    });
    final term = _Term(open[package]!, orNone: false);
    if (_versions[package]!.isEmpty) {
      final any = _Term(.any, orNone: false);
      _add(_Conflict({package: any}, const _External('cannot be found')));
      return package;
    }
    if (fitting.isEmpty) {
      _add(_Conflict({package: term}, const _NoVersions()));
      return package;
    }
    final best = _best(package, fitting);
    if (best.problem case final problem?) {
      final same = _around(package, best, (it) => it.problem == problem);
      _add(
        _Conflict({package: _Term(same, orNone: false)}, _External(problem)),
      );
      return package;
    }
    var isPossible = true;
    best.needs.forEach((need, versions) {
      final conflict = _need(package, best, need as P, versions);
      isPossible &= conflict.terms.entries.any(
        (term) =>
            term.key != package &&
            !(_known[term.key]?.implies(term.value) ?? false),
      );
    });
    if (isPossible) {
      _chosen[package] = best;
      final only = _Term(.only(best.version), orNone: false);
      _take(_Step(package, only, _chosen.length, null));
    }
    return package;
  }

  Future<void> _load(P package) async {
    _versions[package] = await _catalog.versionsOf(package);
    for (final other in _versions.keys) {
      if (other == package || !_catalog.areRivals(package, other)) continue;
      final any = _Term(.any, orNone: false);
      _add(_Conflict({package: any, other: any}, const _Rivals()));
    }
  }

  List<Candidate> _fitting(P package, Versions versions) => [
    for (final candidate in _versions[package]!)
      if (versions.contains(candidate.version)) candidate,
  ];

  Candidate _best(P package, List<Candidate> fitting) {
    final favorite = _catalog.favoriteOf(package);
    Candidate? best;
    for (final candidate in fitting) {
      if (candidate.version == favorite) return candidate;
      if (best == null || !candidate.version.isEarly || best.version.isEarly) {
        best = candidate;
      }
    }
    return best!;
  }

  /// The conflict that [need] has to be one of [versions] with [candidate], and
  /// with those beside it that need the same. That there are many of them is
  /// then said only once.
  _Conflict<P> _need(
    P package,
    Candidate candidate,
    P need,
    Versions versions,
  ) {
    final same = _around(
      package,
      candidate,
      (it) => it.problem == null && '${it.needs[need]}' == '$versions',
    );
    final conflict = _Conflict<P>({
      package: _Term(same, orNone: false),
      need: _Term(versions.others, orNone: true),
    }, const _Needs());
    final key = (package, need);
    final covered = _covered[key];
    if (covered == null || !covered.contains(candidate.version)) {
      _covered[key] = covered == null ? same : covered | same;
      _add(conflict);
    }
    return conflict;
  }

  /// The versions of [package] around [candidate] that all pass [test].
  Versions _around(
    P package,
    Candidate candidate,
    bool Function(Candidate) test,
  ) {
    final all = _versions[package]!;
    var low = all.indexOf(candidate), high = low + 1;
    while (low > 0 && test(all[low - 1])) {
      low--;
    }
    while (high < all.length && test(all[high])) {
      high++;
    }
    return .between(
      low == 0 ? null : all[low].version,
      high == all.length ? null : all[high].version,
    );
  }
}
