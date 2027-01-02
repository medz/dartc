/// SSA control flow shared by Dart MIR and native LIR.
library;

import 'dart:typed_data';

part 'src/c_values.dart';
part 'src/dominators.dart';
part 'src/heap_services.dart';
part 'src/names.dart';
part 'src/operation.dart';
part 'src/tables.dart';
part 'src/thread_services.dart';
part 'src/throws.dart';
part 'src/transfers.dart';
part 'src/widths.dart';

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

  /// How many of the last arguments the caller leaves out, as what becomes of
  /// them does not matter. Their registers can hold anything.
  final int unset = 0,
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

  @override
  int get hashCode => Object.hash(
    doubles.length,
    returnsDouble,
    references.length,
    returnsReference,
    indirectResult,
    context,
    resultLanes.length,
    changes,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallSignature &&
          returnsDouble == other.returnsDouble &&
          returnsReference == other.returnsReference &&
          indirectResult == other.indirectResult &&
          context == other.context &&
          changes == other.changes &&
          unset == other.unset &&
          doubles.length == other.doubles.length &&
          doubles.containsAll(other.doubles) &&
          references.length == other.references.length &&
          references.containsAll(other.references) &&
          resultLanes.length == other.resultLanes.length &&
          resultLanes.indexed.every((l) => l.$2 == other.resultLanes[l.$1]);

  /// Whether the call returns a record or a C aggregate, lane by lane.
  bool get returnsLanes => resultLanes.isNotEmpty;
}

