#include "config04_internal.h"

#include <stdint.h>

static const uint32_t C4_K[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u,
    0x923f82a4u, 0xab1c5ed5u, 0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u, 0xe49b69c1u, 0xefbe4786u,
    0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u,
    0x06ca6351u, 0x14292967u, 0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u, 0xa2bfe8a1u, 0xa81a664bu,
    0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au,
    0x5b9cca4fu, 0x682e6ff3u, 0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

static uint32_t c4_rotr(uint32_t x, unsigned int n) {
    return (x >> n) | (x << (32u - n));
}

static void c4_sha256_block(uint32_t state[8], const unsigned char block[64]) {
    uint32_t w[64];
    for (size_t i = 0; i < 16; i++) {
        w[i] = ((uint32_t)block[i * 4] << 24)
            | ((uint32_t)block[i * 4 + 1] << 16)
            | ((uint32_t)block[i * 4 + 2] << 8)
            | (uint32_t)block[i * 4 + 3];
    }
    for (size_t i = 16; i < 64; i++) {
        uint32_t s0 = c4_rotr(w[i - 15], 7) ^ c4_rotr(w[i - 15], 18)
            ^ (w[i - 15] >> 3);
        uint32_t s1 = c4_rotr(w[i - 2], 17) ^ c4_rotr(w[i - 2], 19)
            ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
    for (size_t i = 0; i < 64; i++) {
        uint32_t s1 = c4_rotr(e, 6) ^ c4_rotr(e, 11) ^ c4_rotr(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + s1 + ch + C4_K[i] + w[i];
        uint32_t s0 = c4_rotr(a, 2) ^ c4_rotr(a, 13) ^ c4_rotr(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = s0 + maj;
        h = g;
        g = f;
        f = e;
        e = d + t1;
        d = c;
        c = b;
        b = a;
        a = t1 + t2;
    }
    state[0] += a;
    state[1] += b;
    state[2] += c;
    state[3] += d;
    state[4] += e;
    state[5] += f;
    state[6] += g;
    state[7] += h;
}

void px_c4_sha256_hex(const unsigned char *data, size_t len, char out[65]) {
    static const char hex[] = "0123456789abcdef";
    uint32_t state[8] = {
        0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
        0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
    };
    size_t offset = 0;
    while (len - offset >= 64) {
        c4_sha256_block(state, data + offset);
        offset += 64;
    }
    unsigned char tail[128];
    size_t rem = len - offset;
    memset(tail, 0, sizeof(tail));
    if (rem > 0 && data != NULL) {
        memcpy(tail, data + offset, rem);
    }
    tail[rem] = 0x80;
    size_t padded = rem < 56 ? 64 : 128;
    uint64_t bits = (uint64_t)len * 8u;
    for (size_t i = 0; i < 8; i++) {
        tail[padded - 1 - i] = (unsigned char)(bits >> (i * 8));
    }
    c4_sha256_block(state, tail);
    if (padded == 128) {
        c4_sha256_block(state, tail + 64);
    }
    for (size_t i = 0; i < 8; i++) {
        for (int b = 0; b < 4; b++) {
            unsigned char byte = (unsigned char)(state[i] >> (24 - b * 8));
            size_t pos = i * 8 + (size_t)b * 2;
            out[pos] = hex[(byte >> 4) & 0xF];
            out[pos + 1] = hex[byte & 0xF];
        }
    }
    out[64] = '\0';
}
