#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Live game snapshot produced by an external hook (e.g. dylib memory reader or OCR).
// When no external hook is attached, TFTCoach operates in manual/template mode.
typedef struct {
    int stage_major;
    int stage_minor;
    int level;
    int xp_cur;
    int xp_max;
    int gold;
    int hp;
    int streak;     // >0 win streak, <0 loss streak
    int max_units;

    float top4_level;
    int top4_hp;
    int bot4_hp;

    char rank_name[64];
    int lp;
    bool has_lp;

    char comp_text[256];
    char board_text[512];
    char bench_text[512];
    char items_text[256];
    char shop_text[256];
    char traits_text[256];

    uint64_t seq;
} tft_live_snapshot;

typedef bool (*tft_hook_provider_fn)(tft_live_snapshot *out, void *user);

// Register an external snapshot provider (e.g. from a game dylib hook).
void tft_hook_register_provider(tft_hook_provider_fn fn, void *user);

// Returns true if an external provider has been registered.
bool tft_hook_has_provider(void);

// Poll the registered provider (if any) and publish a new snapshot when it returns true.
bool tft_hook_refresh_from_provider(void);

// Thread-safe push of a snapshot from any hook/OCR thread.
void tft_hook_push_snapshot(const tft_live_snapshot *snap);

// Thread-safe poll: returns true if a newer snapshot (seq > *last_seq) is available.
bool tft_hook_poll_snapshot(tft_live_snapshot *out, uint64_t *last_seq);

// Format a live snapshot into a planning-phase Vietnamese prompt compatible with TFT-Qwen3-0.6B.
void tft_hook_build_prompt(const tft_live_snapshot *snap, char *out, size_t out_len);

#ifdef __cplusplus
}
#endif
