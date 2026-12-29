// The code of a mixin for one type argument and its code for all of them close
// over the same methods.
final _listeners = <void Function()>[];
final _kept = <String, Object>{};

mixin _Listens<T> {
  void changed() {}
  void other() {}
  U typed<U>(U value) => value;

  void listen() => _listeners.add(changed);

  void keep(String name) {
    _kept['$name changed'] = changed;
    _kept['$name int'] = typed<int>;
    _kept['$name open'] = typed<T>;
  }

  void dispose() => _listeners.remove(changed);
}

class _State<T> with _Listens<T> {
  @override
  void keep(String name) => super.keep(name);

  @override
  void dispose() => super.dispose();
}

class _A {}

class _B {}

class _OfA() extends _State<_A>;

class _OfB() extends _State<_B>;

void main() {
  final a = _OfA(), b = _OfB();
  for (final _State<Object> state in [a, b]) {
    state.listen();
    state.dispose();
    print(_listeners.length);
    state.keep(state == a ? 'a' : 'b');
  }
  final changed = _kept['a changed']!;
  print([changed == a.changed, _kept['b changed'] == b.changed]);
  print(changed.hashCode == a.changed.hashCode);
  print([changed == a.other, changed == b.changed, changed == _OfA().changed]);
  print({changed: 1}[a.changed]);
  print([_kept['a int'] == a.typed<int>, _kept['a int'] == a.typed<num>]);
  print([_kept['a int'] == b.typed<int>, _kept['a int'] == a.changed]);
  print([_kept['a open'] == a.typed<_A>, _kept['b open'] == b.typed<_B>]);
  print([_kept['a open'] == a.typed<_B>, _kept['a open'] == _kept['a int']]);
  _compareFunctions(a, b);
}

/// The same where the static types say that both sides are functions.
void _compareFunctions(_OfA a, _OfB b) {
  final changed = _kept['a changed']! as void Function();
  print([changed == a.changed, changed == a.other, changed == b.changed]);
  final number = _kept['a int']! as int Function(int);
  print([number == a.typed<int>, number == b.typed<int>]);
  final open = _kept['a open']! as _A Function(_A);
  print([open == a.typed<_A>, open == b.typed<_A>]);
}
