part of '../ssa.dart';

// What the runtime has for the threads of `dartc:thread`.

/// Starts a thread, which C would call with the address of a record that begins
/// with the argument. Gives that address, or zero if there is no thread.
const openThread = Declaration(library: 'dartc:runtime', name: 'openThread');

/// Waits until the thread of a record has ended. That is gone then.
const awaitThread = Declaration(library: 'dartc:runtime', name: 'awaitThread');

/// Writes a text and ends the process, for a thread has nothing else to do where
/// it fails.
const failThread = Declaration(library: 'dartc:runtime', name: 'failThread');
