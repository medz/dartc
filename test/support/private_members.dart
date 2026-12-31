class Secret() {
  // ignore: prefer_final_fields
  int _field = 1;
  int _method() => 2;
}

class Known() implements Secret {
  @override
  Object? noSuchMethod(Invocation call) => 5;
}

int readSecret(Secret secret) => secret._field;
int callSecret(Secret secret) => secret._method();
