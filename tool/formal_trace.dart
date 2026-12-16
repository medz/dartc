part of 'formal.dart';

/// Executes the allocator, map reader and collector LIR. Memory is sparse so
/// the generated code can use the same addresses as it does after mmap.
final class _HeapTrace(
  final int unit,
  final bool linux, {
  final bool fixed = false,
  bool open = true,
  final FrameUses? frames,
  final Map<int, HeapLayout>? shapes,
  final bool observers = false,
  final bool nativeResources = false,
}) {
  static const _abort = (library: 'libc', name: 'abort');
  static const _map = (library: 'libc', name: 'mmap');
  static const arena = 1 << 28, frame = 1 << 17, text = 1 << 18;
  static const _symbols = {
    heapState: 4096,
    heapLayouts: 4096 + heapStateBytes,
    heapSafepoints: 1 << 16,
    'anchor': text,
  };
  static final layouts = {
    1: HeapLayout(3, [0, 2]),
    2: HeapLayout(1, []),
    3: HeapLayout(0, [], stride: 8),
  };
  late final classes =
      shapes ??
      {
        1: layouts[1]!,
        2: layouts[2]!,
        if (!fixed) 3: layouts[3]!,
        if (!fixed) 7: HeapLayout(0, [], stride: 1),
        if (observers) ..._observerLayouts,
        if (nativeResources) 6: HeapLayout(6, [], weak: resourceFields),
      };
  late final code = {
    for (final f
        in HeapPlan(
          classes.values,
          everyAllocation: false,
          frames: frames,
        ).services(
          (map: _map, abort: _abort, anonymous: linux ? 32 : 4096),
          anchor: 'anchor',
          instructionBytes: unit,
          entries: {
            rememberStore,
            allocateBytes,
            allocateReferences,
            inArena,
            ...fixedAllocations.values,
            ...referenceAllocations.values,
            if (observers) ..._lifetimeEntries,
            if (nativeResources)
              ..._lifetimeEntries.where((e) => e != nextAttachment),
          },
        ))
      f.declaration: f,
  };
  final _memory = <int, int>{};
  final slots = <int>{}, objects = <int, int>{};
  final reads = <int>[], visited = <int>[];
  final readAt = <int>[];
  late String framePlan;
  final grants = <int>[];
  final fills = <(int, int, int)>[];
  int Function(int, int)? foreign;
  int Function(String, List<int>)? system;
  Map<String, int> constants = const {};
  void Function(Declaration, int)? observeLoad;
  void Function(Declaration, int, int)? observeBytes;
  void Function(int)? observeStore;
  void Function(int, int)? observeWrite;
  void Function(Declaration)? beforeCall;
  void Function(Declaration, List<int>, int)? afterCall;
  void Function(Declaration, int)? observeLeadingZeros;
  void Function(int)? observeMark;
  void Function(int)? afterTrace;
  var _sp = frame, collections = 0;

  this {
    data(heapLayouts, HeapLayout.encode(classes));
    if (open) call(collectGarbage, const []);
  }

  void data(String symbol, Uint8List bytes) {
    final start = _symbols[symbol]!;
    for (final (i, byte) in bytes.indexed) {
      _memory[start + i] = byte;
    }
  }

  int store(int at, int value, [int n = 8]) {
    observeStore?.call(at);
    observeWrite?.call(at, n);
    if (n == 4) observeMark?.call(at);
    if (at == _symbols[heapState]! + youngCursor) {
      grants.add(value - load(at));
    }
    for (var i = 0; i < n; i++) {
      _memory[at + i] = (value >> (8 * i)) & 255;
    }
    return value;
  }

  int load(int at, [int n = 8]) {
    var result = 0;
    for (var i = n - 1; i >= 0; i--) {
      result = (result << 8) | (_memory[at + i] ?? 0);
    }
    return result;
  }

  int _read(Declaration owner, int at, AccessWidth width) {
    observeLoad?.call(owner, at);
    observeBytes?.call(owner, at, width.bytes);
    final value = load(at, width.bytes);
    if (at > frame && at < frame + 12288 && (at - frame) % 4096 >= 16) {
      readAt.add(at - frame);
    }
    if (slots.contains(at)) {
      reads.add(objects[value]!);
    }
    if (width == heapFormat.tagWidth && objects.containsKey(at)) {
      visited.add(objects[at]!);
    }
    return value;
  }

  int _direct(Declaration target, List<int> args) {
    beforeCall?.call(target);
    final result = call(target, args);
    afterCall?.call(target, args, result);
    return result;
  }

  int call(Declaration id, List<int> args) {
    if (id.library == 'libc' && system != null) return system!(id.name, args);
    if (id == _abort) throw _abort;
    if (id == _map) return arena;
    if (id == (library: 'libc', name: 'memset')) {
      final [address, value, bytes] = args;
      fills.add((address, value, bytes));
      for (var i = 0; i < bytes; i++) {
        _memory[address + i] = value & 255;
      }
      return address;
    }
    if (id == collectGarbage) collections++;
    final fn = code[id]!;
    final before = _sp;
    final values = <ValueId, int>{};
    int read(ValueId v) => values[v]!;
    final blocks = {for (final b in fn.blocks) b.id: b};
    var block = fn.blocks.first;
    while (true) {
      for (final (i, p) in block.parameters.indexed) {
        values[p] = args[i];
      }
      for (final (v, op) in block.definitions) {
        final a = operandsOf(op).map(read).toList();
        if (op case CountZerosI64(trailing: false)) {
          observeLeadingZeros?.call(id, a.single);
        }
        values[v] = switch (op) {
          ConstI64(:final bits) => bits,
          DataAddress(:final symbol) => _symbols[symbol] ?? constants[symbol]!,
          FrameAddress() => frame,
          CopyI64() || RetainReference() => a.single,
          LoadReference(:final offset) => _read(id, a.single + offset, .word),
          StackSpace(:final bytes) => _sp -= bytes,
          LoadWord(:final offset, :final width) => _read(
            id,
            a.single + offset,
            width,
          ),
          StoreWord(:final offset, :final width) => store(
            a.first + offset,
            a.last,
            width.bytes,
          ),
          CallDirect(:final target) => _direct(target, a),
          CallAddress() => foreign!(a.first, a.last),
          _ => _calculate(op, a),
        };
      }
      final end = block.end;
      if (end is Return) {
        _sp = before;
        final result = read(end.value);
        if (id == collectGarbage) afterTrace?.call(result);
        return result;
      }
      final edge = switch (end) {
        Jump(:final edge) => edge,
        Branch(:final condition, :final yes, :final no) =>
          read(condition) != 0 ? yes : no,
        Return() => throw StateError('unreachable'),
      };
      args = edge.arguments.map(read).toList();
      block = blocks[edge.block]!;
    }
  }

  int allocate(int tag, [int elements = 0]) {
    final shape = classes[tag]!;
    return switch (shape.stride) {
      1 => call(allocateBytes, [tag, elements]),
      8 => call(allocateReferences, [tag, elements]),
      _ => call(allocateInitialized, [tag, shape.bytes]),
    };
  }
}
