part of '../dartc_runtime.dart';

// A compiler that is built with a number for dartc.stress makes programs that
// test the collector. They do what others do, but collect all the time, and
// what no longer holds an object holds nothing that looks like one:
//
// - New objects get so many chunks, and little of one at once. So a program
//   collects after about as many slow allocations: with one chunk, after each.
// - A small program moves objects and shares its marking as a large one does.
// - Which collections are full, and when new objects go elsewhere for a while,
//   is left to chance.
// - Throws find their handlers in the tables of a large program.
//
// A reference that a collection does not find or does not correct then leads to
// a word of [spoiled], and the program fails soon after and not once in a
// thousand runs. Any other compiler holds none of this.

/// How many chunks new objects have in a program that tests the collector, or
/// zero in all others. Few chunks make a collection of each allocation. More are
/// faster, and move more objects, as the stack holds fewer of the new ones.
const stressedChunks = int.fromEnvironment('dartc.stress');

/// Whether programs test the collector.
const stressesCollector = stressedChunks > 0;
