/// The operations that only a stack trace needs.
part of 'primitives.dart';

/// Tells the compiler that throws have to record traces. Always true.
external bool keepsTraces();

/// Whether traces tell lines and who waits. A program whose traces only name
/// functions loses what this guards.
external bool tracesLines();

/// Where [body] goes on, and the word that says where it stopped. In a program
/// whose traces tell lines the lower half of that is the line.
external int resumeAddress<A, R>(Suspended<A, R> body);
external int stateWord<A, R>(Suspended<A, R> body);
