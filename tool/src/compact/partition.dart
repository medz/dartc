import 'dart:collection';

/// How much work native execution avoids and the additional code it needs
/// beyond its compact entry. The runtime supplies a few required native roots.
final class NativeCost(
  final int bytes,
  final int work, {
  final bool required = false,
});

/// Cost incurred when execution crosses between the two representations.
final class BoundaryCost(
  final int from,
  final int to,
  final int nativeToCompact,
  final int compactToNative,
);

/// Selects whole native functions within [availableBytes]. For each byte
/// price a minimum cut maximizes avoided work minus crossings and code cost.
/// Adjacent solutions meet where their linear objectives cross. Each interior
/// solution narrows the number of distinct candidate costs that remain.
Set<int> selectNative(
  List<NativeCost> functions,
  List<BoundaryCost> boundaries,
  int availableBytes,
) {
  final mandatory = {
    for (final (i, f) in functions.indexed)
      if (f.required || f.bytes <= 0) i,
  };
  final floor = mandatory.fold(0, (n, i) => n + functions[i].bytes);
  if (floor > availableBytes) {
    throw StateError('Required native code needs $floor additional bytes.');
  }
  final network = _Placement(functions, boundaries, mandatory);
  var expanding = network.at(0);
  if (expanding.bytes <= availableBytes) return expanding.native;
  var fitting = network.score(mandatory);
  while (true) {
    final price =
        (expanding.work - fitting.work) / (expanding.bytes - fitting.bytes);
    final next = network.at(price);
    if (next.bytes == expanding.bytes || next.bytes == fitting.bytes) {
      return fitting.native;
    }
    if (next.bytes > availableBytes) {
      expanding = next;
    } else {
      fitting = next;
    }
  }
}

typedef _Cut = ({Set<int> native, int bytes, int work});

final class _Placement(
  final List<NativeCost> functions,
  final List<BoundaryCost> boundaries,
  final Set<int> mandatory,
) {
  _Cut score(Set<int> native) {
    var bytes = 0, work = 0;
    for (final i in native) {
      bytes += functions[i].bytes;
      work += functions[i].work;
    }
    for (final e in boundaries) {
      final a = native.contains(e.from), b = native.contains(e.to);
      if (a != b) work -= a ? e.nativeToCompact : e.compactToNative;
    }
    return (native: native, bytes: bytes, work: work);
  }

  _Cut at(double price) {
    final s = functions.length, t = s + 1, graph = _Flow(t + 1);
    for (final (i, f) in functions.indexed) {
      graph.edge(
        s,
        i,
        mandatory.contains(i) ? double.infinity : f.work.toDouble(),
      );
      if (f.bytes > 0) graph.edge(i, t, price * f.bytes);
    }
    for (final e in boundaries) {
      graph.edge(
        e.from,
        e.to,
        e.nativeToCompact.toDouble(),
        reverse: e.compactToNative.toDouble(),
      );
    }
    graph.cut(s, t);
    return score({
      for (var i = 0; i < s; i++)
        if (graph.level[i] >= 0) i,
    });
  }
}

final class _Arc(final int target, final int reverse, var double remaining);

/// Dinic's residual network. The last breadth-first search also identifies
/// the source side of the cut.
final class _Flow(final int size) {
  late final edges = List.generate(size, (_) => <_Arc>[]);
  late final level = List<int>.filled(size, -1);
  late final next = List<int>.filled(size, 0);

  void edge(int from, int to, double capacity, {double reverse = 0}) {
    final back = _Arc(from, edges[from].length, reverse);
    edges[from].add(_Arc(to, edges[to].length, capacity));
    edges[to].add(back);
  }

  bool _layers(int start, int end) {
    level.fillRange(0, size, -1);
    final queue = Queue<int>()..add(start);
    level[start] = 0;
    while (queue.isNotEmpty) {
      final here = queue.removeFirst();
      for (final e in edges[here]) {
        if (e.remaining <= 0 || level[e.target] >= 0) continue;
        level[e.target] = level[here] + 1;
        queue.add(e.target);
      }
    }
    return level[end] >= 0;
  }

  double _send(int from, int to, double flow) {
    if (from == to) return flow;
    final arcs = edges[from];
    while (next[from] < arcs.length) {
      final e = arcs[next[from]];
      if (e.remaining > 0 && level[e.target] == level[from] + 1) {
        final sent = _send(
          e.target,
          to,
          flow < e.remaining ? flow : e.remaining,
        );
        if (sent > 0) {
          e.remaining -= sent;
          edges[e.target][e.reverse].remaining += sent;
          return sent;
        }
      }
      next[from]++;
    }
    return 0;
  }

  void cut(int s, int t) {
    while (_layers(s, t)) {
      next.fillRange(0, size, 0);
      while (_send(s, t, double.infinity) > 0) {}
    }
  }
}
