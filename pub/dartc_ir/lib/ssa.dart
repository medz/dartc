/// SSA control flow shared by Dart MIR and native LIR.
library;

part 'src/heap_services.dart';
part 'src/operation.dart';
part 'src/throws.dart';

/// A top-level function, by its library and name.
typedef Declaration = ({String library, String name});

/// Identifies a definition or parameter within a function.
extension type const ValueId(int index) {}

/// Identifies a control-flow destination within a function.
extension type const BlockId(int index) {}

/// How a product that the libraries add to a term is rounded. The operators of
/// double round each step.
enum ProductMode() {
  /// term + left * right. An approximation polynomial may permit
  /// either a fused operation or the two separately rounded operations.
  accumulate,

  /// left * right - term, where term is the rounded product. The
  /// factors are reduced so that their split products stay in range.
  residual,
}

/// Scalar binary64 arithmetic. Each operation rounds separately, including
/// a product whose result is added to another value.
enum FloatArithmetic() {
  add,
  subtract,
  multiply,
  divide,
}

/// What a word is to the register allocator and the collector.
enum Lane() {
  /// Bits that only the operations on them interpret.
  word,

  /// The bits of a double.
  floating,

  /// An object, or zero.
  pointer,

  /// Any value in one word, which can be an object.
  general,

  /// An address that keeps nothing alive.
  address;

  bool get traced => this == pointer || this == general;
}

/// Logical register classes for a call. Dart signatures also describe
/// records and managed roots. A C prototype supplies the result lanes
/// or an indirect result. The ISA assigns physical registers, and words of
/// the caller's outgoing area to what they cannot hold.
final class const CallSignature({
  final Set<int> doubles = const {},
  final bool returnsDouble = false,
  final Set<int> references = const {},
  final bool returnsReference = false,
  final bool indirectResult = false,

  /// Whether the last argument is one that C does not know of. It comes in a
  /// register that takes no other.
  final bool context = false,
  final List<Lane> resultLanes = const [],

  /// How many registers the callee may change, in the order in which the ISA
  /// hands them out, or null for those of the C convention.
  final int? changes,
}) {
  /// The call that passes [parameters] and returns [results]. What it returns
  /// in [returnsDouble] and [returnsReference] is the first of several.
  new lanes(List<Lane> parameters, List<Lane> results)
    : this(
        doubles: {
          for (final (i, lane) in parameters.indexed)
            if (lane == .floating) i,
        },
        references: {
          for (final (i, lane) in parameters.indexed)
            if (lane.traced) i,
        },
        returnsDouble: results.firstOrNull == .floating,
        returnsReference: results.firstOrNull?.traced ?? false,
        resultLanes: results.length == 1 ? const [] : results,
      );

  /// Equal for signatures that say the same.
  Object get form => (
    doubles.join(' '),
    returnsDouble,
    references.join(' '),
    returnsReference,
    indirectResult,
    context,
    resultLanes.map((lane) => lane.index).join(' '),
    changes,
  );

  /// Whether the call returns a record or a C aggregate, lane by lane.
  bool get returnsLanes => resultLanes.isNotEmpty;
}

/// Value numbers are local to one function. Each parameter and definition
/// defines one number. Edges supply the parameters of their destination.
final class FunctionBody<O>(
  final Declaration declaration,
  Iterable<BasicBlock<O>> blocks, {
  final CallSignature signature = const CallSignature(),
}) {
  final List<BasicBlock<O>> blocks = .unmodifiable(blocks);

  FunctionBody<O> withBlocks(Iterable<BasicBlock<O>> blocks) =>
      FunctionBody(declaration, blocks, signature: signature);

  /// The parameters of the function, which are those of its first block.
  List<ValueId> get parameters => blocks.first.parameters;

  /// Fresh indices in definition order. A rewrite can replace entries
  /// without affecting the body or a concurrent analysis.
  Map<BlockId, BasicBlock<O>> indexBlocks() => {
    for (final b in blocks) b.id: b,
  };

  Map<ValueId, O> indexDefinitions() => {
    for (final b in blocks)
      for (final (id, op) in b.definitions) id: op,
  };

  /// First block number available to a transformation.
  int get blockLimit {
    var limit = 0;
    for (final b in blocks) {
      if (b.id.index >= limit) limit = b.id.index + 1;
    }
    return limit;
  }

  /// One more than the largest value number. Avoid a list of all IDs.
  late final int valueLimit = _valueLimit();

  int _valueLimit() {
    var limit = 0;
    for (final b in blocks) {
      for (final v in b.parameters) {
        if (v.index >= limit) limit = v.index + 1;
      }
      for (final (v, _) in b.definitions) {
        if (v.index >= limit) limit = v.index + 1;
      }
    }
    return limit;
  }
}

