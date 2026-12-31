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
// a word of [_spoiled], and the program fails soon after and not once in a
// thousand runs. Any other compiler holds none of this.

/// How many chunks new objects have in a program that tests the collector, or
/// zero in all others. Few chunks make a collection of each allocation. More are
/// faster, and move more objects, as the stack holds fewer of the new ones.
const _stressChunks = int.fromEnvironment('dartc.stress');

/// Whether programs test the collector.
const stressesCollector = _stressChunks > 0;

/// How many bytes new objects get at once behind the first one.
const _stressSlack = 8 * _stressChunks;

/// Of two to the power of so many collections of chunks, one becomes full.
final _stressFull = 3 + _stressChunks.bitLength ~/ 2;

/// What memory without an object holds. No object has such an address.
const _spoiled = 0x0bad0bad0bad0ba8;

/// Fills what lies from [begin] to [end] with [_spoiled], and gives the block
/// that follows.
WordBlock _spoil(WordBuilder f, WordBlock b, ValueId begin, ValueId end) {
  final loop = f.block(1), body = f.block(), next = f.block();
  b.jump(loop, [begin]);
  final at = loop.parameters.single;
  loop.branch(loop.less(at, end), body, next);
  body.write(at, 0, body.number(_spoiled));
  body.jump(loop, [body.offset(at, 8)]);
  return next;
}

extension on WordBlock {
  /// Whether [word], whatever it counts, comes to a chance of one in two to the
  /// power of [bits]. Each odd number [by] gives another answer.
  ValueId seldom(ValueId word, int bits, {int by = 0x2545f4914f6cdd1d}) {
    final product = times(offset(word, 0x51ed), number(by));
    final high = add(
      ShiftRightByI64(product, number(64 - bits), signed: false),
    );
    return equal(high, number(0));
  }
}
