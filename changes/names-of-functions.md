### 🐛 Fixes

- **The text of a function has its type and name again.** `'$handler'` and `handler.toString()` give, for example, `Closure: () => void from Function 'login':.`, as in 0.7.0. Since 0.8.0 they gave only `Closure`. A function deep inside another object or record can still show as `Closure` where the program prints only what holds it. Programs that show no functions do not grow ([#933](https://github.com/medz/dartc/issues/933)).
