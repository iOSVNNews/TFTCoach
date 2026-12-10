#pragma once
#include "tft_predictor.h"
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    TFT_ROLL_STYLE_AUTO = 0,     // Tự đọc theo đội trong prompt
    TFT_ROLL_STYLE_SLOW_L5,      // Slow roll 1 vàng ở Level 5 (>50v)
    TFT_ROLL_STYLE_SLOW_L6,      // Slow roll 2 vàng ở Level 6 (>50v)
    TFT_ROLL_STYLE_SLOW_L7,      // Slow roll 3 vàng ở Level 7 (>50v)
    TFT_ROLL_STYLE_FAST_8,       // Giữ vàng lên cấp 8 rồi roll (4-2 / 4-5)
    TFT_ROLL_STYLE_TEMPO_FLEX    // Giữ nhịp máu, lên cấp đúng vòng rồi xoay bài
} tft_roll_style;

typedef enum {
    TFT_ECON_SAVE = 0,      // Giữ vàng lấy lãi
    TFT_ECON_LEVEL,         // Mua XP lên cấp
    TFT_ECON_ROLL_SLOW,     // Slow roll phần vàng dư trên mốc (vd >50v)
    TFT_ECON_ROLL_ALLIN     // Roll mạnh / xả vàng giữ máu hoặc chốt khung
} tft_econ_action;

typedef struct {
    const char *id;
    const char *name;
    const char *carry;
    const char *units_csv;      // Core champions in comp (English names matching TFT client)
    const char *style_label;    // Short Vietnamese summary of roll cadence
    tft_roll_style style;
    int target_level;           // Main roll level (5, 6, 7, 8)
    int roll_stage_major;       // Earliest stage major to start rolling
    int roll_stage_minor;       // Earliest stage minor to start rolling
    int min_gold_floor;         // Gold floor during slow-roll (typically 50, or 30 for tempo)
} tft_comp_preset;

typedef struct {
    tft_econ_action action;
    int interest;               // Current interest gold (0..5)
    int gold_floor;             // Recommended gold to keep
    int roll_budget;            // Gold available to spend right now
    bool is_urgent;             // True on low HP / all-in / stage roll spike
    char comp_name[64];
    char shop_hits[256];        // Matching units spotted in Shop
    char alert_line[256];       // Single-line HUD banner ("GIỮ VÀNG..." / "ROLL NGAY...")
    char detail_reason[512];    // Full Vietnamese explanation
} tft_econ_advice;

// Ngôn ngữ câu tư vấn: false = tiếng Việt (mặc định), true = English.
void tft_set_language_en(bool english);

// Number of built-in preset comps (index 0 is "Tự theo prompt").
int tft_comp_count(void);
const tft_comp_preset *tft_comp_get(int index);
int tft_comp_find_by_id(const char *id);

// Evaluate real-time economy decision (SAVE / LEVEL / SLOW ROLL / ALL-IN ROLL)
// using the selected preset comp, parsed game state, and optional raw prompt text (to scan Shop).
tft_econ_advice tft_advise_economy(const tft_comp_preset *comp,
                                   const tft_parsed_state *st,
                                   const char *raw_prompt_text);

// Inject or replace the "Đội meta: ..." line in prompt text when a preset comp (index > 0) is active.
void tft_comp_inject_into_prompt(const tft_comp_preset *comp,
                                 const char *prompt_in,
                                 char *prompt_out,
                                 size_t out_len);

#ifdef __cplusplus
}
#endif
