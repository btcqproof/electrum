/* BTCQ Electrum: exported C API around the vendored PQClean ML-DSA-65 code (public domain),
 * the same files BTCQ Core uses in src/crypto/mldsa65/. Built as libbtcq_mldsa65. */
#include <stddef.h>
#include <stdint.h>
#include "api.h"

#if defined(_WIN32)
#define BTCQ_EXPORT __declspec(dllexport)
#else
#define BTCQ_EXPORT __attribute__((visibility("default")))
#endif

BTCQ_EXPORT int btcq_mldsa65_keypair_seed(uint8_t *pk, uint8_t *sk, const uint8_t *seed32)
{
    return PQCLEAN_MLDSA65_CLEAN_crypto_sign_keypair_seed(pk, sk, seed32);
}

BTCQ_EXPORT int btcq_mldsa65_sign(uint8_t *sig, size_t *siglen, const uint8_t *m, size_t mlen,
                                  const uint8_t *ctx, size_t ctxlen, const uint8_t *sk, const uint8_t *rnd32)
{
    return PQCLEAN_MLDSA65_CLEAN_crypto_sign_signature_ctx_rnd(sig, siglen, m, mlen, ctx, ctxlen, sk, rnd32);
}

BTCQ_EXPORT int btcq_mldsa65_verify(const uint8_t *sig, size_t siglen, const uint8_t *m, size_t mlen,
                                    const uint8_t *ctx, size_t ctxlen, const uint8_t *pk)
{
    return PQCLEAN_MLDSA65_CLEAN_crypto_sign_verify_ctx(sig, siglen, m, mlen, ctx, ctxlen, pk);
}
