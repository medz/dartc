part of '../ssa.dart';

/// Throws a general value to the nearest handler among the callers.
const throwObject = (library: 'dartc:runtime', name: 'throwObject');

/// Reports a general value that nothing catches and ends the program. The
/// front end supplies its body.
const uncaughtObject = (library: 'dartc:runtime', name: 'uncaughtObject');

/// The services that a call never returns from.
const endings = {commandError, throwObject, uncaughtObject};

/// What a throw does for the stack trace: [recordTrace] takes the object and a
/// given trace or null, and gives the trace of the throw. [keepTrace] leaves
/// one for the handler, which takes it with [keptTrace]. The front end
/// supplies their bodies.
const recordTrace = (library: 'dartc:runtime', name: 'recordTrace');
const keepTrace = (library: 'dartc:runtime', name: 'keepTrace');
const keptTrace = (library: 'dartc:runtime', name: 'keptTrace');
const traceServices = {recordTrace, keepTrace, keptTrace};

/// The functions of the program by address, with their names.
const functionNames = 'dartc.functionNames';
