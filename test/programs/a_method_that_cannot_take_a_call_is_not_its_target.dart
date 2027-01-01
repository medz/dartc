// official: Dart 3.14.5 runs these calls though classes that they cannot reach
// have methods of the same names (#1124).
//
// A value typed as `Pattern` or `Comparable` can only have a subtype of it. A
// class that merely has a method of the same name, one that cannot take the
// call, is never what the call reaches.
class Named {
  int allMatches(Pattern pattern, {bool caseInsensitive = true}) => 1;
}

class Fewer {
  int allMatches() => 2;
}

class Generic {
  int allMatches<T>(T a, T b) => 3;
}

class Required {
  int allMatches(String string, int start, {required int more}) => 5;
}

class Version {
  int compareTo() => 4;
}

// What `noSuchMethod` gets is declared by both, and `Pattern` takes more.
abstract class Narrow {
  Iterable<Match> allMatches(String string);
}

class Both implements Narrow, Pattern {
  @override
  Object? noSuchMethod(Invocation invocation) => <Match>[];
}

class Own implements Pattern {
  @override
  Iterable<Match> allMatches(
    String string, [
    int start = 0,
    bool more = false,
  ]) => 'a'.allMatches(string, start);

  @override
  Match? matchAsPrefix(String string, [int start = 0]) => null;
}

class Forwarding implements Pattern {
  @override
  Object? noSuchMethod(Invocation invocation) => <Match>[];
}

void main() {
  final all = <Object>[
    Named(),
    Fewer(),
    Generic(),
    Version(),
    'a',
    Own(),
    Forwarding(),
    2,
    Both(),
    Required(),
  ];
  for (final at in ['4', '5', '6', '8']) {
    final pattern = all[int.parse(at)] as Pattern;
    print(pattern.allMatches('banana', 0).length);
    print('banana'.replaceFirstMapped(pattern, (match) => '-'));
  }
  print((all[int.parse('7')] as Comparable).compareTo(1));
  print(
    Named().allMatches('a') +
        Fewer().allMatches() +
        Generic().allMatches(0, 0) +
        Version().compareTo() +
        Required().allMatches('a', 0, more: 1),
  );
}
