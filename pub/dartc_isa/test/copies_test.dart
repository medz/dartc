import 'package:dartc_isa/dartc_isa.dart';
import 'package:test/test.dart';

void main() {
  test('places are the same until one is written or code is unknown', () {
    const slot = -1;
    final copies = Copies()
      ..copied(0, 1, 3, 7)
      ..copied(1, 2, slot, 3);
    expect(copies.areSame(2, slot, 7), isTrue);
    copies.wrote(2, 3, 7);
    expect(copies.areSame(3, 7, 3), isFalse);
    expect(copies.registerWith(3, slot), 3);
    // Another word in one of the two leaves nothing the same.
    copies.copied(3, 4, 3, 5);
    expect(copies.registerWith(4, slot), isNull);
    expect(copies.areSame(4, 5, 3), isTrue);
    // Nobody told of the instruction from 4 to 5.
    expect(copies.areSame(5, 5, 3), isFalse);
    copies.copied(5, 6, 1, 2);
    expect(copies.areSame(6, 5, 3), isFalse);
  });
}
