#include "tft_hook_bridge.h"

#include <cstdio>
#include <cstring>
#include <mutex>
#include <sstream>

namespace {
std::mutex g_mu;
tft_live_snapshot g_latest = {};
uint64_t g_seq = 0;
tft_hook_provider_fn g_provider = nullptr;
void *g_provider_user = nullptr;
} // namespace

extern "C" void tft_hook_register_provider(tft_hook_provider_fn fn, void *user) {
    std::lock_guard<std::mutex> lk(g_mu);
    g_provider = fn;
    g_provider_user = user;
}

extern "C" bool tft_hook_has_provider(void) {
    std::lock_guard<std::mutex> lk(g_mu);
    return g_provider != nullptr;
}

extern "C" void tft_hook_push_snapshot(const tft_live_snapshot *snap) {
    if (!snap) return;
    std::lock_guard<std::mutex> lk(g_mu);
    g_latest = *snap;
    g_seq++;
    g_latest.seq = g_seq;
}

extern "C" bool tft_hook_refresh_from_provider(void) {
    tft_hook_provider_fn fn = nullptr;
    void *user = nullptr;
    {
        std::lock_guard<std::mutex> lk(g_mu);
        fn = g_provider;
        user = g_provider_user;
    }
    if (!fn) return false;

    tft_live_snapshot tmp;
    std::memset(&tmp, 0, sizeof(tmp));
    if (!fn(&tmp, user)) return false;

    tft_hook_push_snapshot(&tmp);
    return true;
}

extern "C" bool tft_hook_poll_snapshot(tft_live_snapshot *out, uint64_t *last_seq) {
    if (!out) return false;
    std::lock_guard<std::mutex> lk(g_mu);
    uint64_t prev = last_seq ? *last_seq : 0;
    if (g_seq == 0 || g_seq <= prev) return false;
    *out = g_latest;
    if (last_seq) *last_seq = g_seq;
    return true;
}

extern "C" void tft_hook_build_prompt(const tft_live_snapshot *snap, char *out, size_t out_len) {
    if (!out || out_len == 0) return;
    out[0] = '\0';
    if (!snap) return;

    std::ostringstream oss;
    oss << "Kế hoạch vòng chuẩn bị: tiết kiệm/lên cấp/roll, mua tướng nào trong shop, bán tướng nào ở hàng chờ, "
           "tướng nào vào sân (in), tướng nào ra hàng chờ (out), ai là carry, ghép đồ gì cho ai (items), "
           "ai đứng hàng trước (front). Nghĩ ngắn rồi trả JSON "
           "{\"action\": \"save|level|roll\", \"buy\": [], \"sell\": [], \"in\": [], \"out\": [], \"carry\": \"\", \"items\": {}, \"front\": []}.\n";

    oss << "Vòng " << snap->stage_major << "-" << snap->stage_minor
        << ". Level " << snap->level
        << " (XP " << snap->xp_cur << "/" << snap->xp_max << ")"
        << ", vàng " << snap->gold
        << ", máu " << snap->hp;
    if (snap->max_units > 0) oss << ", ra sân tối đa " << snap->max_units;
    oss << ".";
    if (snap->streak > 0) oss << " Chuỗi: thắng " << snap->streak << ".";
    else if (snap->streak < 0) oss << " Chuỗi: thua " << (-snap->streak) << ".";
    if (snap->top4_level > 0.0f || snap->top4_hp > 0) {
        char buf[96];
        std::snprintf(buf, sizeof(buf), " Mốc top 4: level %.1f, máu %d.",
                      snap->top4_level > 0.0f ? snap->top4_level : (float)snap->level,
                      snap->top4_hp);
        oss << buf;
    }
    oss << "\n";

    if (snap->comp_text[0]) oss << "Đội meta: " << snap->comp_text << ".\n";
    if (snap->board_text[0]) oss << "Trên sàn: " << snap->board_text << ".\n";
    if (snap->bench_text[0]) oss << "Hàng chờ: " << snap->bench_text << ".\n";
    if (snap->items_text[0]) oss << "Đồ chờ: " << snap->items_text << ".\n";
    if (snap->shop_text[0]) oss << "Shop: " << snap->shop_text << ".\n";
    if (snap->traits_text[0]) oss << "Tộc/hệ: " << snap->traits_text << ".";

    std::string s = oss.str();
    std::snprintf(out, out_len, "%s", s.c_str());
}
