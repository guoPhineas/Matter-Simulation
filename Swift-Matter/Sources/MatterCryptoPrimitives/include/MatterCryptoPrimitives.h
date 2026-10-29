// Public macOS CommonCrypto primitives. Protocol logic lives in Swift.
#ifndef MATTER_CRYPTO_PRIMITIVES_H
#define MATTER_CRYPTO_PRIMITIVES_H
#include <stdint.h>
#include <stddef.h>
int matter_aes_block(const uint8_t *key, const uint8_t *input, uint8_t *output);
int matter_pbkdf2(const uint8_t *password, size_t password_count, const uint8_t *salt, size_t salt_count, uint32_t rounds, uint8_t *output, size_t output_count);
#endif
