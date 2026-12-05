import 'type_objects.dart';

/// What the runtime needs to know of the program it is part of.
///
/// Calls of the functions below go to functions made for each program.
external RuntimeType typeOf(Object object);

/// The object whose method [function] is, or the generic function that it is
/// with type arguments, if it is one. Other functions give themselves, or null
/// if they have type arguments.
external Object? receiverOf(Object function);

/// The types that [function] has been given, if it is generic.
external TypeArguments? typesOf(Object function);

/// What else the text of [function] says.
external String functionName(Object function);

/// What [function] is called where it is not given what it needs.
external String calledName(Object function);

/// The row for [wanted] in the supertypes of [owner], or zero.
external int findSupertype(int owner, int wanted);

/// The type arguments of the supertype at [row].
external TypeArguments? supertypeArguments(int row);

/// The number of the class `Function`.
external int functionNumber();

/// The number of the class `Record`.
external int recordNumber();

/// The number of the class `Future`.
external int futureNumber();

external String className(int number);

/// Does what has to be done after each collection.
external void afterCollection();

/// Does what has to be done as an isolate other than the first ends.
external void beforeEnd();

/// Says that no memory is left for an object, and throws `OutOfMemoryError`.
external void outOfMemory();
