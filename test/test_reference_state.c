#include "tft_reference_state.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    assert(TFTReferenceListState(3, 6, 3, false, true) == TFTReferenceRows);
    assert(TFTReferenceListState(0, 0, 0, false, true) == TFTReferenceLoading);
    assert(TFTReferenceListState(0, 0, 0, true, false) == TFTReferenceNoData);
    assert(TFTReferenceListState(0, 6, 0, false, false) == TFTReferenceNoSource);
    assert(TFTReferenceListState(0, 6, 0, true, true) == TFTReferenceLoading);
    assert(TFTReferenceListState(0, 6, 3, true, false) == TFTReferenceNoMatches);
    assert(TFTReferenceListState(0, 6, 3, true, true) == TFTReferenceNoMatches);

    // A fresh provider must not silently reset a different source's date.
    const double now = 20000, ttl = 10800;
    assert(TFTReferenceAgeAt(now, now, ttl) == TFTReferenceCurrent);
    assert(TFTReferenceAgeAt(now-ttl, now, ttl) == TFTReferenceCurrent);
    assert(TFTReferenceAgeAt(now-ttl-1, now, ttl) == TFTReferenceStale);
    assert(TFTReferenceAgeAt(0, now, ttl) == TFTReferenceUnknown);
    assert(TFTReferenceAgeAt(now+1, now, ttl) == TFTReferenceUnknown);
    assert(TFTReferenceAgeAt(NAN, now, ttl) == TFTReferenceUnknown);
    assert(!TFTReferenceHasAverage(NAN) && !TFTReferenceHasAverage(8.1));
    assert(!TFTReferenceHasAverage(0) && TFTReferenceHasAverage(4.5));
    assert(!TFTReferenceHasRate(0) && !TFTReferenceHasRate(1.1));
    assert(!TFTReferenceHasRate(INFINITY) && TFTReferenceHasRate(.625));

    size_t cases = 0;
    for (size_t n = 1; n <= 16; ++n) for (int width = 196; width <= 792; ++width) {
        const size_t k = TFTReferenceColumns(n, width, 6);
        assert(k && k <= n);
        const int side = (width - (int)(k - 1) * 6) / (int)k;
        assert(side >= 44 && k * (side + 6) - 6 <= (size_t)width);
        ++cases;
    }
    printf("PASS: empty/search/provider states, timestamps, statistics, %zu grid layouts\n", cases);
}
