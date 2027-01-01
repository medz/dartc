/// What a front end gives for a whole program: its functions, and beside them
/// all that no single function tells.
library;

import 'mir.dart';
import 'ssa.dart';

/// Nothing changes after a front end gives it, and nothing in it refers to the
/// source, so whoever takes it can let the front end go. The [functions] are
/// final, and each comes once. They open with [operations], and take little room
/// until then.
final class MirProgram(
  final ProgramFacts facts,
  final List<MirOp> operations,
  final List<BuiltFunction> functions,
);

/// The code of a function, how many operations it has, and the functions that
/// it calls or references, each once.
final class BuiltFunction(
  final PackedFunction code,
  final int operations,
  final List<Declaration> callees,
);

/// A constant's fields in layout order. A referenced constant takes the
/// place of a raw word at final link. No entry points into the mutable heap.
typedef ConstantData = ({
  int tag,
  String? text,
  List<({int bits, String? reference})> fields,
});

/// The word that is zero until a variable has a value, and the only word of
/// that value if it has just one.
typedef LazyVariable = ({BindingWord given, BindingWord? single, bool isFinal});

/// Why a program or a library cannot be built, and where.
final class Refusal(
  final String reason, [
  final ({String path, int line, int column})? position,
]) implements Exception;

/// The parts of a program that it loads while it runs. [names] has one for
/// each, and [libraries] the parts that have a library, by number, unless it is
/// there from the start or belongs to all that uses it.
final class Features(
  final List<String> names,
  final Map<String, Set<int>> libraries,
) {
  /// The features that have the library which declares [id].
  Set<int>? operator [](Declaration id) => libraries[id.library];
}

/// What C enters for the export [body] of a library whose isolate can end. No
/// other library has it.
Declaration guardOf(Declaration body) =>
    Declaration(library: body.library, name: '${body.name}.guarded');

/// Where a function runs that has to do without the heap, from where it may use
/// most to where it may use least.
enum Heapless() {
  /// In an isolate or in a thread without one. What fails there throws or ends
  /// the process, so a path that has to throw may use the heap.
  anywhere,

  /// In a thread that has no isolate, where nothing can throw.
  inThread,

  /// In a thread of the program that has no isolate. What fails there ends the
  /// process.
  onThread,

  /// Between any two instructions of a thread, which can have any lock.
  inSignal,
}

/// What later phases ask about a program besides its functions.
final class ProgramFacts({
  /// The function that the process enters, or null for a C library.
  required final Declaration? start,

  /// What runs the work that a library schedules, if it does so at all.
  required final Declaration? eventLoop,

  /// What ends what an isolate of the host has open in a library. If its
  /// argument is not zero, that is the last one.
  required final Declaration? libraryCleanup,

  /// How C calls the functions that it gets the addresses of.
  required final Map<
    Declaration,
    ({ForeignPrototype prototype, EntryIsolate isolate, Heapless? heapless})
  >
  entries,

  /// The functions of the program that its source marks as heapless, and why one
  /// cannot be.
  required final Map<Declaration, String?> heapless,

  /// The name of each function and where it is, if any is [heapless] or
  /// runs on a thread.
  required final Map<
    Declaration,
    ({String name, ({String path, int line, int column}) at})
  >
  places,

  /// The constants by their symbols.
  required final Map<String, ConstantData> constants,

  /// The text of the error that a failed check throws, and the symbol of the
  /// constant for it, by the function that makes the object.
  required final Map<Declaration, ({String text, String symbol})> failures,

  /// The reference fields of each constructed class, by class tag.
  required final Map<int, InstanceEdges> layouts,

  /// The tags of general values, if a body needs one.
  required final GeneralTags? generalTags,

  /// The names of the program's functions, if some code asks for them, and
  /// the one that their addresses count from, if some code looks one up.
  required final ({Declaration? base, Map<Declaration, String> names})? labels,

  /// The parts to load while the program runs, if it is split.
  required final Features? features,

  /// The functions whose parameters and results are all numbers or booleans.
  required final Set<Declaration> scalarFunctions,

  /// Whether some code can read the trace of a throw.
  required final bool readsTraces,

  /// Whether the program records traces even if none of its code reads one, for
  /// the report of what ends it.
  required final bool tracesErrors,

  /// Whether each isolate has what others keep at one place for the process.
  required final bool startsIsolates,

  /// Whether C has functions for handles, which can also throw.
  required final bool servesHandles,

  /// The words that variables hold before the program starts.
  required final Map<Declaration, List<({int bits, String? reference})>>
  initial,

  /// The variables whose value a read computes first, by getter.
  required final Map<Declaration, LazyVariable> lazy,

  /// Why each function that another one names, or that is asked for, has no
  /// body. Those that the compiler itself provides can be here too.
  required final Map<Declaration, Refusal> refusals,
});

/// The name in the labels of a program whose traces tell lines of a function
/// that makes a body go on after a wait. A trace goes on there from the calls to
/// what waits for the body.
const goesOn = '\x02';
