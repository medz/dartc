part of '../dartc_frontend.dart';

/// Field accesses state how many fields every object of the class has, which
/// lets another field of the same object be read before a test selects it.
extension on _Builder {
  ValueId _readField(ValueId receiver, FieldElement field) => _define(
    ReadField(
      receiver,
      objects.slot(field),
      reference: objects.traced(field),
      size: objects.sizeWith(field),
    ),
  );

  void _write(ValueId receiver, FieldElement field, ValueId value) => _define(
    WriteField(
      receiver,
      objects.slot(field),
      value,
      reference: objects.traced(field),
      size: objects.sizeWith(field),
    ),
  );
}
