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

/// Leads to the records of the frames that have called C.
const suspendedFrames = 'dartc.suspended';

/// Goes on where the program has last called C, by way of [enterC].
const returnFromC = Declaration(library: 'dartc:runtime', name: 'returnFromC');

/// Calls the function of C whose address is in the record of the suspended
/// frame and notes there where that returns. The record has the address at the
/// word before [noted], and then the preserved registers, the frame and stack
/// pointers and the return address.
const enterC = Declaration(library: 'dartc:runtime', name: 'enterC');
const noted = 4;
