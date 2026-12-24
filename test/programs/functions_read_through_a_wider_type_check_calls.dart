// official: Dart 3.14.0 already throws where a function is read, see medz/dartc#425.

class Animal {}

class Cat extends Animal {}

class Dog extends Animal {}

class Keeper<T> {
  Keeper(this.feed);
  final void Function(T) feed;

  void take(Object? animal) {
    final Keeper<Object?> self = this;
    self.feed(animal);
  }
}

class Cell<T> {
  T value;
  Cell(this.value);
  void set(T next) => value = next;
}

String attempt(void Function() run) {
  try {
    run();
    return 'fine';
  } on TypeError {
    return 'refused';
  }
}

void main() {
  final Keeper<Animal> keeper = Keeper<Cat>((cat) => print('fed'));
  keeper.feed(Cat());
  print(attempt(() => keeper.feed(Dog())));
  print(attempt(() => keeper.take(Dog())));
  print(
    attempt(() {
      final void Function(Animal) feed = keeper.feed;
      feed(Cat());
    }),
  );

  final Cell<num> cell = Cell<int>(1);
  final set = cell.set;
  print(attempt(() => set(2)));
  print(attempt(() => set(1.5)));
  print(cell.value);
}
