### 📦 Size

- **Programs are up to 3% smaller.** Code that calls something anyway, or seldom runs, makes its objects with a call instead of in place. The `dart_style` command takes 2.3% less and `dartc` itself 2.7%.

### ⚡ Speed

- **Changing the order of bytes takes one instruction.** Code that turns four or eight bytes around with shifts and masks becomes the instruction of the processor for it, as does a rotation of 64 bits.
