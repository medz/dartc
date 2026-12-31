/// The tags of the objects that every program can have.
library;

/// The tags of values in general form. The lowest bit of a word that is no
/// address adds to the tag of a bool. Those of int and double follow each
/// other, so one range has all numbers. A wide String has one bit more than a
/// narrow one.
const nullTag = 0, boolTag = 1, intTag = 2, doubleTag = 3;
const narrowTag = 4, wideTag = 5;
