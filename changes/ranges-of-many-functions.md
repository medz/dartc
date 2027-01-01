### 🐛 Fixes

- **A program of about 65,000 functions can catch exceptions.** The table that finds a handler was sized before the functions got their final order, and was cut if that order needed more room. Such a program crashed at its first `throw`.
