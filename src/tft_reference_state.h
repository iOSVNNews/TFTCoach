// Display-only decisions for the static Meta library. No match state, network
// clients or AI dependencies. Shared with the offline fixture tests.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <math.h>

typedef enum {
    TFTReferenceRows,
    TFTReferenceLoading,
    TFTReferenceNoMatches,
    TFTReferenceNoSource,
    TFTReferenceNoData
} TFTReferenceState;

static inline TFTReferenceState TFTReferenceListState(size_t visible, size_t total, size_t sourceCount,
                                                       bool hasQuery, bool refreshing) {
    if (visible) return TFTReferenceRows;
    if (!total) return refreshing ? TFTReferenceLoading : TFTReferenceNoData;
    if (!sourceCount) return refreshing ? TFTReferenceLoading : TFTReferenceNoSource;
    return hasQuery ? TFTReferenceNoMatches : TFTReferenceNoData;
}

typedef enum {
    TFTReferenceUnknown,
    TFTReferenceCurrent,
    TFTReferenceStale
} TFTReferenceAge;

static inline TFTReferenceAge TFTReferenceAgeAt(double timestamp, double now, double lifetime) {
    if (!isfinite(timestamp) || !isfinite(now) || timestamp <= 0 || timestamp > now)
        return TFTReferenceUnknown;
    return now - timestamp > lifetime ? TFTReferenceStale : TFTReferenceCurrent;
}

static inline bool TFTReferenceHasAverage(double average) {
    return isfinite(average) && average >= 1 && average <= 8;
}

// Zero also represents a missing field in legacy caches. Never invent a rate.
static inline bool TFTReferenceHasRate(double rate) {
    return isfinite(rate) && rate > 0 && rate <= 1;
}

// Balance short rows and never squeeze an entire roster into unreadable
// portraits. Keep the original left-to-right champion order.
static inline size_t TFTReferenceColumns(size_t n, double width, double gap) {
    if (!n || !isfinite(width) || width <= 0) return 1;
    size_t capacity = (size_t)((width + gap) / (44.0 + gap));
    if (!capacity) return 1;
    size_t rows = 1 + (n - 1) / capacity;
    return 1 + (n - 1) / rows;
}
