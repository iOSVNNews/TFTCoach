#include "tft_comp_advisor.h"

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <sstream>
#include <string>
#include <vector>

namespace {

bool g_en = false;
#define TR(vi, en) (g_en ? (en) : (vi))

const tft_comp_preset kPresets[] = {
    {
        "auto",
        "Tự theo bài trong khung nhập",
        "",
        "",
        "Tự động theo text",
        TFT_ROLL_STYLE_AUTO,
        7, 4, 1, 50
    },
    {
        "renegade_qiyana",
        "Renegade Qiyana",
        "Qiyana",
        "Ekko, Evelynn, Gragas, Graves, K'Sante, Kennen, Qiyana",
        "Fast 8 · Roll 4-2 / 4-5",
        TFT_ROLL_STYLE_FAST_8,
        8, 4, 2, 30
    },
    {
        "pentakill_kayle_olaf",
        "Pentakill Kayle Olaf",
        "Kayle / Olaf",
        "Gnar, Karthus, Kayle, Locke, Mordekaiser, Olaf",
        "Slow Roll L5-L6 (>50v)",
        TFT_ROLL_STYLE_SLOW_L6,
        6, 3, 2, 50
    },
    {
        "kda_ahri",
        "K/DA Ahri Pháp Sư",
        "Ahri",
        "Ahri, Ekko, Kennen, Lillia, Neeko, Seraphine, Sona",
        "Fast 8 · Roll tìm Ahri",
        TFT_ROLL_STYLE_FAST_8,
        8, 4, 2, 30
    },
    {
        "jazz_bard_mf",
        "Jazz Bard / Miss Fortune",
        "Bard / Miss Fortune",
        "Bard, Ekko, Kai'Sa, Kennen, Lucian, Miss Fortune, Neeko",
        "Slow Roll L7 (>50v)",
        TFT_ROLL_STYLE_SLOW_L7,
        7, 4, 1, 50
    },
    {
        "nasus_bruiser",
        "Nasus Đấu Sĩ / True Damage",
        "Nasus",
        "Gnar, Kayn, Lucian, Nasus, Qiyana, Taric",
        "Giữ nhịp L6 -> Roll L7/L8",
        TFT_ROLL_STYLE_TEMPO_FLEX,
        7, 3, 5, 30
    }
};

std::string to_lower_ascii(const std::string &in) {
    std::string out = in;
    for (char &c : out) c = (char)std::tolower((unsigned char)c);
    return out;
}

std::vector<std::string> split_csv(const char *csv) {
    std::vector<std::string> res;
    if (!csv || !*csv) return res;
    std::string s(csv);
    size_t start = 0;
    while (start < s.size()) {
        size_t comma = s.find(',', start);
        std::string tok = (comma == std::string::npos) ? s.substr(start) : s.substr(start, comma - start);
        size_t l = 0;
        while (l < tok.size() && std::isspace((unsigned char)tok[l])) l++;
        size_t r = tok.size();
        while (r > l && (std::isspace((unsigned char)tok[r - 1]) || tok[r - 1] == '.')) r--;
        if (r > l) res.push_back(tok.substr(l, r - l));
        if (comma == std::string::npos) break;
        start = comma + 1;
    }
    return res;
}

std::string extract_line_after(const std::string &text, const std::vector<std::string> &prefixes) {
    std::string low = to_lower_ascii(text);
    for (const auto &p : prefixes) {
        size_t pos = low.find(p);
        if (pos == std::string::npos) continue;
        size_t colon = text.find(':', pos);
        size_t nl = text.find('\n', pos);
        if (colon != std::string::npos && (nl == std::string::npos || colon < nl)) {
            size_t end = (nl == std::string::npos) ? text.size() : nl;
            return text.substr(colon + 1, end - colon - 1);
        }
    }
    return "";
}

bool word_match_ci(const std::string &haystack_low, const std::string &needle) {
    if (needle.empty()) return false;
    std::string nl = to_lower_ascii(needle);
    size_t pos = 0;
    while ((pos = haystack_low.find(nl, pos)) != std::string::npos) {
        bool left_ok = (pos == 0 || !std::isalnum((unsigned char)haystack_low[pos - 1]));
        size_t end = pos + nl.size();
        bool right_ok = (end >= haystack_low.size() || !std::isalnum((unsigned char)haystack_low[end]));
        if (left_ok && right_ok) return true;
        pos = end;
    }
    return false;
}

int stage_to_num(int major, int minor) {
    return major * 10 + minor;
}

int expected_tempo_level(int stage_major, int stage_minor) {
    int s = stage_to_num(stage_major, stage_minor);
    if (s <= 21) return 4;
    if (s <= 25) return 5;
    if (s <= 32) return 6;
    if (s <= 41) return 7;
    if (s <= 45) return 8;
    return 8;
}

} // namespace

