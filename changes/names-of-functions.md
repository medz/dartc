### 🐛 Fixes

- **The text of a function tells its name and type.** `'$handler'` and `handler.toString()` give, for example, `Function Pages.login() => void`, and `Function () => int` for one without a name. Since 0.8.0 they gave only `Closure`. The form differs from that of 0.7.0, `Closure: () => void from Function 'login':.`. A function deep inside another object or record can still show as `Function` alone where the program prints only what holds it. Programs that show no functions do not grow ([#933](https://github.com/medz/dartc/issues/933)).
