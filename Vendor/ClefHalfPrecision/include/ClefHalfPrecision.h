#ifndef VAPOR_CLEF_HALF_PRECISION_H
#define VAPOR_CLEF_HALF_PRECISION_H

#include <stdint.h>
#include <string.h>

// Core ML's float16 buffers use IEEE binary16 on both Apple and Intel platforms.
// Swift's Float16 is unavailable on Intel macOS. Keep raw buffer storage explicit.
static inline uint16_t vapor_clef_encode_half(double value) {
    _Float16 half = (_Float16)value;
    uint16_t bits;
    memcpy(&bits, &half, sizeof(bits));
    return bits;
}

static inline float vapor_clef_decode_half(uint16_t bits) {
    _Float16 half;
    memcpy(&half, &bits, sizeof(half));
    return (float)half;
}

#endif
