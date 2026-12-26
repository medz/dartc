/// Relational patterns for a value that a case before them says is not null.
/// [Relational patterns](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L1926-L1950)
library;

extension on int {
  bool get isDigit => this >= 0x30 && this <= 0x39;
}

String kind(int? value) {
  switch (value) {
    case null:
      return 'none';
    case <= 0x1f || 0x7f || int(isDigit: true):
      return 'escaped';
    case > 0x7f && < 0x100:
      return 'high';
    default:
      return 'plain';
  }
}

String size(double? value) => switch (value) {
  null => 'none',
  < 1 => 'small',
  >= 1 => 'large',
  _ => 'no number',
};

void main() {
  print([null, 7, 0x35, 0x41, 0x7f, 0x80, 0x100].map(kind).join(' '));
  print([null, 0.5, 1.0, double.nan].map(size).join(' '));
}
