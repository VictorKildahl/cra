Certificates for `scripts/test-certificate-window.sh` (DER, made with OpenSSL; their keys were never kept).

- `leaf.der`: example.test, RSA, issued by `rsa-ca.der` (Cra Test RSA CA, RSA).
- `leaf-under-ed25519-ca.der`: example.test, RSA, issued by `ed25519-ca.der` (Cra Test Ed25519 CA, Ed25519).
- `ml-dsa.der`: Cra Test ML-DSA, ML-DSA-65, self-signed.

macOS's certificate sheet reads each certificate with an older parser that finds no fields in an Ed25519 or ML-DSA
certificate (crash-certificate-sheet-unreadable).
