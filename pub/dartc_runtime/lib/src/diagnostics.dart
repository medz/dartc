part of '../dartc_runtime.dart';

const writeDiagnostic = (library: 'dartc:runtime', name: 'writeDiagnostic');
const terminateCommand = (library: 'linux', name: 'terminate');

/// An uncaught command error reports the exception and terminates the owner.
LirFunction failCommand({
  required bool resources,
  bool returnToOwner = false,
  bool linux = false,
}) {
  final f = WordBuilder(commandError);
  final b = f.block(1);
  final message = b.parameters.single;
  b.add(
    CallDirect(linux ? writeDiagnostic : (library: 'libc', name: 'write'), [
      if (!linux) b.number(2),
      b.offset(message, 8),
      b.add(LoadWord(message, .word)),
    ]),
  );
  if (resources && (!linux || returnToOwner)) {
    b.add(CallDirect(closeResourcesAtExit, []));
  }
  if (returnToOwner) {
    b.end = Return(b.number(-1));
    return f.finish();
  }
  final status = b.number(1);
  final exit = linux ? terminateCommand : (library: 'libc', name: 'exit');
  b.add(CallDirect(exit, [status]));
  b.end = Return(status);
  return f.finish();
}
