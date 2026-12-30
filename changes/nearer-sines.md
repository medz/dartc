### 🐛 Fixes

- **`sin` and `cos` give the nearest `double` far more often**: 99.8% of the time instead of 97%. `cos(1.0)` was one unit in the last place off, and tests of Flutter that compare rotations exactly failed ([#1058](https://github.com/medz/dartc/issues/1058)).
