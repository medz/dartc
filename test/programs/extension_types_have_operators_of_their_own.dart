/// An extension type on a number can have operators of its own. Those it has
/// not are the ones of the number.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L557-L564)
extension type Money(int cents) implements int {
  static final two = Money(2);

  Money operator +(int other) => Money(cents + 10 * other);
  Money operator *(Money other) => Money(cents * other.cents);
  Money clamp(Money low, Money high) => high;
}

void main() {
  var money = Money(3) * .two;
  money *= .two;
  print((money.cents, money.clamp(money, .two).cents, money - 1));
  money++;
  final int whole = money - Money(1);
  print((money.cents, whole));
}