/// Value numbers are local to one function. Each parameter and definition
/// defines one number. Edges supply the parameters of their destination.
final class FunctionBody<O extends Operation>._(
  final Declaration declaration,
  final List<BasicBlock<O>> blocks,
  final CallSignature signature,
) {
  new(
    Declaration declaration,
    Iterable<BasicBlock<O>> blocks, {
    CallSignature signature = const CallSignature(),
  }) : this._(declaration, .unmodifiableOf(blocks), signature);

  /// This function with [blocks], or this one itself if they are its own.
  FunctionBody<O> withBlocks(Iterable<BasicBlock<O>> blocks) {
    if (identical(blocks, this.blocks)) return this;
    if (blocks is List<BasicBlock<O>> &&
        blocks.length == this.blocks.length &&
        sameValues(blocks, this.blocks)) {
      return this;
    }
    final next = FunctionBody(declaration, blocks, signature: signature);
    if (next.blocks.length != this.blocks.length) return next;
    if (blocks is! List<BasicBlock<O>> &&
        sameValues(next.blocks, this.blocks)) {
      return this;
    }
    if (_dominators != null && _hasPathsOf(next)) {
      next._dominators = _dominators;
    }
    return next;
  }

  /// Whether [other], with as many blocks, has the same ones at the same
  /// places with the same edges, so that the same paths lead through it.
  bool _hasPathsOf(FunctionBody<O> other) {
    for (var i = 0; i < blocks.length; i++) {
      final a = blocks[i], b = other.blocks[i];
      if (identical(a, b)) continue;
      if (a.id != b.id) return false;
      if (identical(a.end, b.end)) continue;
      final from = a.end.edges, to = b.end.edges;
      if (from.length != to.length) return false;
      for (var e = 0; e < from.length; e++) {
        if (from[e].block != to[e].block) return false;
      }
    }
    return true;
  }

  /// This function without the answers below, which take more room than it
  /// does. One that waits for the next phase needs none but its callees.
  FunctionBody<O> get atRest =>
      FunctionBody<O>._(declaration, blocks, signature).._callees = _callees;

  /// The parameters of the function, which are those of its first block.
  List<ValueId> get parameters => blocks.first.parameters;

  /// The declarations this function calls or references.
  /// Each is here once.
  List<Declaration> get callees => _callees ??= _findCallees();
  List<Declaration>? _callees;

  List<Declaration> _findCallees() {
    final found = <Declaration>{};
    for (final b in blocks) {
      if (!b.names) continue;
      for (final (_, op) in b.definitions) {
        if (op.trait?.names ?? false) found.addAll(op.callees);
      }
    }
    return found.isEmpty ? const [] : .unmodifiableOf(found);
  }

  /// Whether an operation here is a [trait].
  bool has(Trait trait) => _traits >> trait.index & 1 != 0;
  late final int _traits = _findTraits();

  int _findTraits() {
    var traits = 0;
    for (final b in blocks) {
      traits |= b._traits;
    }
    return traits;
  }

  Dominators<O> get dominators => _dominators ??= Dominators.of(blockTable);
  Dominators<O>? _dominators;

  /// The blocks, what defines each value and the blocks with an edge to each
  /// one, once for each edge.
  late final NumberedBlocks<O> blockTable = NumberedBlocks(blocks);
  late final ValueTable<O> operations = _operations();
  late final Incoming<O> incoming = Incoming(this);

  /// What the edges pass to each parameter.
  late final ValueTable<List<ValueId>> arguments = _arguments();

  ValueTable<List<ValueId>> _arguments() {
    final passed = ValueTable<List<ValueId>>(valueLimit);
    for (final b in blocks) {
      for (final Edge(:block, :arguments) in b.end.edges) {
        if (arguments.isEmpty) continue;
        final parameters = blockTable[block]!.parameters;
        for (var i = 0; i < arguments.length; i++) {
          (passed[parameters[i]] ??= []).add(arguments[i]);
        }
      }
    }
    return passed;
  }

  /// The block that defines each value or has it as a parameter.
  late final ValueTable<BlockId> homes = _homes();

  ValueTable<BlockId> _homes() {
    final homes = ValueTable<BlockId>(valueLimit);
    for (final b in blocks) {
      for (final p in b.parameters) {
        homes[p] = b.id;
      }
      for (final (id, _) in b.definitions) {
        homes[id] = b.id;
      }
    }
    return homes;
  }

  /// The number of reads, including repeated reads in one block.
  int usesOf(ValueId id) => _uses[id.index];
  late final _uses = useCounts(blocks, valueLimit);

  /// The blocks that read each value, each once.
  late final ValueTable<List<BlockId>> readers = _readers();

  ValueTable<List<BlockId>> _readers() {
    final readers = ValueTable<List<BlockId>>(valueLimit);
    for (final b in blocks) {
      void read(ValueId v) {
        final known = readers[v];
        if (known == null) {
          readers[v] = [b.id];
        } else if (known.last != b.id) {
          known.add(b.id);
        }
      }

      for (final (_, op) in b.definitions) {
        for (final input in op.inputs) {
          read(input);
        }
      }
      for (final input in b.end.inputs) {
        read(input);
      }
    }
    return readers;
  }

  ValueTable<O> _operations() {
    final table = ValueTable<O>(valueLimit);
    for (final b in blocks) {
      for (final (id, op) in b.definitions) {
        table[id] = op;
      }
    }
    return table;
  }

  /// First block number available to a transformation.
  int get blockLimit => blockTable.limit;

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
final class BasicBlock<O extends Operation>._(
  final BlockId id,
  final List<ValueId> parameters,
  final List<(ValueId, O)> definitions,
  final Transfer end,
  final bool cold,
) {
  new(
    BlockId id,
    Iterable<ValueId> parameters,
    Iterable<(ValueId, O)> definitions,
    Transfer end, {
    bool cold = false,
  }) : this._(id, lasting(parameters), .unmodifiableOf(definitions), end, cold);

  /// This block with what is given in place of its own.
  BasicBlock<O> changed({
    BlockId? id,
    Iterable<ValueId>? parameters,
    Iterable<(ValueId, O)>? definitions,
    Transfer? end,
    bool? cold,
  }) => ._(
    id ?? this.id,
    parameters == null ? this.parameters : lasting(parameters),
    definitions == null ? this.definitions : .unmodifiableOf(definitions),
    end ?? this.end,
    cold ?? this.cold,
  );

  /// This block with what [map] gives for each operation, or this one itself
  /// if they all stay.
  BasicBlock<O> replacing(O Function(ValueId, O) map) {
    List<(ValueId, O)>? replaced;
    for (var i = 0; i < definitions.length; i++) {
      final (id, op) = definitions[i];
      final next = map(id, op);
      if (!identical(next, op)) {
        (replaced ??= definitions.toList(growable: false))[i] = (id, next);
      }
    }
    return replaced == null ? this : changed(definitions: replaced);
  }

  /// Whether an operation here is a [trait].
  bool has(Trait trait) => _traits >> trait.index & 1 != 0;

  /// Whether an operation here names a function.
  bool get names => _traits & _naming != 0;
  static const _naming = 1 << 62;

  /// Whether an operation here, other than a call of a function that it names,
  /// may let the collector run.
  bool get collects => _traits & _collecting != 0;
  static const _collecting = 1 << 61;

  late final int _traits = _findTraits();

  int _findTraits() {
    var traits = 0;
    for (final (_, op) in definitions) {
      if (op.trait case final trait?) {
        traits |=
            1 << trait.index |
            (trait.names ? _naming : 0) |
            (trait.collects ? _collecting : 0);
      }
    }
    return traits;
  }

  /// Whether [id] is a call here whose exceptions go to a handler. The
  /// call must end its block, and each destination belongs to that call alone.
  bool catches(ValueId id) => switch (end) {
    Catch(:final call) => call == id,
    _ => false,
  };
}

/// Whether two lists of one length hold the same values.
bool sameValues<T>(List<T> a, List<T> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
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
/// allocated, and `integer` follows `boolean`. A String has one tag for each
/// code unit width.
typedef GeneralTags = ({
  int none,
  int boolean,
  int integer,
  int floating,
  int narrow,
  int wide,
});

/// Each String service is a runtime function. Allocating ones can collect.
const copyString = Declaration(library: 'dartc:runtime', name: 'copyString');
const joinStrings = Declaration(library: 'dartc:runtime', name: 'joinStrings');

final stringSignatures = {
  copyString: CallSignature(references: {0, 2}),
  joinStrings: CallSignature(returnsReference: true),
};

/// The functions of `dart:core` that make the text of numbers. Every unit of
/// it is narrow, and what only looks at it can have it in another form.
const integerString = Declaration(library: 'dart:core', name: '_intText');
const floatingString = Declaration(library: 'dart:core', name: '_doubleText');

/// The functions of `dart:core` that give the text of one unit and compare two
/// texts. What compares such a text can compare the unit.
const unitText = Declaration(library: 'dart:core', name: '_textOfUnit');
const textEquals = Declaration(
  library: 'dart:core',
  name: '_textEquals<object,object>',
);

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
  }) : slots = [target],
       native = (callback: callback, token: token, charge: charge);

  final List<int> slots;
  final ({int callback, int token, int charge})? native;

  bool get dartEvent => slots.length == 3 && native == null;
}

