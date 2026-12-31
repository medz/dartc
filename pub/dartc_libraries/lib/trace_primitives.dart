/// The operations that only a stack trace needs.
part of 'primitives.dart';

/// Tells the compiler that throws have to record traces. Always true.
external bool keepsTraces();

/// Whether the program records traces. Unlike [keepsTraces] it does not have it
/// do so, and a program that records none loses what this guards.
external bool readsTraces();

/// Where [body] goes on, and the word that says where it stopped. In a program
/// that records traces the lower half of that is the line.
external int resumeAddress<A, R>(Suspended<A, R> body);
external int stateWord<A, R>(Suspended<A, R> body);
