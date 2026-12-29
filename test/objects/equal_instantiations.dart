// Function objects from one generic function are equal if their types are.
class _Lists() {
  List<T> one<T>(T value) => [value];
  static T same<T>(T value) => value;
}

class _Box<T>([final T? value]);

T _top<T>(T value) => value;

Object _ofTop<T>() => _top<T>;
Object _ofStatic<T>() => _Lists.same<T>;
Object _ofNew<T>() => _Box<T>.new;
Object _ofLibrary<T>() => List<T>.of;
Object _ofMethod<T>(_Lists lists) => lists.one<T>;
Object _ofLocal<T>(X Function<X>(X) function) => function<T>;

void main() {
  X local<X>(X value) => value;
  final lists = _Lists();
  print([_ofTop<int>() == _ofTop<int>(), _ofTop<int>() == _top<int>]);
  print([_ofTop<int>() == _ofTop<num>(), _ofTop<int>() == _ofTop<String>()]);
  print(_ofTop<int>().hashCode == _top<int>.hashCode);
  print([_ofStatic<int>() == _ofStatic<int>(), _ofStatic<int>() == _top<int>]);
  print([_ofNew<int>() == _Box<int>.new, _ofNew<int>() == _ofNew<num>()]);
  print([_ofLibrary<int>() == List<int>.of, _ofLibrary<int>() == List<num>.of]);
  final one = _ofMethod<int>(lists);
  print([one == lists.one<int>, one == lists.one<double>]);
  print(one == _Lists().one<int>);
  print(one.hashCode == lists.one<int>.hashCode);
  print([_ofLocal<int>(local) == _ofLocal<int>(local)]);
  print([_ofLocal<int>(local) == _ofLocal<num>(local)]);
  print({_ofTop<int>(), _ofTop<bool>(), _top<int>, _top<int?>}.length);
}
