import 'dart:io';

/// What the independent loops of a program contribute for 24000000 turns.
const sum = '1954913424';

/// The lines of each part of `test/parallel/contexts.dart`.
final contextOutputs = {
  'widened': ['[$sum]'],
  'prefixes': ['match 1', 'false', 'range'],
  'iterated': ['move 2', sum],
  'literal': ['if', 'move 2', 'move 1', 'move 0', 'last'] + ['[$sum, 1, 0, 0]'],
  'broken': ['key', 'move 2', 'move 1', 'error'],
  'hashed': ['compare', 'true', sum],
  'keys': ['{1}', '{1, 2}', sum],
  'text': ['text 1', 'text 2', '<1>$sum <2>'],
  'drawn': [sum, 'true'],
  'thrown': [sum, 'true', 'text 3', '<3>'],
  'yielded': ['step', sum],
  'awaited': ['caller', 'finally', sum],
  'streamed': ['step', sum, 'finally'],
  'paused':
      ['before', 'step', 'resume', 'step', 'finally', 'resume'] +
      ['after', 'resume', '[$sum, $sum, 0]'],
  'zoned': ['> turn', '> $sum', '> next', '> timer'],
  'ordered': ['between', sum],
};

/// The output of each part of `test/parallel/services.dart`.
final serviceOutputs = {
  'base': '$sum true true',
  'bytes':
      '[1, 2, 1, 2, 3, 4, 7, 8]\n'
      '$sum [1, 2, 10, 11, 12, 13, 14, 15]',
  'files': '$sum netwo 6\nclosed',
  'listing': '{$sum} [one, three, two]',
  'text': '$sum a\u20ac\n1',
  'json': '[0, a, 1, null] [1, {a: $sum}]\n4',
  'weak': '$sum true kept',
  'processes': '$sum sent 0',
  'sockets': '$sum onetwo',
  'secure': '$sum refused',
  'partial': '$sum true true',
  'changes': '$sum watched${Platform.pathSeparator}new 0',
  'compression': '$sum onetwo\ndamaged',
  'tracing': '$sum [sum, error]',
  'packages': '$sum true true',
  'throws': '[first, $sum, second] false true',
};
