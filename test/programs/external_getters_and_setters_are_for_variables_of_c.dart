// The variables are in all C libraries but that of Windows.
import 'dart:ffi';
import 'dart:io';

@Native<Int>()
external int opterr;

@Native<Int>(symbol: 'opterr')
external int get errors;
@Native<Int>(symbol: 'opterr')
external set errors(int value);

@Native<Int>(symbol: 'opterr')
external set onlySet(int value);

@Native<Bool>(symbol: 'opterr')
external bool get isSet;

@Native()
external Pointer<Char> get optarg;

abstract final class Options {
  @Native<Int>(symbol: 'optind')
  external static int get index;
  @Native<Int>(symbol: 'optind')
  external static set index(int value);
}

// The annotation can name the type of a function, which is called then.
@Native<Void Function(UnsignedInt)>(symbol: 'srand')
external set seed(int value);
@Native<Int Function()>(symbol: 'rand')
external int get random;

// official: Dart 3.14.5 refuses this, but lets a getter call a function. An
// external variable is short for an external getter and setter, see
// accepted/2.12/abstract-external-fields/feature-specification.md in
// dart-lang/language.
@Native<Int Function()>(symbol: 'rand')
external final int next;

@Native<Void Function(UnsignedInt)>()
external void srand(int value);
@Native<Int Function()>()
external int rand();

void main() {
  _callFunctions();
  if (!Platform.isWindows) _useVariables();
}

void _callFunctions() {
  srand(7);
  final expected = [rand(), rand(), rand()];
  seed = 7;
  assert(rand() == expected[0] && random == expected[1]);
  assert(next == expected[2]);
}

void _useVariables() {
  assert(errors == 1);
  errors = 0;
  assert(opterr == 0 && errors == 0 && !isSet);
  opterr = 5;
  assert((errors += 2) == 7);
  assert(errors++ == 7);
  assert(opterr == 8);
  onlySet = 256;
  assert(opterr == 256 && errors == 256);
  assert(optarg == nullptr);
  final index = Options.index;
  Options.index += 4;
  assert(Options.index == index + 4);
  Native.addressOf<Int>(errors).value = 9;
  assert(errors == 9 && isSet);
}
