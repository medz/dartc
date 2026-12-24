part of '../dartc_runtime.dart';

const writeDiagnostic = Declaration(
  library: 'dartc:runtime',
  name: 'writeDiagnostic',
);
const terminateCommand = Declaration(library: 'system', name: 'terminate');

/// An uncaught command error reports the exception and terminates the owner.
LirFunction failCommand({
  required bool resources,
  bool returnToOwner = false,
  required Host host,
}) {
  final own = host.hasOwnServices;
  final f = WordBuilder(commandError);
  final b = f.block(1);
  final message = b.parameters.single;
  b.add(
    CallDirect(
      own ? writeDiagnostic : Declaration(library: 'libc', name: 'write'),
      [
        if (!own) b.number(2),
        b.offset(message, 8),
        b.add(LoadWord(message, .word)),
      ],
    ),
  );
  if (resources && (!own || returnToOwner)) {
    b.add(CallDirect(closeResourcesAtExit, []));
  }
  if (returnToOwner) {
    b.end = Return(b.number(-1));
    return f.finish();
  }
  final status = b.number(1);
  final exit = own
      ? terminateCommand
      : Declaration(library: 'libc', name: 'exit');
  b.add(CallDirect(exit, [status]));
  b.end = Return(status);
  return f.finish();
}
