part of 'emitter.dart';

/// Operations on doubles, and on the bits of a word.
extension on FunctionEmitter {
  void _floating(ValueId id, WordOp operation) {
    final d = _target(id);
    switch (operation) {
      case SignedI64ToF64(:final value):
        _words.add(signedToDouble(d, _read(value, _left)));
      case ConvertFloat(:final value, :final narrow):
        _words.add(
          convertFloat(d, _read(value, _doubleScratch), narrow: narrow),
        );
      case AddI64(:final left):
        _words.add(negateDouble(d, _read(left, _doubleScratch)));
      case AndI64(:final left):
        _words.add(absoluteDouble(d, _read(left, _doubleScratch)));
      case SqrtF64(:final value):
        _words.add(sqrtDouble(d, _read(value, _doubleScratch)));
      case RoundF64(:final direction, :final value):
        _words.add(roundDouble(direction, d, _read(value, _doubleScratch)));
      case F64ToSignedI64(:final value):
        _words.add(doubleToSigned(d, _read(value, _doubleScratch)));
      case ProductF64():
        _product(d, operation);
      case BinaryF64(:final operation, :final left, :final right):
        final n = _read(left, _doubleScratch);
        final m = right == left ? n : _read(right, d0 + 30);
        _words.add(binaryDouble(operation, d, n, m));
      default:
        throw StateError('No operation on doubles: $operation');
    }
    _write(id, d);
  }

  void _product(int d, ProductF64 op) {
    final n = _read(op.left, _doubleScratch);
    final m = op.right == op.left ? n : _read(op.right, d0 + 30);
    final a = op.term == op.left ? n : _read(op.term, d0 + 29);
    _words.add(productDouble(op.mode, d, n, m, a));
  }

  void _bits(int d, WordOp op) {
    switch (op) {
      case RotateRightI64(:final value, :final bits):
        _words.add(rotateRight(d, _read(value, _left), bits));
      case ShiftRightI64(:final value, :final bits, :final signed):
        final n = _read(value, _left);
        _words.add(
          signed ? shiftRightSigned(d, n, bits) : shiftRight(d, n, bits),
        );
      case CountZerosI64(:final value, :final trailing):
        final src = _read(value, _left);
        if (trailing) _words.add(reverseBits(d, src));
        _words.add(leadingZeros(d, trailing ? d : src));
      case SignExtendI32(:final value):
        _words.add(signExtendWord32(d, _read(value, _left)));
      case ZeroExtendI32(:final value):
        _words.add(moveWord32(d, _read(value, _left)));
      case PopulationI64(:final value):
        _words.addAll(population(d, _read(value, _left), _doubleScratch));
      case ShiftRightByI64(:final left, :final right, :final signed):
        final n = _read(left, _left), m = _read(right, _right);
        _words.add(
          signed
              ? shiftRightSignedRegister(d, n, m)
              : shiftRightRegister(d, n, m),
        );
      case MultiplyHighI64(:final left, :final right):
        _words.add(multiplyHigh(d, _read(left, _left), _read(right, _right)));
      default:
        throw StateError('No operation on bits: $op');
    }
  }
}
