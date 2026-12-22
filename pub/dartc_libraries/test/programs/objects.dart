void main() {
  _hashes();
  _names();
  _invocations();
  _weak();
}

void _hashes() {
  final a = Object();
  assert(a == a && a != Object() && a.hashCode == identityHashCode(a));
  assert(Object.hash(1, 'a') == Object.hashAll([1, 'a']));
  assert(Object.hash(1, 2, null) == Object.hashAll([1, 2, null]));
  assert(Object.hash(1, 2, null) != Object.hash(1, 2));
  assert(
    Object.hash(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9) ==
        Object.hashAll([for (var i = 0; i < 20; i++) i % 10]),
  );
  assert(Object.hashAll([1, 2]) != Object.hashAll([2, 1]));
  assert(
    Object.hashAllUnordered([1, 2, 3]) == Object.hashAllUnordered([3, 1, 2]),
  );
  assert(Object.hashAllUnordered([1]) != 1.hashCode);
  assert(identityHashCode(null) == null.hashCode);
}

enum _Season() {
  spring,
  autumn,
}

void _names() {
  assert(_Season.values.byName('autumn') == _Season.autumn);
  assert(_throws<ArgumentError>(() => _Season.values.byName('winter')));
  assert(_Season.values.asNameMap()['spring'] == _Season.spring);
}

void _invocations() {
  final call = Invocation.genericMethod(#add, [int], [1, 'x'], {#at: 2});
  assert(call.isMethod && !call.isAccessor && call.memberName == #add);
  assert(call.positionalArguments[1] == 'x' && call.namedArguments[#at] == 2);
  assert(call.typeArguments.single == int);
  assert(_throws<UnsupportedError>(() => call.positionalArguments.add(1)));
  final set = Invocation.setter(const Symbol('size='), 3);
  assert(set.isSetter && set.isAccessor && set.positionalArguments.single == 3);
  final get = Invocation.getter(#size);
  assert(get.isGetter && get.positionalArguments.isEmpty);
  final text = '${NoSuchMethodError.withInvocation(5, call)}';
  assert(text.contains('add') && text.contains('<int>(1, "x", '));
}

void _weak() {
  final expando = Expando<int>('sizes');
  final objects = [for (var i = 0; i < 100; i++) Object()];
  for (var i = 0; i < 100; i++) {
    expando[objects[i]] = i;
  }
  expando[objects[7]] = null;
  expando[objects[8]] = -8;
  for (var i = 0; i < 100; i++) {
    assert(
      expando[objects[i]] ==
          (i == 7
              ? null
              : i == 8
              ? -8
              : i),
    );
  }
  assert(expando.name == 'sizes' && expando[Object()] == null);
  final weak = WeakReference(objects[0]);
  assert(identical(weak.target, objects[0]));
  final finalizer = Finalizer<int>((token) {})
    ..attach(objects[0], 1, detach: objects[1])
    ..attach(objects[2], 2);
  finalizer
    ..detach(objects[1])
    ..detach(objects[3]);
  for (final value in <Object>[1, 'a', 2.5, true, (1, 2)]) {
    assert(_throws<ArgumentError>(() => expando[value]));
    assert(_throws<ArgumentError>(() => expando[value] = 1));
    assert(_throws<ArgumentError>(() => WeakReference(value)));
    assert(_throws<ArgumentError>(() => finalizer.attach(value, 1)));
  }
}

bool _throws<T extends Object>(void Function() action) {
  try {
    action();
  } on T {
    return true;
  }
  return false;
}
