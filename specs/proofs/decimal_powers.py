"""Checks the finite power and exponent tables in core/decimal.dart exactly."""

from fractions import Fraction


def floor_log2(value):
    near = value.numerator.bit_length() - value.denominator.bit_length()
    return near - (value < Fraction(2) ** near)


def normalized(value, bits):
    return int(value * Fraction(2) ** (bits - floor_log2(value)))


def check_powers():
    limbs = [0xdf9b3029, 0x13bb0f7a, 0x25e8e89c, 0xbebcdc4f, 0xff77b1fc]
    approximation = sum(limb << (32 * i) for i, limb in enumerate(limbs))
    assert approximation == normalized(Fraction(10) ** -292, 159)
    for exponent in range(-292, 325):
        value = Fraction(10) ** exponent
        if exponent == 0:
            approximation = 1 << 159
        assert (approximation >> 34) == normalized(value, 125), exponent
        assert (exponent * 1741647 >> 19) == floor_log2(value), exponent
        if 0 <= exponent <= 27:
            high = 5**exponent << (62 + exponent - floor_log2(value))
            assert (high << 63) + 1 == normalized(value, 125) + 1, exponent
        shift = floor_log2(value * 10) - floor_log2(value) - 1
        approximation = (approximation * 5) >> shift


def check_exponents():
    for exponent in range(-1074, 972):
        for narrow in (False, True):
            width = Fraction(2) ** exponent
            if narrow:
                width *= Fraction(3, 4)
            decimal = (exponent * 315653 - (131007 if narrow else 0)) >> 20
            assert Fraction(10) ** decimal <= width < Fraction(10) ** (decimal + 1)
            assert -292 <= -decimal <= 324


if __name__ == "__main__":
    check_powers()
    check_exponents()
    print("617 cached powers and 4,092 decimal exponents agree with exact rationals.")