/// A [cold] block is rarely run: it keeps its place for analyses, and code
/// for it comes after the rest of the function.
final class BasicBlock<O>(
  final BlockId id,
  Iterable<ValueId> parameters,
  Iterable<(ValueId, O)> definitions,
  final Transfer end, {
  final bool cold = false,
}) {
  final List<ValueId> parameters = .unmodifiable(parameters);
  final List<(ValueId, O)> definitions = .unmodifiable(definitions);

  /// Whether [id] is a call here whose exceptions go to a handler. Only the
  /// call itself can end the block, so no body can take its place.
  bool catches(ValueId id) => switch (end) {
    Catch(:final call) => call == id,
    _ => false,
  };
}

final class Edge(
  final BlockId block, [
  Iterable<ValueId> arguments = const [],
]) {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

sealed class Transfer() {
  /// Every value read by the terminator, including outgoing arguments.
  List<ValueId> get inputs => switch (this) {
    Return(:final value, :final rest) => [value, ...rest],
    Jump(:final edge) => edge.arguments,
    Branch(:final condition, :final yes, :final no) => [
      condition,
      ...yes.arguments,
      ...no.arguments,
    ],
    Catch(:final next, :final handler) => [
      ...next.arguments,
      ...handler.arguments,
    ],
  };

  /// The edges that leave the block.
  List<Edge> get edges => const [];

  Transfer mapEdges(Edge Function(Edge) map) => switch (this) {
    Return() => this,
    Jump(:final edge) => Jump(map(edge)),
    Branch(:final condition, :final yes, :final no) => Branch(
      condition,
      map(yes),
      map(no),
    ),
    Catch(:final call, :final next, :final handler) => Catch(
      call,
      map(next),
      map(handler),
    ),
  };
}

/// A native aggregate can return several independent words in parallel.
final class Return(final ValueId value, [final List<ValueId> rest = const []])
    extends Transfer;

final class Jump(final Edge edge) extends Transfer {
  @override
  List<Edge> get edges => [edge];
}

final class Branch(final ValueId condition, final Edge yes, final Edge no)
    extends Transfer {
  @override
  List<Edge> get edges => [yes, no];
}

/// Ends a block after [call], its last definition. When that throws, control
/// goes to [handler], where the call has no value. No other edge enters
/// either destination, so each can hold what only its own path needs.
final class Catch(final ValueId call, final Edge next, final Edge handler)
    extends Transfer {
  @override
  List<Edge> get edges => [next, handler];
}

/// Rewrites the values and block destinations of a control transfer.
Transfer mapTransfer(
  Transfer end,
  ValueId Function(ValueId) value,
  BlockId Function(BlockId) block,
) {
  Edge edge(Edge e) => Edge(block(e.block), e.arguments.map(value));
  return switch (end) {
    Return(value: final id, :final rest) => Return(
      value(id),
      rest.map(value).toList(),
    ),
    Jump(edge: final e) => Jump(edge(e)),
    Branch(:final condition, :final yes, :final no) => Branch(
      value(condition),
      edge(yes),
      edge(no),
    ),
    Catch(:final call, :final next, :final handler) => Catch(
      value(call),
      edge(next),
      edge(handler),
    ),
  };
}

/// A general value is one word that can hold any value a program passes
/// where its representation is not known statically:
/// - 0 is null.
/// - An odd word 2n+1 is an int n in [-2^62, 2^62).
/// - [falseWord] and [trueWord] are the two bool instances.
/// - Any other word is an object whose header starts with its class tag.
///   An int outside the small range is an object with one raw field, so
///   every int has exactly one representation.
const falseWord = 2, trueWord = 6;

/// The scalars a general value can hold without a reference of their own.
enum Scalar() {
  integer,
  boolean,
  floating,
}

/// The tags that classify a general value. `none` and `boolean` are never
/// allocated, and `boolean` follows `integer`. A String has one tag for each
/// code unit width.
typedef GeneralTags = ({
  int none,
  int integer,
  int boolean,
  int floating,
  int narrow,
  int wide,
});

/// Each String service is a runtime function. Allocating ones can collect.
const copyString = (library: 'dartc:runtime', name: 'copyString');
const joinStrings = (library: 'dartc:runtime', name: 'joinStrings');
const stringUtf8 = (library: 'dartc:runtime', name: 'stringUtf8');

/// [stringUtf8] returns its argument when it is narrow ASCII, and otherwise a new UTF-8 copy with
/// the same layout, so either has a UTF-8 view after its count word.
const stringSignatures = {
  copyString: CallSignature(references: {0, 2}),
  joinStrings: CallSignature(returnsReference: true),
  stringUtf8: CallSignature(references: {0}, returnsReference: true),
};

/// The functions of `dart:core` that make the text of numbers. Every unit of
/// it is narrow, and what only looks at it can have it in another form.
const integerString = (library: 'dart:core', name: '_intText');
const floatingString = (library: 'dart:core', name: '_doubleText');

/// The candidates whose dependencies are all available, callees first.
/// Each ready declaration removes its edges once. Unknown callees and
/// cycles keep their dependents out of the order.
Set<Declaration> calleeOrder(
  Iterable<Declaration> candidates,
  Iterable<Declaration> Function(Declaration) dependencies,
) {
  final counts = <Declaration, int>{},
      users = <Declaration, List<Declaration>>{};
  final ready = <Declaration>[], acyclic = <Declaration>{};
  for (final id in candidates) {
    var count = 0;
    for (final callee in dependencies(id)) {
      (users[callee] ??= []).add(id);
      count++;
    }
    counts[id] = count;
    if (count == 0) ready.add(id);
  }
  while (ready.isNotEmpty) {
    final id = ready.removeLast();
    acyclic.add(id);
    for (final user in users[id] ?? const <Declaration>[]) {
      final left = counts[user]! - 1;
      counts[user] = left;
      if (left == 0) ready.add(user);
    }
  }
  return acyclic;
}

/// An instance's trace uses field indices. Lowering assigns byte offsets.
typedef InstanceEdges = ({List<int> strong, WeakFields? weak});

/// The key and value of a property are both omitted from strong tracing.
/// Only the key can make the value reachable. A finalization token in Dart
/// remains an ordinary strong field of its registration.
final class WeakFields {
  new reference(int target) : slots = [target], native = null;
  new property(int key, int value) : slots = [key, value], native = null;
  new event(int target, int detach, int owner)
    : slots = [target, detach, owner],
      native = null;
  new attachment({
    required int target,
    required int callback,
    required int token,
    required int charge,
    int? detach,
    int? owner,
  }) : slots = [target, ?detach, ?owner],
       native = (callback: callback, token: token, charge: charge);

  final List<int> slots;
  final ({int callback, int token, int charge})? native;

  bool get dartEvent => slots.length == 3 && native == null;
}

/// Write one UTF-8 string followed by a line feed in the root zone.
const consoleLine = (library: 'dartc:runtime', name: 'consoleLine');
const errorNumber = (library: 'dartc:runtime', name: 'errorNumber');
const monotonicTime = (library: 'dartc:runtime', name: 'monotonicTime');
const wallTime = (library: 'dartc:runtime', name: 'wallTime');

/// Enters the kernel of Linux with a number and six arguments.
const enterKernel = (library: 'linux', name: 'enter');
const ticksPerSecond = 1000000000;

const commandError = (library: 'dartc:runtime', name: 'commandError');

const nativeAllocate = (library: 'libc', name: 'malloc');
const nativeFree = (library: 'libc', name: 'free');

const openLibrary = (library: 'libc', name: 'dlopen');
const findSymbol = (library: 'libc', name: 'dlsym');
const closeLibrary = (library: 'libc', name: 'dlclose');

/// Lets C call back on the current thread from now on, and on no other.
const claimCallbacks = (library: 'dartc:runtime', name: 'claimCallbacks');

/// Ends the process on any other thread.
const checkCallbackThread = (
  library: 'dartc:runtime',
  name: 'checkCallbackThread',
);

/// The address of what the isolate has for itself, in a program that starts any.
/// The register that holds it is only right while the program runs.
const currentIsolate = (library: 'dartc', name: 'isolate');

/// The address of a word that all isolates share. It starts with zero.
const sharedWord = (library: 'dartc', name: 'shared');

/// The code of [trampolineCount] functions that C can call. Each has an
/// address of its own for the arguments of C to go on with, whose place is
/// [trampolineDistance] bytes after the first function. There are
/// [trampolineDataBytes] for each, which start with the address to go to.
const trampolines = (library: 'dartc:runtime', name: 'trampolines');
const trampolineCount = 64;
const trampolineBytes = 12;
const trampolineDataBytes = 32;

/// Where among them [currentIsolate] of who made the function is.
const trampolineIsolate = 24;
const trampolineDistance = 1 << 16;

/// Replaces a naturally aligned word, whose address is the first argument, by
/// the third if it is the second, and returns the old value. The one step
/// both acquires and releases.
const compareExchange = (library: 'dartc:atomic', name: 'compareExchange');

/// A C object at a byte offset. Its address is never a managed root.
enum ForeignFormat() {
  signed,
  unsigned,
  floating,
  aggregate,
  pointer,
  none,
}

final class const ForeignStorage(final ForeignFormat format, final int bytes);

/// The caller and callee see the same projection of a resolved C prototype.
/// Each bank is floating (true) or integer (false), in memory order.
final class const ForeignValue(
  final ForeignStorage storage,
  final List<bool> banks, {
  required final int stride,
  required final int? stack,
  required final bool indirect,
});

/// What a function that C calls has as its isolate.
enum EntryIsolate() {
  /// The function runs where C got it, or needs none.
  current,

  /// The words of a trampoline lead to it.
  ofContext,

  /// It lasts as long as the call.
  fresh,
}

final class const ForeignPrototype(
  final List<ForeignValue> arguments,
  final ForeignValue result,
  final int stackBytes, {

  /// Whether some arguments have no parameter that names them.
  final bool variadic = false,

  /// Whether C can run nothing of the program before it returns.
  final bool leaf = false,

  /// As [CallSignature.context].
  final bool context = false,
}) {
  ForeignPrototype withContext() =>
      ForeignPrototype(arguments, result, stackBytes, context: true);

  int get arity =>
      arguments.fold(0, (n, p) => n + p.banks.length) +
      (result.indirect ? 1 : 0) +
      (context ? 1 : 0);

  CallSignature get registers {
    final inputs = arguments.expand((p) => p.banks);
    final composite = result.storage.format == .aggregate;
    return CallSignature(
      doubles: {
        for (final (i, fp) in inputs.indexed)
          if (fp) i,
      },
      returnsDouble: result.banks.firstOrNull ?? false,
      indirectResult: result.indirect,
      context: context,
      resultLanes: composite
          ? [for (final fp in result.banks) fp ? .floating : .word]
          : const [],
    );
  }
}

/// The dominator tree of the blocks reachable from the first one.
final class Dominators<O>(Iterable<BasicBlock<O>> body) {
  final _parents = <BlockId, BlockId>{};
  final _predecessors = <BlockId, List<BlockId>>{};
  late final Map<BlockId, int> _rank;

  /// The reached blocks. Only a loop's back edge leads to an earlier one.
  late final List<BlockId> order;

  this {
    final blocks = {for (final b in body) b.id: b};
    for (final b in body) {
      for (final edge in b.end.edges) {
        (_predecessors[edge.block] ??= []).add(b.id);
      }
    }
    final entry = body.first.id;
    final visited = <BlockId>{entry}, postorder = <BlockId>[];
    final pending = [(entry, body.first.end.edges.iterator)];
    while (pending.isNotEmpty) {
      final (id, successors) = pending.last;
      if (!successors.moveNext()) {
        postorder.add(id);
        pending.removeLast();
      } else {
        final next = successors.current.block;
        if (visited.add(next)) {
          pending.add((next, blocks[next]!.end.edges.iterator));
        }
      }
    }
    order = postorder.reversed.toList();
    _rank = {for (final (i, id) in postorder.indexed) id: i};
    // Reverse postorder gives a known predecessor before every other block.
    _parents[entry] = entry;
    for (var changed = true; changed;) {
      changed = false;
      for (final block in order.skip(1)) {
        final parent = _predecessors[block]!
            .where(_parents.containsKey)
            .reduce(common);
        if (_parents[block] != parent) {
          _parents[block] = parent;
          changed = true;
        }
      }
    }
  }

  /// The last block that every path to [a] and every path to [b] passes.
  BlockId common(BlockId a, BlockId b) {
    while (a != b) {
      if (_rank[a]! < _rank[b]!) {
        a = _parents[a]!;
      } else {
        b = _parents[b]!;
      }
    }
    return a;
  }

  /// The block that every path to [block] passes last before it.
  BlockId parent(BlockId block) => _parents[block]!;

  /// The blocks of each loop by its header, which every way in passes.
  late final Map<BlockId, Set<BlockId>> loops = {
    for (final header in order)
      if (_returns(header).toList() case final pending when pending.isNotEmpty)
        header: _loop(header, pending),
  };

  Iterable<BlockId> _returns(BlockId header) => (_predecessors[header] ?? [])
      .where((b) => reaches(b) && dominates(header, b));

  Set<BlockId> _loop(BlockId header, List<BlockId> pending) {
    final blocks = {header};
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (blocks.add(id)) pending.addAll(_predecessors[id]!.where(reaches));
    }
    return blocks;
  }

  bool reaches(BlockId block) => _parents.containsKey(block);

  bool dominates(BlockId ancestor, BlockId block) {
    // A dominator finishes after everything it dominates.
    while (_rank[block]! < _rank[ancestor]!) {
      block = _parents[block]!;
    }
    return block == ancestor;
  }
}
