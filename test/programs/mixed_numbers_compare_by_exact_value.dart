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
  );
  print('${next > rounded}|${rounded < next}|${rounded.compareTo(next) < 0}');
  print(compareBoxed(next, rounded));
  print(compareDynamic(next, rounded));

  final max = int.parse('9223372036854775807');
  final aboveMax = double.parse('9223372036854775808.0');
  print(
    '${max == aboveMax}|${aboveMax == 9223372036854775807}|${max < aboveMax}|${aboveMax > max}',
  );
  final dynamic dynamicNext = next, dynamicUpper = aboveMax;
  print('${dynamicNext > rounded}|${dynamicUpper > max}');
  final min = -max - 1;
  final minDouble = min.toDouble();
  print(compareBoxed(min + 1, minDouble));
  print('${min == minDouble}|${min.hashCode == minDouble.hashCode}');

  print(
    '${rounded.hashCode == exact.hashCode}|${<num>{rounded}.contains(exact)}',
  );
  print(
    '${<num, String>{exact: 'found'}[rounded]}|${<num>{rounded}.contains(next)}',
  );
  print('${<num>{max}.contains(aboveMax)}|${<num>{aboveMax}.contains(max)}');

  final zero = int.parse('0');
  print(compareBoxed(zero, -0.0));
  final roundsUp = exact + 3;
  print(roundsUp < roundsUp.toDouble());
  print(zero - 1 < -0.9999999999999999);
  print(compareBoxed(zero, -0.5));
  print(compareDynamic(zero, 0.5));
  print(compareDynamic(max, double.infinity));
  print(compareDynamic(min, double.negativeInfinity));
  print(compareDynamic(zero, double.nan));
  print(compareBoxed(zero, double.nan));
}
