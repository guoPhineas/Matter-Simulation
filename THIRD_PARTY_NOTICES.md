# Third-party notices

## Matter reference material, development credentials, and vectors

The development DAC, DAC key, PAI, and certification declaration in `Swift-Matter/Sources/Swift_Matter/Resources` are public development-only material from [project-chip/connectedhomeip](https://github.com/project-chip/connectedhomeip). The FFF1 certification declaration is extracted from the FFF1 branch of `src/credentials/examples/DeviceAttestationCredsExample.cpp`. The DAC and key are `credentials/development/attestation/Matter-Development-DAC-FFF1-8000-*`; the PAI is `Matter-Development-PAI-FFF1-noPID-Cert.der`.

SPAKE2+ and AES-CCM vectors and operational-certificate fixtures are derived from `src/crypto/tests/SPAKE2P_RFC_test_vectors.h`, `src/crypto/tests/AES_CCM_128_test_vectors.h`, and `src/credentials/tests/CHIPCert_test_vectors.cpp` in the same repository. Copyright Project CHIP Authors, 2020–2025, licensed under Apache License 2.0. The original license is included at `Licenses/Apache-2.0.txt`.

The Swift state machines were developed with reference to the Matter specification and the SDK's PASESession, CASESession, CryptoContext, certificate encoding, and setup-payload implementations. The SDK is not linked into this application. Matter specifications are available from [Connectivity Standards Alliance](https://csa-iot.org/developer-resource/specifications-download-request/).

## Cryptography dependencies

[SwiftECC](https://github.com/leif-ibsen/SwiftECC), [BigInt](https://github.com/leif-ibsen/BigInt), [ASN1](https://github.com/leif-ibsen/ASN1), and [Digest](https://github.com/leif-ibsen/Digest) are Copyright Leif Ibsen and are distributed under their respective MIT license files. SwiftECC supplies general elliptic-curve arithmetic for SPAKE2+. CryptoKit and public CommonCrypto APIs supply the remaining system cryptographic primitives. Dependency versions are recorded in Swift Package Manager resolution files.

The cryptographic integration and protocol implementation have not undergone an independent security audit.
