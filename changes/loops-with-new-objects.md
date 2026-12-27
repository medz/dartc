### ⚡ Speed

- **Small loops over a list whose class is not known take less than half the time if they make objects.** Such a loop now gets a copy for the usual class of list, as loops that make none already did. That is measured with `list[i] = list[i] + other[i]` on a `List<Float32x4>`.
