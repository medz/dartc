/// Arguments that do not fit a method of Object are no error where the
/// receiver is dynamic.
/// [Type dynamic](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22651-L22667)
library;

class Wide {
  @override
  String toString([int a = 0, int b = 1]) => 'Wide $a $b';
}

class Named {
  @override
  String toString({String? how}) => 'Named $how';

  @override
  Object noSuchMethod(Invocation invocation, [int more = 0]) => 'more $more';
}

void main() {
  dynamic object = Wide();
  print(object.toString(2));
  print(object.toString(2, 3));
  print(object?.toString(4));
  print(object.toString());
  object = Named();
  print(object.toString(how: 'here'));
  print(object.toString(5));
  object
    ..toString(how: 'there')
    ..toString();
  final int length = object.toString().length;
  print(length);
  for (final value in <dynamic>[1, 'a', null, (1, 2), main, Object()]) {
    print([
      fails(() => value.toString(1)),
      fails(() => value.toString(how: 'x')),
      fails(() => value.noSuchMethod()),
      fails(() => value.noSuchMethod(1, 2)),
    ]);
  }
}

bool fails(dynamic Function() call) {
  try {
    call();
    return false;
  } on NoSuchMethodError {
    return true;
  }
}
