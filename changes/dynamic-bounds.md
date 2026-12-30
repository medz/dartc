### 🐛 Fixes

- **All members of a value of `T extends dynamic` can be used.** Reading, writing or tearing off a member, as in `value.size += 1`, was refused with `not supported yet: a use of a value of type dynamic`, though calling a method built ([#1048](https://github.com/medz/dartc/issues/1048)).
