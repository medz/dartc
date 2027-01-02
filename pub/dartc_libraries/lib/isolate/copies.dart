/// What copies of objects look like while they are only bytes, for messages and
/// for snapshots.
library;

import 'dart:typed_data' show TypedData;

import 'package:dartc_libraries/event_loop.dart' show Alarm;
import 'package:dartc_libraries/iterables/iterables.dart' show Rehashed;
import 'package:dartc_libraries/primitives.dart';

// The layout of an object: the class in the low half of the first word, then a
// word for each field. An array has a count in its third word and then its
// elements.
const countStart = 16;
const elementsStart = 24;
const wordBytes = 8;

// The copies of a message start with the bytes of the objects and the place of
// the last reference, or 0. The objects follow, then the notes. Places are
// offsets from the first object. A reference has the place that it leads to in
// its upper half and the reference before it in its lower one, in words.
const chainStart = 8;
const objectsStart = 16;

/// The word for a root that is the first object. A constant that each isolate
/// makes for itself has its number, all bits inverted, in place of the 0. No
/// other word that a reference can be ends in these three bits.
const isCopy = 4;
const kindMask = 7;

// What a note says of the place that it has with one of these.

/// The address there is a place.
const isAddress = 1;

/// The reference there is to the constant with this number.
const isConstant = 2;

/// The address there is an offset in the array of the block that the
/// reference two words on leads to.
const isInBlock = 3;

// The objects that these tell of need more than their copy.

/// A table there has entries for the hash codes of the other isolate.
const isTable = 4;

/// The object there has the bytes of a [Handed].
const isTransferable = 5;

/// A block is there.
const isBlock = 6;

/// The address there, of something that the program itself has, is an offset
/// from that of its [objectLayouts]. Only snapshots have these, as the program
/// can be elsewhere when it reads one.
const isInProgram = 7;

/// Instead of a note: the object is an [Alarm].
const isAlarm = -1;

/// Instead of a note: the object is a [TypedData], whose address is that of its
/// first element.
const isView = -2;

int aligned(int bytes) => (bytes + 7) & -8;

// What is the same for all objects of a class takes one of a few places by its
// tag: one more than that, its [messageShape], the offset of its layout, and the
// note for its objects or 0. A layout has the bytes without elements, how many
// references follow and their offsets, the bytes of an element or 0, and how
// many weak references follow and their offsets, each in half a word. Elements
// of a word are references.
const classCount = 32;
const classBytes = 32;
const shapeStart = 8;
const layoutStart = 16;
const noteStart = 24;
final knownClasses = Bytes(classCount * classBytes);

/// The classes of objects and where each object has its copy.
abstract base class Copies() {
  final classes = knownClasses;
  final layouts = objectLayouts();
  final notes = <int>[];

  /// Finds the class of the object at [address].
  int knownClassOf(int address) {
    final tag = loadUint32(address), at = tag % classCount * classBytes;
    if (classes.getInt64(at) != tag + 1) learn(at, tag, valueOf(address));
    return at;
  }

  void learn(int at, int tag, Object? object) {
    classes
      ..set64(at, tag + 1)
      ..set64(at + shapeStart, messageShape(tag))
      ..set64(at + layoutStart, loadUint32(layouts + 4 * tag))
      ..set64(at + noteStart, switch (object) {
        Rehashed() => isTable,
        Handed() => isTransferable,
        Alarm() => isAlarm,
        TypedData() => isView,
        _ => 0,
      });
  }
}

/// An object with bytes that go to the isolate that gets a message.
abstract interface class Handed() {}

/// Tells what bytes that are in no object need to be one.
final bytesSample = Bytes(8);
