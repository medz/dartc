# 已验证的不变量

## 整数和浮点数混合比较（#58、#141）

设 `i` 为二进制补码的 64 位有符号整数，`d` 为任一 IEEE 754 binary64 值。令 `r = intDoubleDifference(i, d)`。对 `<`、`==`、`>` 中的每个关系 `op`，不变量是 `r op 0 ⇔ i op d`。右边使用精确数值，NaN 参与的三个关系均为假。两种零、无穷和次正规数都在定义域内。

[`mixed_comparison.smt2`](mixed_comparison.smt2) 编码了 [运行时实现](../../src/lib/src/heap/numbers.dart) 的整数拆分、整数到浮点数的转换和两次浮点减法。每个浮点操作都按就近舍入，平局取偶数。独立的参照把两侧精确转换为 binary128，再比较大小。binary128 的有效精度为 113 位，指数范围也覆盖 binary64，因此两个转换都精确。

模型向求解器询问是否存在使任一关系不同的输入。用 `z3 specs/proofs/mixed_comparison.smt2` 复核，Z3 5.4.1 返回 `unsat`。这覆盖模型中的两个输入的完整定义域。模型采用 [SMT-LIB 浮点语义](https://smt-lib.org/theories-FloatingPoint.shtml)。

旧算法先将 `i` 舍入为 binary64 再比较。取 `i = 9007199254740993`、`d = 9007199254740992.0` 即得反例，旧算法得到相等，精确值满足 `i > d`。

模型与编译器各阶段的对应另由 [生成测试](../../test/driver/mixed_comparison_test.dart) 检查。它用整数尾数和二进制指数构成有理数，以 `BigInt` 算出期望值，再让 HIR、LIR、优化后的代码和原生代码执行同一段 Dart。测试会报告首个不符的整数、浮点位型和期望顺序。
