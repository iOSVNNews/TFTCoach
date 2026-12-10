#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TFT_MAX_RECENT_MATCHES 8
#define TFT_TEXT_CAP 128

typedef struct {
    int stage_major;
    int stage_minor;
    int level;
    int xp_cur;
    int xp_max;
    int gold;
    int hp;
    int streak; // >0 win streak, <0 loss streak
    float top4_level;
    int top4_hp;
    int bot4_hp;
    int board_units;
    int two_star_units;
    int three_star_units;
    int item_count;
    bool valid;
} tft_parsed_state;

typedef struct {
    int placement; // 1..8
    int lp_delta;  // e.g. +21, -13, 0
} tft_match_record;

typedef struct {
    char rank_name[64]; // e.g. "Bronze I"
    int lp;             // 0..99+
    int last_lp_delta;
    bool has_last_delta;

    tft_match_record recent[TFT_MAX_RECENT_MATCHES];
    int recent_count;

    // Online Top-4 predictor stats
    int model_version;
    int match_count;
    int top4_correct;
    double train_loss;
    double eval_loss;
    bool is_learning;
    double top4_weights[6]; // bias + 5 features

    // Online Round-win predictor stats
    int round_total;
    int round_correct;
    double round_weights[7]; // bias + 6 features
    double last_round_prob;
    bool has_last_round_prob;
    double last_round_features[6];
} tft_predictor_state;

// Initialize predictor state with sensible defaults.
void tft_predictor_init(tft_predictor_state *s);

// Load/save state from/to a JSON file on disk. Returns true on success.
bool tft_predictor_load(tft_predictor_state *s, const char *path);
bool tft_predictor_save(const tft_predictor_state *s, const char *path);

// Parse Vietnamese TFT game state text (e.g. "Vòng 2-3. Level 4 (XP 2/10), vàng 8, máu 91...").
tft_parsed_state tft_parse_state_text(const char *text);

// Estimate round win probability [0.0, 1.0] and Top-4 probability [0.0, 1.0] from parsed state.
double tft_predictor_eval_round(tft_predictor_state *s, const tft_parsed_state *st);
double tft_predictor_eval_top4(const tft_predictor_state *s, const tft_parsed_state *st);

// Record actual round outcome (won = true/false) and update round-win weights online.
void tft_predictor_record_round(tft_predictor_state *s, const tft_parsed_state *st, bool won);

// Record finished match placement (1..8) and LP delta, update Top-4 weights & rank LP.
void tft_predictor_record_match(tft_predictor_state *s, const tft_parsed_state *last_st, int placement, int lp_delta);

// Update rank display name and current LP manually.
void tft_predictor_set_rank(tft_predictor_state *s, const char *rank_name, int lp);

// Format the compact multi-line HUD summary matching the in-game overlay style.
// Any optional string (llm_think, llm_json_summary) may be NULL or empty.
void tft_format_hud_text(const tft_predictor_state *s,
                         const tft_parsed_state *st,
                         double llm_seconds,
                         const char *llm_think,
                         const char *llm_action_line,
                         char *out,
                         size_t out_len);

// Extended HUD formatter including real-time economy alert & matching shop hits.
void tft_format_hud_text_full(const tft_predictor_state *s,
                              const tft_parsed_state *st,
                              double llm_seconds,
                              const char *econ_alert_line,
                              const char *shop_hits,
                              const char *llm_think,
                              const char *llm_action_line,
                              char *out,
                              size_t out_len);

// Condense LLM JSON response into a single compact overlay line:
// e.g. "2-3 Qwen: save · vào Lucian, Taric · carry Nasus · Nasus: Red Buff · trước: Nasus, Taric"
void tft_format_compact_decision_line(const tft_parsed_state *st,
                                      const char *json_str,
                                      char *out,
                                      size_t out_len);

#ifdef __cplusplus
}
#endif
