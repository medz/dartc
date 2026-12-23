part of 'core.dart';

/// The argument of `main`. At [place] are the number of texts that the process
/// was given and the address of their addresses.
List<String> _commandArguments(int place) {
  final count = loadInt64(place);
  final texts = loadInt64(place + 8);
  return List.generate(
    count,
    (i) => textAt(loadInt64(texts + 8 * i)),
    growable: false,
  );
}
