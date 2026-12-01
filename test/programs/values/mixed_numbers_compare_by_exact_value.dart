// official: Dart 3.14 rounds integers before mixed comparison (#58).

String compareBoxed(num integer, num floating) =>
    '${integer == floating}|${floating == integer}|'
    '${integer > floating}|${floating < integer}';

String compareDynamic(dynamic integer, dynamic floating) =>
    '${integer >= floating}|${floating <= integer}|'
    '${integer <= floating}|${floating >= integer}';

void main() {
  final exact = int.parse('9007199254740992');
  final rounded = exact.toDouble();
  final next = exact + 1;
  print(
    '${9007199254740992 == rounded}|${rounded == 9007199254740993}|${exact == next}',
  ); // expect: true|false|false
  print(
    '${next > rounded}|${rounded < next}|${rounded.compareTo(next)}',
  ); // expect: true|true|-1
  print(compareBoxed(next, rounded)); // expect: false|false|true|true
  print(compareDynamic(next, rounded)); // expect: true|true|false|false

  final max = int.parse('9223372036854775807');
  final aboveMax = double.parse('9223372036854775808.0');
  print(
    '${max == aboveMax}|${aboveMax == 9223372036854775807}|${max < aboveMax}|${aboveMax > max}',
  ); // expect: false|false|true|true
  final dynamic dynamicNext = next, dynamicUpper = aboveMax;
  print('${dynamicNext > rounded}|${dynamicUpper > max}'); // expect: true|true
  final min = -max - 1;
  final minDouble = min.toDouble();
  print(compareBoxed(min + 1, minDouble)); // expect: false|false|true|true
  print(
    '${min == minDouble}|${min.hashCode == minDouble.hashCode}',
  ); // expect: true|true

  print(
    '${rounded.hashCode == exact.hashCode}|${<num>{rounded}.contains(exact)}',
  ); // expect: true|true
  print(
    '${<num, String>{exact: 'found'}[rounded]}|${<num>{rounded}.contains(next)}',
  ); // expect: found|false
  print(
    '${<num>{max}.contains(aboveMax)}|${<num>{aboveMax}.contains(max)}',
  ); // expect: false|false

  final zero = int.parse('0');
  print(compareBoxed(zero, -0.0)); // expect: true|true|false|false
  final roundsUp = exact + 3;
  print(roundsUp < roundsUp.toDouble()); // expect: true
  print(zero - 1 < -0.9999999999999999); // expect: true
  print(compareBoxed(zero, -0.5)); // expect: false|false|true|true
  print(compareDynamic(zero, 0.5)); // expect: false|false|true|true
  print(compareDynamic(max, double.infinity)); // expect: false|false|true|true
  print(
    compareDynamic(min, double.negativeInfinity),
  ); // expect: true|true|false|false
  print(compareDynamic(zero, double.nan)); // expect: false|false|false|false
  print(compareBoxed(zero, double.nan)); // expect: false|false|false|false
}
