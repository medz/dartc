// The toString of Object tells the class of an object. With so many classes
// their names are in a table, which has none for an enum or for a class whose
// type arguments the object holds.

final class Ash();

final class Bay();

final class Cedar();

final class Dogwood();

final class Elm();

final class Fir();

final class Gum();

final class Hazel();

final class Ivy();

final class Juniper();

final class Kapok();

final class Larch();

final class Maple();

final class Nutmeg();

final class Oak();

final class Pine();

final class Quince();

final class Rowan();

final class Spruce();

final class Teak();

final class Umbrella();

final class Viburnum();

final class Willow();

final class Yew();

final class Alder();

final class Beech();

final class Cherry();

final class Date();

final class Ebony();

final class Fig();

final class Ginkgo();

final class Holly();

final class Ilex();

final class Jasmine();

final class Karri();

final class Lime();

final class Myrtle();

final class Neem();

final class Olive();

final class Plum();

final class Quassia();

final class Redwood();

final class Sequoia();

final class Tulip();

final class Ulmus();

final class Vine();

final class Walnut();

final class Zelkova();

enum Season() {
  dry,
  wet,
}

final class Pot<T>();

final class Forest() extends Pot<Oak>;

final class Named() {
  String toString() => 'a name of its own';
}

final class Told() {
  String toString() => 'told: ${super.toString()}';
}

List<Object> pots<T>() => [Pot<T>(), Pot<List<T?>>()];

void main() {
  final all = <Object>[
    ...[Ash(), Bay(), Cedar(), Dogwood(), Elm(), Fir(), Gum(), Hazel()],
    ...[Ivy(), Juniper(), Kapok(), Larch(), Maple(), Nutmeg(), Oak(), Pine()],
    ...[
      Quince(),
      Rowan(),
      Spruce(),
      Teak(),
      Umbrella(),
      Viburnum(),
      Willow(),
      Yew(),
    ],
    ...[
      Alder(),
      Beech(),
      Cherry(),
      Date(),
      Ebony(),
      Fig(),
      Ginkgo(),
      Holly(),
      Ilex(),
      Jasmine(),
      Karri(),
      Lime(),
    ],
    ...[
      Myrtle(),
      Neem(),
      Olive(),
      Plum(),
      Quassia(),
      Redwood(),
      Sequoia(),
      Tulip(),
      Ulmus(),
      Vine(),
      Walnut(),
      Zelkova(),
    ],
    ...Season.values,
    ...pots<int>(),
    ...pots<Elm>(),
    ...[Forest(), Named(), Told(), (Ash(), Pot<String>())],
  ];
  all.forEach(print);
  print(all.last);
  for (final value in all) {
    if (value is! Pot) continue;
    print('$value ${value.toString() == '$value'}');
  }
}
