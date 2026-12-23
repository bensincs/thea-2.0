#pragma once
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>

/// Lock-free mono buffer between two audio clocks. One thread writes at the source
/// rate, one reads at 48 kHz. Reading speed bends very slightly to absorb drift.
typedef struct TheaRing TheaRing;
TheaRing *TheaRingCreate(void);
void TheaRingFree(TheaRing *ring);
/// Safe while running; the reader restarts cleanly.
void TheaRingConfigure(TheaRing *ring, double sourceRate);
void TheaRingWrite(TheaRing *ring, const float *samples, uint32_t count);
/// Adds `count` samples at 48 kHz into `out`. Adds nothing while refilling.
void TheaRingMix(TheaRing *ring, float *out, uint32_t count, float gain);
