import 'package:dartc_compiler/lir.dart';

import '../compact/archive.dart';
import '../compact/compiler.dart';

/// The same source call can disappear into its caller on one target and enter
/// a separate compact method on another. The callee's implementation file can
/// differ across systems, so the identity uses the caller's file and line.
typedef _SourceCall = (String, int, String, String);

_SourceCall _site(LirPlace caller, String callee) =>
    (caller.uri, caller.line, caller.function, callee);

Iterable<LirCall> _calls(LirFunction f) sync* {
  for (final b in f.blocks) {
    yield* b.instructions.whereType<LirCall>();
    if (b.terminator case Invoke(:final call)) yield call;
  }
}

final class StartupInlines._(
  final List<Set<_SourceCall>> _runs,
  final Set<String> _hostMembers,
) {
  factory(CompactCompiler compiler, List<List<String>> runs) {
    final functions = {for (final f in compiler.module.functions) f.name: f};
    final cached = <String, Set<_SourceCall>>{};
    Set<_SourceCall> inlined(String name) {
      final sites = <_SourceCall>{};
      for (final call in _calls(functions[name]!)) {
        for (var p = call.place; p != null; p = p.outer) {
          if (p.outer case final caller?) sites.add(_site(caller, p.function));
        }
      }
      return sites;
    }

    return StartupInlines._([
      for (final run in runs)
        {
          for (final name in run)
            ...cached.putIfAbsent(name, () => inlined(name)),
        },
    ], compiler.members.values.toSet());
  }

  List<List<int>> project(
    CompactCompiler compiler,
    HostCode methods,
    List<List<int>> entered,
  ) {
    final cold = {
      for (final (i, name) in methods.functions.keys.indexed) name: i,
    };
    final observed = {for (final run in _runs) ...run};
    final functions = {for (final f in compiler.module.functions) f.name: f};
    final sites = <_SourceCall, Set<String>>{};
    for (final f in compiler.module.functions) {
      for (final call in _calls(f)) {
        if (call case Call(:final symbol, place: final place?)) {
          final member = compiler.members[symbol];
          if (member == null) continue;
          final name = member.substring(member.indexOf('#') + 1);
          final site = _site(place, name);
          if (observed.contains(site)) (sites[site] ??= {}).add(symbol);
        }
      }
    }
    // A system-specific implementation can call routines that do not even
    // exist on the training host. Follow those definitions, including native
    // callers of compact helpers, until the call graph rejoins shared code.
    Set<int> dependencies(Iterable<String> roots) {
      final pending = roots.toList(), seen = <String>{}, ids = <int>{};
      while (pending.isNotEmpty) {
        final name = pending.removeLast();
        if (!seen.add(name)) continue;
        if (cold[name] case final ordinal?) ids.add(ordinal);
        for (final c in _calls(functions[name]!).whereType<Call>()) {
          final member = compiler.members[c.symbol];
          if (member != null && !_hostMembers.contains(member)) {
            pending.add(c.symbol);
          }
        }
      }
      return ids;
    }

    return [
      for (final (i, run) in entered.indexed)
        {
          ...run,
          ...dependencies({for (final key in _runs[i]) ...?sites[key]}),
        }.toList(),
    ];
  }
}
