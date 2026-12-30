### 🐛 Fixes

- **Functions made in a loop that gives a late variable its value keep their own loop variables.** After `late final each = [for (var i = 0; i < 3; i++) () => i];`, all of them could give 3 if the program reads `each` in more than one place.