/// Write one UTF-8 string followed by a line feed in the root zone.
const consoleLine = Declaration(library: 'dartc:runtime', name: 'consoleLine');
const monotonicTime = Declaration(
  library: 'dartc:runtime',
  name: 'monotonicTime',
);
const wallTime = Declaration(library: 'dartc:runtime', name: 'wallTime');

/// Enters the kernel of Linux with a number and six arguments.
const enterKernel = Declaration(library: 'linux', name: 'enter');

/// Starts a process of Linux that makes the system calls at an address.
const startSteps = Declaration(library: 'linux', name: 'startSteps');

/// Where a handler of a signal of Linux returns to.
const signalReturn = Declaration(library: 'linux', name: 'signalReturn');
const ticksPerSecond = 1000000000;

const nativeAllocate = Declaration(library: 'libc', name: 'malloc');
const nativeFree = Declaration(library: 'libc', name: 'free');
const deleteThreadKey = Declaration(
  library: 'libc',
  name: 'pthread_key_delete',
);
const makeThreadKey = Declaration(library: 'libc', name: 'pthread_key_create');
const setThreadValue = Declaration(
  library: 'libc',
  name: 'pthread_setspecific',
);
const threadValue = Declaration(library: 'libc', name: 'pthread_getspecific');

const openLibrary = Declaration(library: 'libc', name: 'dlopen');
const findSymbol = Declaration(library: 'libc', name: 'dlsym');
const closeLibrary = Declaration(library: 'libc', name: 'dlclose');

/// Lets C call back on the current thread from now on, and on no other.
const claimCallbacks = Declaration(
  library: 'dartc:runtime',
  name: 'claimCallbacks',
);

/// Ends the process on any other thread.
const checkCallbackThread = Declaration(
  library: 'dartc:runtime',
  name: 'checkCallbackThread',
);

/// The address of what the isolate has for itself, in a program that starts any.
/// The register that holds it is only right while the program runs.
const currentIsolate = Declaration(library: 'dartc', name: 'isolate');

/// The address of a word that all isolates share. It starts with zero.
const sharedWord = Declaration(library: 'dartc', name: 'shared');

/// Where threads wait for a word on Apple's systems, which starts with zeros.
const waitPlaces = Declaration(library: 'dartc', name: 'waitPlaces');

/// Where the modules of a split program go, what tells them for each feature,
/// a word that who loads one holds, and the bytes that all of one build have.
const featureSpace = Declaration(library: 'dartc', name: 'featureSpace');
const featureTable = Declaration(library: 'dartc', name: 'featureTable');
const featureLock = Declaration(library: 'dartc', name: 'featureLock');
const programId = Declaration(library: 'dartc', name: 'programId');

/// The code of [trampolineCount] functions that C can call. Each has an
/// address of its own for the arguments of C to go on with, whose place is
/// [trampolineDistance] bytes after the first function. There are
/// [trampolineDataBytes] for each, which start with the address to go to.
const trampolines = Declaration(library: 'dartc:runtime', name: 'trampolines');
const trampolineCount = 64;
const trampolineBytes = 12;
const trampolineDataBytes = 32;

/// Where among them [currentIsolate] of who made the function is.
const trampolineIsolate = 24;
const trampolineDistance = 1 << 16;

/// Whether the processor has instructions for the ciphers and polynomials of
/// [LaneArithmetic]. The answer is always the same.
const cipherInstructions = Declaration(
  library: 'dartc:processor',
  name: 'cipherInstructions',
);

/// Replaces a naturally aligned word, whose address is the first argument, by
/// the third if it is the second, and returns the old value. The one step
/// both acquires and releases.
const compareExchange = Declaration(
  library: 'dartc:atomic',
  name: 'compareExchange',
);
