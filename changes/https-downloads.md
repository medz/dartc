### ⚡ Speed

- **Large downloads over HTTPS are faster.** `HttpClient` and `SecureSocket` read up to the end of a TLS record, so that most of what arrives is copied once less. 400 MB from the same machine arrive about 17% faster on Linux x64.
