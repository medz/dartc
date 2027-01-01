part of '../dartc_runtime.dart';

/// The functions for the threads of `dartc:thread` that are written in Dart, and
/// how many arguments each has.
final threadFunctions = {openThread: 2, awaitThread: 1, failThread: 1};

/// What those call by the names there, besides what isolates do.
final threadSystem = <String, (Declaration, int)>{
  'waitForHandle': (windowsFunction('WaitForSingleObject'), 2),
  'writeTo': (Declaration(library: 'libc', name: 'write'), 3),
  'exitGroup': (exitGroup, 1),
  'exitProcess': (Declaration(library: 'libc', name: '_exit'), 1),
  'exitWindows': (windowsFunction('ExitProcess'), 1),
  'standardHandle': (windowsFunction('GetStdHandle'), 1),
  'writeHandle': (windowsFunction('WriteFile'), 5),
};
