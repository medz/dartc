part of '../memory.dart';

/// Memory of the calling function for [count] values, a constant, until that
/// returns. It starts at a multiple of eight and holds anything at first. In a
/// loop it is the same each time.
///
/// ```dart
/// final counts = stack<Int32>(256)..clear(256);
/// ```
///
/// Nothing keeps a pointer to it from leaving the function, after which others
/// have the memory. A function that can suspend has none. It takes up to one
/// megabyte, of which a thread has only a few.
external Pointer<T> stack<T extends SizedNativeType>([int count = 1]);

/// The bytes of [constant] in UTF-8, where the program has them. A zero follows
/// that the length does not count, as functions of C expect. To write here ends
/// the process.
external Slice<Uint8> text(String constant);

/// A pointer to [place], a field of a struct or union or an element of an
/// [Array], as `&` of C gives it. [T] is the type that C has there, such as the
/// annotation of the field.
///
/// ```dart
/// final users = addressOf<Int32>(shared.ref.users);
/// ```
///
/// Throws an [ArgumentError] if the struct is not in memory that a pointer leads
/// to, but in the heap, as one of [Struct.create] is.
external Pointer<T> addressOf<T extends SizedNativeType>(Object place);

/// Gives an external getter memory of the program itself for [count] values,
/// which are zero at the start. All threads and isolates share it, unlike a
/// variable. It starts at a multiple of eight.
///
/// ```dart
/// @Static(4096)
/// external Pointer<Uint8> get buffer;
/// ```
final class const Static([final int count = 1]);
