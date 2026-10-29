#include "MatterCryptoPrimitives.h"
#include <CommonCrypto/CommonCryptor.h>
#include <CommonCrypto/CommonKeyDerivation.h>
int matter_aes_block(const uint8_t *key, const uint8_t *input, uint8_t *output) {
    size_t written = 0;
    return CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode, key, 16, NULL, input, 16, output, 16, &written);
}
int matter_pbkdf2(const uint8_t *password, size_t password_count, const uint8_t *salt, size_t salt_count, uint32_t rounds, uint8_t *output, size_t output_count) {
    return CCKeyDerivationPBKDF(kCCPBKDF2, (const char *)password, password_count, salt, salt_count, kCCPRFHmacAlgSHA256, rounds, output, output_count);
}
