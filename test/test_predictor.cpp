#include "tft_comp_advisor.h"
#include "tft_hook_bridge.h"
#include "tft_predictor.h"

#include <cassert>
#include <cstdio>
#include <cstring>
#include <string>

static bool dummy_provider(tft_live_snapshot *out, void *user) {
    (void)user;
    std::memset(out, 0, sizeof(*out));
    out->stage_major = 2;
    out->stage_minor = 3;
    out->level = 4;
    out->xp_cur = 4;
    out->xp_max = 10;
    out->gold = 8;
    out->hp = 91;
    out->streak = 1;
    out->max_units = 4;
    out->top4_level = 4.5f;
    out->top4_hp = 92;
    out->bot4_hp = 89;
    std::snprintf(out->rank_name, sizeof(out->rank_name), "%s", "Bronze I");
    out->lp = 62;
    out->has_lp = true;
    std::snprintf(out->board_text, sizeof(out->board_text), "%s", "Nasus 2★ [Red Buff], Lucian 1★, Taric 1★");
    return true;
}

int main() {
    // 1. Parse Vietnamese state text
    const char *sample =
        "Vòng 2-3. Level 4 (XP 4/10), vàng 8, máu 91, ra sân tối đa 4. Chuỗi: thắng 2. Mốc top 4: level 4.5, máu 92. Bot 4: máu 89.\n"
        "Trên sàn: Nasus 2★ [Tear Of The Goddess, Red Buff], Gnar 2★ [Crownguard], Lucian 1★, Taric 1★.\n";
    tft_parsed_state st = tft_parse_state_text(sample);
    assert(st.valid);
    assert(st.stage_major == 2 && st.stage_minor == 3);
    assert(st.level == 4 && st.xp_cur == 4 && st.xp_max == 10);
    assert(st.gold == 8 && st.hp == 91 && st.streak == 2);
    assert(st.top4_hp == 92 && st.bot4_hp == 89);
    assert(st.board_units == 4);
    assert(st.two_star_units == 2);
    assert(st.item_count == 3);

    // 2. Predictor online learning + persistence
    tft_predictor_state pred;
    tft_predictor_init(&pred);
    tft_predictor_set_rank(&pred, "Bronze I", 75);

    double rp = tft_predictor_eval_round(&pred, &st);
    assert(rp > 0.0 && rp < 1.0);
    tft_predictor_record_round(&pred, &st, true);
    assert(pred.round_total == 1);

    tft_predictor_record_match(&pred, &st, 6, -13);
    assert(pred.lp == 62);
    assert(pred.match_count == 1);
    assert(pred.model_version == 2);
    assert(pred.recent_count == 1 && pred.recent[0].placement == 6 && pred.recent[0].lp_delta == -13);

    const char *tmp_path = "tft_test_state.json";
    assert(tft_predictor_save(&pred, tmp_path));
    tft_predictor_state loaded;
    assert(tft_predictor_load(&loaded, tmp_path));
    assert(std::string(loaded.rank_name) == "Bronze I");
    assert(loaded.lp == 62);
    assert(loaded.recent_count == 1 && loaded.recent[0].placement == 6);
    std::remove(tmp_path);

    // 3. Compact JSON decision & HUD formatting
    const char *json = "{\"action\":\"save\",\"in\":[\"Lucian\",\"Taric\"],\"carry\":\"Nasus\","
                       "\"items\":{\"Nasus\":[\"Red Buff\",\"Jeweled Gauntlet\"]},\"front\":[\"Nasus\",\"Gnar\"]}";
    char compact[512];
    tft_format_compact_decision_line(&st, json, compact, sizeof(compact));
    assert(std::string(compact).find("2-3 Qwen: save") != std::string::npos);
    assert(std::string(compact).find("carry Nasus") != std::string::npos);

    char hud[2048];
    tft_format_hud_text(&loaded, &st, 9.5, "Máu 91 ổn so với mốc 92.", compact, hud, sizeof(hud));
    assert(std::string(hud).find("Bronze I 62 LP -13") != std::string::npos);
    assert(std::string(hud).find("Model #2:") != std::string::npos);
    assert(std::string(hud).find("Nhịp: L4 vs top4 L4.5") != std::string::npos);

    // 4. Hook bridge provider & prompt builder
    tft_hook_register_provider(dummy_provider, nullptr);
    assert(tft_hook_has_provider());
    assert(tft_hook_refresh_from_provider());
    uint64_t seq = 0;
    tft_live_snapshot snap;
    assert(tft_hook_poll_snapshot(&snap, &seq));
    assert(seq == 1);
    assert(!tft_hook_poll_snapshot(&snap, &seq));

    char prompt[2048];
    tft_hook_build_prompt(&snap, prompt, sizeof(prompt));
    assert(std::string(prompt).find("Vòng 2-3. Level 4") != std::string::npos);
    assert(std::string(prompt).find("Trên sàn: Nasus") != std::string::npos);

    // 5. Real-time comp advisor (save vs slow-roll vs emergency all-in + shop hits)
    int qiyana_idx = tft_comp_find_by_id("renegade_qiyana");
    const tft_comp_preset *qiyana = tft_comp_get(qiyana_idx);
    assert(qiyana->style == TFT_ROLL_STYLE_FAST_8);

    // Slow-roll comp at L6 with 58g -> should advise SLOW ROLL excess 8g
    const tft_comp_preset *kayle = tft_comp_get(tft_comp_find_by_id("pentakill_kayle_olaf"));
    tft_parsed_state l6_rich = tft_parse_state_text("Vòng 3-5. Level 6, vàng 58, máu 82.\nShop: Kayle 1v, Braum 3v, Mordekaiser 3v.");
    tft_econ_advice adv_slow = tft_advise_economy(kayle, &l6_rich, "Shop: Kayle 1v, Braum 3v, Mordekaiser 3v.");
    assert(adv_slow.action == TFT_ECON_ROLL_SLOW);
    assert(adv_slow.roll_budget == 8);
    assert(std::string(adv_slow.shop_hits).find("Kayle") != std::string::npos);
    assert(std::string(adv_slow.shop_hits).find("Mordekaiser") != std::string::npos);

    // Slow-roll comp at L5 with 36g -> should advise SAVE
    tft_parsed_state l5_save = tft_parse_state_text("Vòng 3-1. Level 5, vàng 36, máu 86.");
    tft_econ_advice adv_save = tft_advise_economy(kayle, &l5_save, "");
    assert(adv_save.action == TFT_ECON_SAVE);

    // Low HP emergency -> ALL-IN ROLL
    tft_parsed_state low_hp = tft_parse_state_text("Vòng 4-5. Level 7, vàng 32, máu 24.");
    tft_econ_advice adv_allin = tft_advise_economy(qiyana, &low_hp, "");
    assert(adv_allin.action == TFT_ECON_ROLL_ALLIN);
    assert(adv_allin.is_urgent);

    // Prompt injection
    char injected[4096];
    tft_comp_inject_into_prompt(kayle, "Vòng 3-2. Level 6, vàng 50, máu 80.", injected, sizeof(injected));
    assert(std::string(injected).find("Đội meta: Pentakill Kayle Olaf") != std::string::npos);

    std::printf("All TFTCoach predictor, comp advisor & hook tests passed.\n");
    return 0;
}
