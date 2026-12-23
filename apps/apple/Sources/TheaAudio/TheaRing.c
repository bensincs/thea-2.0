#include "TheaRing.h"
#include <stdlib.h>

#define CAPACITY 131072u
struct TheaRing {
    float data[CAPACITY];
    _Atomic uint64_t written, taken;
    _Atomic double rate;
    _Atomic uint32_t generation, block;
    // Reader-only state.
    uint32_t seen; double fraction, cushion; bool primed;
};
TheaRing *TheaRingCreate(void) { TheaRing *ring = calloc(1, sizeof *ring); atomic_store(&ring->rate, 48000); ring->cushion = 0.03; return ring; }
void TheaRingFree(TheaRing *ring) { free(ring); }
void TheaRingConfigure(TheaRing *ring, double rate) { atomic_store(&ring->rate, rate); atomic_store(&ring->block, 0); atomic_fetch_add(&ring->generation, 1); }
void TheaRingWrite(TheaRing *ring, const float *samples, uint32_t count) {
    const uint64_t at = atomic_load_explicit(&ring->written, memory_order_relaxed);
    if (count > atomic_load(&ring->block)) atomic_store(&ring->block, count);
    if (at + count - atomic_load_explicit(&ring->taken, memory_order_acquire) > CAPACITY) return; // Nobody is reading.
    for (uint32_t i = 0; i < count; i++) ring->data[(at + i) & (CAPACITY - 1)] = samples[i];
    atomic_store_explicit(&ring->written, at + count, memory_order_release);
}
void TheaRingMix(TheaRing *ring, float *out, uint32_t count, float gain) {
    const uint64_t end = atomic_load_explicit(&ring->written, memory_order_acquire);
    uint64_t at = atomic_load_explicit(&ring->taken, memory_order_relaxed);
    const double rate = atomic_load(&ring->rate);
    const uint32_t generation = atomic_load(&ring->generation);
    if (generation != ring->seen) { ring->seen = generation; ring->primed = false; ring->fraction = 0; ring->cushion = 0.03; at = end; }
    // Bluetooth microphones deliver large chunks, so always hold more than one.
    const double least = atomic_load(&ring->block) + 0.015 * rate, wanted = ring->cushion * rate, target = wanted > least ? wanted : least;
    double held = (double)(end - at);
    // A long backlog means reading paused; jump to recent audio instead of lagging.
    if (held > target + 0.15 * rate) { at = end - (uint64_t)target; held = target; }
    if (!ring->primed) { if (held < target) { atomic_store_explicit(&ring->taken, at, memory_order_release); return; } ring->primed = true; }
    double bend = (held - target) / target * 0.002;
    bend = bend > 0.004 ? 0.004 : bend < -0.004 ? -0.004 : bend;
    const double step = rate / 48000 * (1 + bend);
    for (uint32_t i = 0; i < count; i++) {
        if (at + 1 >= end) { ring->primed = false; if (ring->cushion < 0.12) ring->cushion *= 1.4; break; } // Ran dry: keep more in hand next time.
        const float a = ring->data[at & (CAPACITY - 1)], b = ring->data[(at + 1) & (CAPACITY - 1)];
        out[i] += (a + (b - a) * (float)ring->fraction) * gain;
        for (ring->fraction += step; ring->fraction >= 1; ring->fraction -= 1) at++;
    }
    if (at > end) at = end;
    atomic_store_explicit(&ring->taken, at, memory_order_release);
}
