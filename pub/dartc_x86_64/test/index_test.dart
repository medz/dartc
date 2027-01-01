import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test('a bit scan needs the zero result on every unguarded edge', () {
    List<int> scan(bool join, {bool turned = false}) {
      final f = WordBuilder(Declaration(library: 'test', name: 'scan')),
          e = f.block(1);
      final x = e.parameters.single, use = f.block(), zero = f.block();
      e.end = turned
          ? Branch(e.add(EqualI64(x, e.number(0))), zero.edge(), use.edge())
          : Branch(x, use.edge(), zero.edge());
      zero.end = join ? Jump(use.edge()) : Return(zero.number(73));
      use.end = Return(use.add(CountZerosI64(x, trailing: true)));
      return compileFunction(f.finish(), 'scan', (d) => d.name).code;
    }

    const zero = [0x49, 0x0f, 0x44, 0xc3]; // CMOVE rax, r11
    expect(scan(false), isNot(containsAllInOrder(zero)));
    // TZCNT RAX, RDI is also BSF RAX, RDI on pre-BMI1 hosts.
    expect(scan(false), containsAllInOrder([0xf3, 0x48, 0x0f, 0xbc, 0xc7]));
    expect(scan(true), containsAllInOrder(zero));
    expect(scan(false, turned: true), isNot(containsAllInOrder(zero)));
    expect(scan(true, turned: true), containsAllInOrder(zero));
  });

  test('a power-of-two stride can consume the final use of its index', () {
    List<int> scale(bool again) {
      final f = WordBuilder(Declaration(library: 'test', name: 'stride'));
      final e = f.block(2);
      final [base, index] = e.parameters;
      final scaled = e.add(SubProductI64(base, index, e.number(-64)));
      e.end = Return(again ? e.add(AddI64(scaled, index)) : scaled);
      return compileFunction(f.finish(), 'stride', (d) => d.name).code;
    }

    // SHL RSI, 6 is destructive.
    const shift = [0x48, 0xc1, 0xe6, 6];
    expect(scale(false).take(4), shift);
    expect(scale(true), isNot(containsAllInOrder(shift)));
  });

  test('an access takes its index and its offset in one operand', () {
    final f = WordBuilder(Declaration(library: 'test', name: 'at')),
        e = f.block(2);
    final [base, index] = e.parameters;
    final place = e.add(AddI64(base, index));
    e.end = Return(e.add(LoadWord(place, .word32, 24)));
    // MOV EAX, [RDI + RSI + 24]
    expect(compileFunction(f.finish(), 'at', (d) => d.name).code.take(4), [
      0x8b,
      0x44,
      0x37,
      24,
    ]);
  });

  test('an access adds a far distance to the index itself', () {
    const id = Declaration(library: 'test', name: 'far');
    final f = WordBuilder(id);
    final b = f.block(2);
    final [base, index] = b.parameters;
    final scale = b.number(-4), distance = b.number(1 << 20);
    final near = b.add(SubProductI64(base, index, scale));
    final far = b.add(AddI64(near, distance));
    b.end = Return(b.add(LoadWord(far, .word32)));
    final code = compileFunction(f.finish(), id.name, (d) => d.name).code;
    // MOV EAX, [RDI + RSI * 4 + 1048576]
    expect(code.take(7), [0x8b, 0x84, 0xb7, 0, 0, 16, 0]);
  });
}
