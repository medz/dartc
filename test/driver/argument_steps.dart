import 'integer_steps.dart' show step;

int count(List<String> values) => values.length;

void print(int value) {}

void main(List<String> arguments) {
  final words = arguments;
  print(step(count(words), -1));
}