extern "C" void tft_set_language_en(bool english) { g_en = english; }

extern "C" int tft_comp_count(void) {
    return (int)(sizeof(kPresets) / sizeof(kPresets[0]));
}

extern "C" const tft_comp_preset *tft_comp_get(int index) {
    int n = tft_comp_count();
    if (index < 0 || index >= n) return &kPresets[0];
    return &kPresets[index];
}

extern "C" int tft_comp_find_by_id(const char *id) {
    if (!id || !*id) return 0;
    int n = tft_comp_count();
    for (int i = 0; i < n; ++i) {
        if (std::strcmp(kPresets[i].id, id) == 0) return i;
    }
    return 0;
}

extern "C" tft_econ_advice tft_advise_economy(const tft_comp_preset *comp,
                                              const tft_parsed_state *st,
                                              const char *raw_prompt_text) {
    tft_econ_advice adv;
    std::memset(&adv, 0, sizeof(adv));
    if (!comp) comp = &kPresets[0];

    std::string comp_name = comp->name;
    std::vector<std::string> core_units = split_csv(comp->units_csv);

    // If auto mode, attempt to extract comp name & units from "Đội meta:" in raw text.
    std::string raw = raw_prompt_text ? raw_prompt_text : "";
    if (comp->style == TFT_ROLL_STYLE_AUTO && !raw.empty()) {
        std::string meta_line = extract_line_after(raw, {"đội meta", "doi meta", "đội hình đang theo", "doi hinh dang theo"});
        if (!meta_line.empty()) {
            size_t l = meta_line.find('(');
            size_t r = meta_line.find(')', l == std::string::npos ? 0 : l);
            std::string title = (l != std::string::npos) ? meta_line.substr(0, l) : meta_line;
            while (!title.empty() && std::isspace((unsigned char)title.front())) title.erase(title.begin());
            while (!title.empty() && (std::isspace((unsigned char)title.back()) || title.back() == '.')) title.pop_back();
            if (!title.empty()) comp_name = title;
            if (l != std::string::npos && r != std::string::npos && r > l + 1) {
                core_units = split_csv(meta_line.substr(l + 1, r - l - 1).c_str());
            }
        }
    }
    std::snprintf(adv.comp_name, sizeof(adv.comp_name), "%s", comp_name.c_str());

    // Scan shop line for units matching the chosen comp.
    if (!raw.empty() && !core_units.empty()) {
        std::string shop_line = extract_line_after(raw, {"shop"});
        std::string shop_low = to_lower_ascii(shop_line);
        std::vector<std::string> hits;
        for (const auto &u : core_units) {
            if (word_match_ci(shop_low, u)) hits.push_back(u);
        }
        if (!hits.empty()) {
            std::ostringstream oss;
            for (size_t i = 0; i < hits.size(); ++i) {
                if (i > 0) oss << ", ";
                oss << hits[i];
            }
            std::snprintf(adv.shop_hits, sizeof(adv.shop_hits), "%s", oss.str().c_str());
        }
    }

    if (!st || !st->valid) {
        adv.action = TFT_ECON_SAVE;
        std::snprintf(adv.alert_line, sizeof(adv.alert_line), TR("Đội mẫu: %s (%s) · Chờ số liệu ván", "Comp: %s (%s) · Waiting for game data"),
                      adv.comp_name, comp->style_label);
        std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                      TR("Nhập/cập nhật vòng, cấp, vàng, máu để nhận cảnh báo giữ vàng hoặc roll real-time.", "Enter round, level, gold and HP to get real-time save / roll alerts."));
        return adv;
    }

    int gold = std::max(0, st->gold);
    adv.interest = std::min(5, gold / 10);
    int s_now = stage_to_num(st->stage_major, st->stage_minor);
    int s_roll = stage_to_num(comp->roll_stage_major, comp->roll_stage_minor);
    int tempo_lvl = expected_tempo_level(st->stage_major, st->stage_minor);

    // 1. Emergency low HP check -> all-in roll to stabilize board.
    bool danger_hp = (st->hp <= 28) || (st->stage_major >= 4 && st->hp <= 36 && st->two_star_units < 2);
    if (danger_hp && gold >= 12) {
        adv.action = TFT_ECON_ROLL_ALLIN;
        adv.is_urgent = true;
        adv.gold_floor = 0;
        adv.roll_budget = gold;
        std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                      TR("⚠️ ROLL KHẨN CẤP (%dv · HP %d) · Đẩy vàng giữ máu [%s]", "⚠️ EMERGENCY ROLL (%dg · HP %d) · Spend gold to save HP [%s]"),
                      gold, st->hp, adv.comp_name);
        std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                      TR("Máu thấp (%d HP so với mốc top4 %d). Không nên tích 50v nữa — roll tìm nâng cấp %s ngay.", "Low HP (%d vs top-4 mark %d). Stop saving to 50g — roll for upgrades to %s now."),
                      st->hp, st->top4_hp, comp->carry[0] ? comp->carry : TR("khung đội hình", "your board"));
        return adv;
    }

    // 2. Slow-roll comp logic (L5 / L6 / L7): save to 50g until target level, then roll excess > 50g.
    if (comp->style == TFT_ROLL_STYLE_SLOW_L5 ||
        comp->style == TFT_ROLL_STYLE_SLOW_L6 ||
        comp->style == TFT_ROLL_STYLE_SLOW_L7) {
        if (st->level < comp->target_level) {
            // Level if we have strong gold above 50 or behind lobby tempo and stage >= roll stage.
            if ((gold >= 54) || (s_now >= s_roll && gold >= 34 && st->level < tempo_lvl)) {
                adv.action = TFT_ECON_LEVEL;
                adv.is_urgent = true;
                adv.gold_floor = 30;
                adv.roll_budget = 0;
                std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                              TR("⬆️ LÊN CẤP L%d→L%d (%dv) · Hướng mốc Slow Roll %s", "⬆️ LEVEL UP L%d→L%d (%dg) · Heading to slow-roll level for %s"),
                              st->level, st->level + 1, gold, adv.comp_name);
                std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                              TR("Đội %s cần L%d để tỉ lệ ra tướng chuẩn đẹp. Mua XP giữ trên 30-50v.", "%s wants L%d for the best shop odds. Buy XP but stay above 30-50g."),
                              adv.comp_name, comp->target_level);
                return adv;
            }
            adv.action = TFT_ECON_SAVE;
            adv.gold_floor = 50;
            adv.roll_budget = 0;
            std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                          TR("💰 GIỮ VÀNG (%dv · lãi +%d) · Tích 50v cho %s", "💰 SAVE GOLD (%dg · +%d interest) · Build to 50g for %s"),
                          gold, adv.interest, adv.comp_name);
            std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                          TR("Chưa tới L%d và vàng %d < 50. Không roll, giữ tiền lấy lãi tối đa (+5/vòng).", "Not L%d yet and gold %d < 50. Don't roll, keep max interest (+5/round)."),
                          comp->target_level, gold);
            return adv;
        }

        // At or above target level: roll excess above 50g!
        if (gold >= 52) {
            adv.action = TFT_ECON_ROLL_SLOW;
            adv.is_urgent = true;
            adv.gold_floor = 50;
            adv.roll_budget = gold - 50;
            std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                          TR("🔥 SLOW ROLL (Dư %dv trên mốc 50v) · L%d tìm %s", "🔥 SLOW ROLL (%dg above 50) · L%d looking for %s"),
                          adv.roll_budget, st->level, comp->carry[0] ? comp->carry : adv.comp_name);
            std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                          TR("Đã đạt L%d. Chỉ dùng %dv dư để roll, luôn giữ sàn 50v lấy lãi +5.", "At L%d. Only roll the %dg above 50, keep 50g for +5 interest."),
                          st->level, adv.roll_budget);
            return adv;
        }

        adv.action = TFT_ECON_SAVE;
        adv.gold_floor = 50;
        adv.roll_budget = 0;
        std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                      TR("💰 GIỮ VÀNG (%dv · lãi +%d) · Chờ vượt 50v mới Slow Roll", "💰 SAVE GOLD (%dg · +%d interest) · Slow roll only above 50g"),
                      gold, adv.interest);
        std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                      TR("Đang ở L%d nhưng vàng (%dv) chưa vượt 50v. Giữ vàng qua vòng này để giữ lãi.", "At L%d but gold (%dg) is not above 50. Hold gold this round to keep interest."),
                      st->level, gold);
        return adv;
    }

    // 3. Fast 8 / Tempo Flex / Auto comp logic
    int target_lvl = comp->target_level; // typically 8 for Fast 8, 7 for Tempo/Auto
    bool is_roll_window = (s_now >= s_roll) && (st->level >= target_lvl - 1);

    // Check if behind lobby level pace and can afford leveling without breaking floor.
    if (st->level < target_lvl && (st->level < tempo_lvl || (gold >= 50 && s_now >= 32))) {
        int floor_keep = (s_now >= 42) ? 30 : 40;
        if (gold >= floor_keep + 4) {
            adv.action = TFT_ECON_LEVEL;
            adv.is_urgent = (st->level < tempo_lvl);
            adv.gold_floor = floor_keep;
            adv.roll_budget = 0;
            std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                          TR("⬆️ LÊN CẤP L%d→L%d (%dv · sàn %dv) · Đuổi nhịp [%s]", "⬆️ LEVEL UP L%d→L%d (%dg · floor %dg) · Catch up tempo [%s]"),
                          st->level, st->level + 1, gold, floor_keep, adv.comp_name);
            std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                          TR("Nhịp lobby top4 L%.1f. Mua XP giữ lại tối thiểu %dv để không gãy kinh tế.", "Top-4 lobby pace L%.1f. Buy XP but keep at least %dg so economy holds."),
                          st->top4_level, floor_keep);
            return adv;
        }
    }

    // At roll stage (e.g. 4-2 / 4-5) with sufficient gold -> roll down to floor (30g or 20g).
    if (is_roll_window && gold >= comp->min_gold_floor + 8) {
        adv.action = TFT_ECON_ROLL_SLOW;
        adv.is_urgent = true;
        adv.gold_floor = comp->min_gold_floor;
        adv.roll_budget = gold - comp->min_gold_floor;
        std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                      TR("🔥 ROLL KHUNG (Dùng %dv · giữ sàn %dv) · Tìm %s", "🔥 ROLL DOWN (spend %dg · keep %dg) · Find %s"),
                      adv.roll_budget, adv.gold_floor, comp->carry[0] ? comp->carry : adv.comp_name);
        std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                      TR("Đúng vòng roll (%d-%d, L%d). Roll %dv để chốt carry/tướng 2★ rồi dừng ở mốc %dv.", "Roll window (%d-%d, L%d). Roll %dg to hit carry/2★ units, stop at %dg."),
                      st->stage_major, st->stage_minor, st->level, adv.roll_budget, adv.gold_floor);
        return adv;
    }

    // Default: Save gold to build economy & interest.
    adv.action = TFT_ECON_SAVE;
    adv.gold_floor = (gold < 50) ? ((gold / 10 + 1) * 10) : 50;
    if (adv.gold_floor > 50) adv.gold_floor = 50;
    adv.roll_budget = 0;
    std::snprintf(adv.alert_line, sizeof(adv.alert_line),
                  TR("💰 GIỮ VÀNG (%dv · lãi +%d) · Tích lên %dv [%s]", "💰 SAVE GOLD (%dg · +%d interest) · Build to %dg [%s]"),
                  gold, adv.interest, adv.gold_floor, adv.comp_name);
    std::snprintf(adv.detail_reason, sizeof(adv.detail_reason),
                  TR("Máu %d ổn (mốc top4 %d). Giữ vàng lấy lãi, đợi mốc %d-%d / L%d mới roll %s.", "HP %d is fine (top-4 mark %d). Save for interest, wait for %d-%d / L%d before rolling %s."),
                  st->hp, st->top4_hp, comp->roll_stage_major, comp->roll_stage_minor,
                  comp->target_level, adv.comp_name);
    return adv;
}

