part of '../ssa.dart';

/// A C object at a byte offset. Its address is never a managed root.
enum ForeignFormat() {
  signed,
  unsigned,
  floating,
  aggregate,
  pointer,

  /// A word that leads to an object of the program.
  handle,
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
}) {
  bool get isHandle => storage.format == .handle;
}

/// What a function that C calls has as its isolate.
enum EntryIsolate() {
  /// The function runs where C got it, or needs none.
  current,

  /// The words of a trampoline lead to it.
  ofContext,

  /// The thread is in it. Else the function gives 0 and does nothing.
  ofThread,

  /// The same in a program with just one.
  ofOnlyThread,

  /// It lasts as long as the call.
  fresh,

  /// The isolate of a library that the thread is in, or else the one of the
  /// host, for which its threads take turns.
  libraryRoot,

  /// The isolate of a library that the thread has, or gets now.
  hostThread,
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
    final inputs = [for (final p in arguments) ...p.banks];
    final composite = result.storage.format == .aggregate;
    return CallSignature(
      doubles: {
        for (var i = 0; i < inputs.length; i++)
          if (inputs[i]) i,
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

/// Leads to the second word of the record of the frame that has called C last.
const suspendedFrames = 'dartc.suspended';

/// Goes on where the program has last called C, by way of [enterC].
const returnFromC = Declaration(library: 'dartc:runtime', name: 'returnFromC');

/// Notes the frame that calls C in its record, where the collector finds it,
/// and goes on at the function of C. The words of the record are the one that
/// leads to the frame suspended before, the frame pointer, the return address,
/// which selects the map of the frame, and the address of the function. If C
/// can leave its functions, the preserved registers follow from [noted] on, and
/// then the stack pointer.
const enterC = Declaration(library: 'dartc:runtime', name: 'enterC');
const noted = 4;
