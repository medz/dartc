import '../support/private_members.dart';

abstract class Shape {
  void draw({bool filled});
  void move([int by]);
  T same<T>(T value);
  Future<int> later(int value);
}

class Recorder implements Shape {
  @override
  Object? noSuchMethod(Invocation call) {
    print(
      '${call.memberName} ${call.positionalArguments} '
      '${call.namedArguments} ${call.typeArguments}',
    );
    return switch (call.memberName) {
      #same => call.positionalArguments.single,
      #later => Future.value(9),
      _ => null,
    };
  }
}

class Animal {
  bool eat(String food) => true;
}

class Fake implements Animal {
  @override
  dynamic noSuchMethod(Invocation call) => call.positionalArguments.first != '';
}

/// A class above it already has the forwarder, and gives it another handler.
class Picky extends Fake {
  @override
  dynamic noSuchMethod(Invocation _);
}

class Below extends Known {}

class Beside implements Secret {
  @override
  Object? noSuchMethod(Invocation call) => 7;
}

Future<void> main() async {
  final Shape shape = Recorder();
  // A parameter that has no default value where it is promised is null.
  shape.draw();
  shape.move();
  final draw = shape.draw, move = shape.move, same = shape.same;
  draw();
  move(3);
  print(same<int>(5));
  print(await shape.later(3));
  final int Function(int) ofNumbers = shape.same;
  print(ofNumbers(6));
  print(draw == shape.draw);
  try {
    (draw as dynamic)(filled: 1);
  } on TypeError {
    print('no bool');
  }
  // Null is only what it gets if nobody gives it a value.
  for (final Function() call in [
    () => (shape as dynamic).draw(filled: null),
    () => (draw as dynamic)(filled: null),
    () => Function.apply(draw, const [], {#filled: null}),
    () => (shape as dynamic).move(null),
    () => (move as dynamic)(null),
    () => (shape as dynamic).move(),
    () => (draw as dynamic)(),
  ]) {
    try {
      call();
    } on TypeError {
      print('no value');
    }
  }

  final animal = Picky(), eat = animal.eat;
  print(animal.eat(''));
  print(eat('fish'));
  print((animal as dynamic).eat(''));

  // A class of the library that has the private names has a forwarder.
  print(readSecret(Below()));
  print(callSecret(Below()));
  // Nothing else can tell the class what they need.
  try {
    readSecret(Beside());
  } on NoSuchMethodError {
    print('not here');
  }

  void function() {}
  final call = Invocation.method(#jump, const []);
  for (final dynamic value in [function, (1, 2)]) {
    try {
      value.noSuchMethod(bad: call);
    } on NoSuchMethodError {
      print('no such name');
    }
  }
  for (final Object value in [function, (1, 2), 3, animal]) {
    try {
      print(value.noSuchMethod(call));
    } on NoSuchMethodError {
      print('refused');
    } on StateError {
      print('empty');
    }
  }
}
