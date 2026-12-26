# Fixtures

Test keys only, never used for anything real.

| File | Made with | Holds |
| --- | --- | --- |
| `openssl3_lambda_private.pem` | `openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048` (OpenSSL 3) | A key whose private exponent is reduced modulo λ(n), for which pointycastle's `RSAPrivateKey.publicExponent` is wrong; BoringSSL refused to sign with it until the signer computed the exponent itself. The same file as tom_crypto's `test/fixtures/rsa/openssl3_lambda_private.pem`. |