extern "C" void tft_comp_inject_into_prompt(const tft_comp_preset *comp,
                                            const char *prompt_in,
                                            char *prompt_out,
                                            size_t out_len) {
    if (!prompt_out || out_len == 0) return;
    prompt_out[0] = '\0';
    if (!prompt_in) return;
    if (!comp || comp->style == TFT_ROLL_STYLE_AUTO || !comp->units_csv[0]) {
        std::snprintf(prompt_out, out_len, "%s", prompt_in);
        return;
    }

    std::string src(prompt_in);
    std::string low = to_lower_ascii(src);
    std::string replacement = std::string("Đội meta: ") + comp->name + " (" + comp->units_csv + ").";

    const char *keys[] = {"đội meta:", "doi meta:", "đội hình đang theo:", "doi hinh dang theo:"};
    size_t found = std::string::npos;
    for (const char *k : keys) {
        size_t p = low.find(k);
        if (p != std::string::npos) {
            found = p;
            break;
        }
    }

    if (found != std::string::npos) {
        size_t nl = src.find('\n', found);
        std::string out = src.substr(0, found) + replacement;
        if (nl != std::string::npos) out += src.substr(nl);
        std::snprintf(prompt_out, out_len, "%s", out.c_str());
    } else {
        std::string out = replacement + "\n" + src;
        std::snprintf(prompt_out, out_len, "%s", out.c_str());
    }
}
