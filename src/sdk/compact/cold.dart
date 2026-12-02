import 'dart:typed_data';

import 'dart:_heap/machine.dart' as m;
import 'dart:_heap/objects.dart' as o;
import 'dart:_heap/collector.dart' as gc;

// These compiler-private entries receive their machine implementations after lowering.
Never _unbound() =>
    throw UnsupportedError('Unlinked compact compiler runtime.');
int coldImageAddress() => _unbound();
int coldSymbol(int id) => _unbound();
int coldOrdinal(int address) => _unbound();
int coldHost(int signature, int address, int words, int frame) => _unbound();
int coldBatch(int pc, int cursor, int registers, int state) => _unbound();
int _n32(int p, int index) => m.load32(p + index * 4);
int _word(int p, int index) => m.load64(p + index * 8);
void _put(int p, int index, int v) => m.store64(p + index * 8, v);

// The raw interpreter stack owns its storage. Only active root-bank elements
// are populated. Popping a frame clears references before slots can be reused.
final class _Frame {
  _Frame? child, handoff;
  Int64List? storage;
  List<Object?> kept = const [];
  int temporary = 0,
      capacity = 0,
      body = 0,
      image = 0,
      bindings = 0,
      code = 0,
      sigs = 0,
      header = 0,
      regs = 0,
      scratch = 0;
  int ip = 0,
      cursor = 0,
      block = 0,
      previousRoots = 0,
      entryRoots = 0,
      callResults = 0;
  void activate(
    _Frame? parent,
    int newBody,
    int newImage,
    int newBindings,
    int sourceBase,
    int gate,
    int roots,
  ) {
    handoff = roots == 0 ? parent : null;
    body = newBody;
    image = newImage;
    bindings = newBindings;
    entryRoots = roots;
    final cells = m.load32(body),
        cap = m.load32(body + 8),
        needed = 4 + cells + cap + 6,
        rs = m.load32(body + 12) + cap;
    if (capacity < needed) {
      storage = Int64List(needed);
      capacity = needed;
      header = m.addressOf(storage!) + coldPayloadOffset;
    }
    if (o.lengthOf(kept) < rs) kept = List<Object?>.filled(rs, null);
    regs = header + 32;
    scratch = regs + cells * 8;
    code = body + m.load32(body + 20);
    sigs = image + m.load32(image + 8);
    _put(header, 0, parent == null ? 0 : parent.header);
    _put(header, 1, gate);
    _put(header, 2, sourceBase << 32);
    _put(header, 3, 0);
  }

  void dropArgs() {
    for (var i = 0; i < temporary; i++)
      o.storeReference(kept, previousRoots + i, null);
    temporary = 0;
  }

  void finishArgs() {
    handoff?.dropArgs();
    handoff = null;
    if (entryRoots != 0) {
      final limit = _word(header, 1);
      for (var at = entryRoots; at < limit; at += 8) m.store64(at, 0);
      entryRoots = 0;
    }
  }

  void keepArgs(int sig, int n) {
    for (var i = 0; i < n; i++) {
      if (m.load8(sig + 2 + i) == 2) {
        final v = _word(scratch, i);
        if (v != 0)
          o.storeReference(kept, previousRoots + temporary++, o.objectAt(v));
      }
    }
  }

  void release() {
    finishArgs();
    for (var i = 0; i < previousRoots; i++) o.storeReference(kept, i, null);
    previousRoots = 0;
  }

  int get byte => m.load8(ip++);
  int u() {
    var at = ip;
    final first = m.load8(at++);
    if (first < 128) {
      ip = at;
      return first;
    }
    var v = first & 127, k = 7;
    while (true) {
      final y = m.load8(at++);
      v |= (y & 127) << k;
      if (y < 128) {
        ip = at;
        return v;
      }
      k += 7;
    }
  }

  int s() {
    final z = u();
    return (z >>> 1) ^ -(z & 1);
  }

  int arg() {
    final b = m.load8(ip);
    if (b < 128) {
      ip++;
      return cursor - ((b >>> 1) ^ -(b & 1));
    }
    return cursor - s();
  }

  int operand() => _word(regs, arg());
  int symbol(int id) => coldSymbol(_n32(bindings, id));
  int signature(int id) => image + _n32(sigs, id);
  void enter(int n, int argc, int words) {
    block = n;
    final q = body + 28 + 8 * n;
    ip = code + m.load32(q);
    cursor = m.load32(q + 4);
    final np = u();
    ip += (np + 3) ~/ 4;
    if (np != argc) throw StateError('bad transfer');
    for (var i = 0; i < np; i++) _put(regs, cursor++, _word(words, i));
  }

  void safepoint() {
    m.store32(header + 16, u());
    final count = u();
    var id = 0;
    for (var i = 0; i < count; i++) {
      id += u();
      final bits = _word(regs, id);
      o.storeReference(kept, i, bits == 0 ? null : o.objectAt(bits));
    }
    for (var i = count; i < previousRoots; i++) o.storeReference(kept, i, null);
    previousRoots = count;
    finishArgs();
  }

