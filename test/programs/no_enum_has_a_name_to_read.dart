// The program makes no enum, so nothing that it reads the name of exists.
String asked(Object? value) => value is Enum ? value.name : 'none';

void main(List<String> args) => print(asked(args));
