import 'package:dartc_isa/allocation.dart';

/// Five word registers, three of them preserved, and none for doubles.
final bank = RegisterFile(
  words: [0, 1, 2, 3, 4],
  doubles: [],
  preserved: [2, 3, 4],
  preservedDoubles: [],
  bank: const [],
  wordArguments: [0, 1, 2, 3, 4],
  floatingArguments: [],
  resultArea: 4,
  context: 1,
  wordResults: [0],
  exchange: (changes: 5, kept: {}, inPlace: false),
  floatingResults: [],
);