  /// The native instruction loop returns only for an external address or a
  /// division/shift whose exceptional case needs Dart semantics.
  int _slowOperation(int op) {
    if (op == 3 || op == 4) return symbol(u());
    final a = operand(), b = operand();
    return switch (op) {
      19 => a ~/ b,
      20 => a.remainder(b),
      24 => a << b,
      25 => a >> b,
      26 => a >>> b,
      _ => throw StateError('Unexpected compact instruction $op.'),
    };
  }

  int call(int op) {
    if (op == 11) {
      final n = operand();
      callResults = 1;
      safepoint();
      return gc.allocate(n);
    }
    final local = op == 9 ? u() : 0,
        sg = u(),
        sig = signature(sg),
        k = m.load8(sig + 1);
    callResults = m.load8(sig) == 4 ? 0 : 1;
    final address = op == 9 ? symbol(local) : operand();
    for (var i = 0; i < k; i++) _put(scratch, i, operand());
    safepoint();
    final id = coldOrdinal(address);
    if (id != 0) {
      try {
        keepArgs(sig, k);
        return coldExecuteEntry(id - 1, scratch, _word(header, 1), 0);
      } catch (_) {
        dropArgs();
        rethrow;
      }
    }
    return coldHost(sg, address, scratch, header);
  }

  int edge(bool take, int supplied) {
    final dest = block + s(), n = u();
    for (var i = 0; i < n; i++) {
      final x = operand();
      if (take) _put(scratch, supplied + i, x);
    }
    return take ? (dest << 20) | (supplied + n) : 0;
  }

  int run(int words, int argc) {
    enter(0, argc, words);
    final batchState = scratch + m.load32(body + 8) * 8;
    _put(batchState, 2, body);
    _put(batchState, 3, code);
    _put(batchState, 4, scratch);
    _put(batchState, 5, bindings);
    while (true) {
      var op = byte;
      if (op <= 97 && op != 9 && op != 10 && op != 11) {
        _put(batchState, 1, block);
        ip = coldBatch(ip - 1, cursor, regs, batchState);
        cursor = m.load64(batchState);
        block = _word(batchState, 1);
        op = byte;
      }
      if (op < 96) {
        if (op == 9 || op == 10 || op == 11) {
          final x = call(op);
          if (callResults != 0) _put(regs, cursor++, x);
        } else {
          final value = _slowOperation(op);
          _put(regs, cursor++, value);
        }
        continue;
      }
      if (op == 99) return operand();
      if (op == 98) return 0;
      if (op == 100) {
        final e = operand(), st = operand();
        Error.throwWithStackTrace(o.objectAt(e), o.objectAt(st) as StackTrace);
      }
      var target = 0;
      if (op == 96) {
        target = edge(true, 0);
      } else if (op == 97) {
        final test = operand() != 0;
        final yes = edge(test, 0), no = edge(!test, 0);
        target = test ? yes : no;
      } else if (op == 101) {
        final c = byte;
        var ok = true, count = 0;
        try {
          final v = call(c);
          count = callResults;
          if (count != 0) _put(scratch, 0, v);
        } catch (e, st) {
          _put(header, 3, 0);
          ok = false;
          count = 2;
          _put(scratch, 0, m.addressOf(e));
          _put(scratch, 1, m.addressOf(st));
        }
        final yes = edge(ok, ok ? count : 0), no = edge(!ok, ok ? 0 : count);
        target = ok ? yes : no;
      } else {
        throw StateError('unreachable');
      }
      enter(target >> 20, target & 0xfffff, scratch);
    }
  }
}

_Frame? _active, _first;
int coldActiveFrame() => _active?.header ?? 0;

/// Resolves the relative source position only when a trace needs it.
int coldFramePlace(int frame) {
  final source = m.load32(frame + 16) - 1;
  if (source < 0) return 0;
  return m.load32(frame + 20) + ((source >>> 1) ^ -(source & 1));
}

int coldExecuteEntry(int id, int wordsAddress, int gate, int rootStart) {
  final img = coldImageAddress(),
      body = img + _n32(img + 16, id),
      sig = img + _n32(img + m.load32(img + 8), m.load32(body + 24)),
      argc = m.load8(sig + 1);
  final prior = _active;
  final f = prior == null ? (_first ??= _Frame()) : (prior.child ??= _Frame());
  f.activate(
    prior,
    body,
    img,
    img + _n32(img + m.load32(img + 12), id),
    _n32(img + 16, m.load32(img + 4) + id),
    gate,
    rootStart,
  );
  _active = f;
  try {
    return f.run(wordsAddress, argc);
  } finally {
    f.release();
    _active = prior;
  }
}
