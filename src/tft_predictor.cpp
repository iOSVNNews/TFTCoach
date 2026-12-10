#include "tft_predictor.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sstream>
#include <string>
#include <vector>

namespace {

std::string to_lower_ascii(const std::string &in) {
    std::string out = in;
    for (char &c : out) {
        c = (char)std::tolower((unsigned char)c);
    }
    return out;
}

double clamp_d(double v, double lo, double hi) {
    return std::max(lo, std::min(hi, v));
}

double sigmoid(double z) {
    z = clamp_d(z, -20.0, 20.0);
    return 1.0 / (1.0 + std::exp(-z));
}

double log_loss(double p, bool label) {
    p = clamp_d(p, 1e-6, 1.0 - 1e-6);
    return label ? -std::log(p) : -std::log(1.0 - p);
}

void default_stage_pace(int stage_major, int stage_minor, float *top4_lvl, int *top4_hp, int *bot4_hp) {
    if (stage_major <= 0) stage_major = 2;
    if (stage_minor <= 0) stage_minor = 1;
    int r = (stage_major - 1) * 6 + stage_minor; // 2-1 => 7, 2-3 => 9, 3-2 => 14, 4-3 => 21

    double lvl = 4.0;
    if (r <= 6) lvl = 3.0;
    else if (r <= 10) lvl = 4.0 + 0.25 * (r - 7); // 2-3 => 4.5
    else if (r <= 15) lvl = 5.5 + 0.35 * (r - 11);
    else if (r <= 21) lvl = 7.0 + 0.20 * (r - 16);
    else lvl = std::min(9.5, 8.0 + 0.15 * (r - 22));

    int t4h = 100;
    int b4h = 98;
    if (r <= 6) {
        t4h = 98;
        b4h = 95;
    } else if (r == 9) {
        t4h = 92;
        b4h = 89;
    } else {
        t4h = std::max(18, 98 - (r - 6) * 3);
        b4h = std::max(8, t4h - std::max(3, (r - 6) / 2));
    }

    if (top4_lvl) *top4_lvl = (float)lvl;
    if (top4_hp) *top4_hp = t4h;
    if (bot4_hp) *bot4_hp = b4h;
}

bool parse_int_after(const std::string &low, const std::vector<std::string> &keys, int *out, size_t start_pos = 0) {
    for (const auto &k : keys) {
        size_t pos = low.find(k, start_pos);
        if (pos == std::string::npos) continue;
        pos += k.size();
        while (pos < low.size() && (low[pos] == ' ' || low[pos] == ':' || low[pos] == '=')) pos++;
        if (pos < low.size() && (std::isdigit((unsigned char)low[pos]) || low[pos] == '-' || low[pos] == '+')) {
            char *endp = nullptr;
            long val = std::strtol(low.c_str() + pos, &endp, 10);
            if (endp != low.c_str() + pos) {
                *out = (int)val;
                return true;
            }
        }
    }
    return false;
}

bool parse_float_after(const std::string &low, const std::vector<std::string> &keys, float *out, size_t start_pos = 0) {
    for (const auto &k : keys) {
        size_t pos = low.find(k, start_pos);
        if (pos == std::string::npos) continue;
        pos += k.size();
        while (pos < low.size() && (low[pos] == ' ' || low[pos] == ':' || low[pos] == '=')) pos++;
        if (pos < low.size() && (std::isdigit((unsigned char)low[pos]) || low[pos] == '-' || low[pos] == '.')) {
            char *endp = nullptr;
            float val = std::strtof(low.c_str() + pos, &endp);
            if (endp != low.c_str() + pos) {
                *out = val;
                return true;
            }
        }
    }
    return false;
}

void build_round_features(const tft_parsed_state *st, double f[6]) {
    float t4l = st->top4_level > 0.1f ? st->top4_level : 4.5f;
    int t4h = st->top4_hp > 0 ? st->top4_hp : 92;
    f[0] = clamp_d((st->level - t4l) / 2.0, -1.5, 1.5);
    f[1] = clamp_d((st->hp - t4h) / 30.0, -1.5, 1.5);
    f[2] = clamp_d(st->streak / 5.0, -1.0, 1.0);
    f[3] = clamp_d((st->two_star_units + 2.0 * st->three_star_units) / 5.0, 0.0, 2.0);
    f[4] = clamp_d(st->item_count / 6.0, 0.0, 2.0);
    f[5] = clamp_d(st->gold / 50.0, 0.0, 1.5);
}

void build_top4_features(const tft_parsed_state *st, double f[5]) {
    float t4l = st->top4_level > 0.1f ? st->top4_level : 4.5f;
    int t4h = st->top4_hp > 0 ? st->top4_hp : 92;
    f[0] = clamp_d((st->hp - t4h) / 35.0, -2.0, 2.0);
    f[1] = clamp_d((st->level - t4l) / 2.0, -1.5, 1.5);
    f[2] = clamp_d(st->gold / 50.0, 0.0, 1.5);
    f[3] = clamp_d(st->streak / 5.0, -1.0, 1.0);
    f[4] = clamp_d((st->two_star_units + 2.0 * st->three_star_units + 0.5 * st->item_count) / 8.0, 0.0, 2.0);
}

// Minimal JSON string unescape/escape & extraction helpers (no external JSON dependency).
std::string json_escape(const char *s) {
    std::string out;
    if (!s) return out;
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
        if (*p == '\"') out += "\\\"";
        else if (*p == '\\') out += "\\\\";
        else if (*p == '\n') out += "\\n";
        else if (*p == '\r') out += "\\r";
        else if (*p == '\t') out += "\\t";
        else if (*p >= 0x20) out.push_back((char)*p);
    }
    return out;
}

size_t skip_ws(const std::string &s, size_t i) {
    while (i < s.size() && std::isspace((unsigned char)s[i])) i++;
    return i;
}

bool read_json_string(const std::string &s, size_t &i, std::string &out) {
    i = skip_ws(s, i);
    if (i >= s.size() || s[i] != '\"') return false;
    i++;
    out.clear();
    while (i < s.size()) {
        char c = s[i++];
        if (c == '\"') return true;
        if (c == '\\' && i < s.size()) {
            char e = s[i++];
            if (e == 'n') out.push_back('\n');
            else if (e == 'r') out.push_back('\r');
            else if (e == 't') out.push_back('\t');
            else out.push_back(e);
        } else {
            out.push_back(c);
        }
    }
    return false;
}

std::string find_json_raw_value(const std::string &json, const std::string &key) {
    std::string pat = "\"" + key + "\"";
    size_t pos = 0;
    while ((pos = json.find(pat, pos)) != std::string::npos) {
        size_t p = skip_ws(json, pos + pat.size());
        if (p < json.size() && json[p] == ':') {
            p = skip_ws(json, p + 1);
            if (p >= json.size()) return "";
            if (json[p] == '\"') {
                std::string val;
                size_t k = p;
                if (read_json_string(json, k, val)) return "\"" + val + "\"";
            } else if (json[p] == '[' || json[p] == '{') {
                char open = json[p], close = (open == '[') ? ']' : '}';
                int depth = 0;
                bool in_str = false;
                for (size_t k = p; k < json.size(); ++k) {
                    if (json[k] == '\"' && (k == p || json[k - 1] != '\\')) in_str = !in_str;
                    if (!in_str) {
                        if (json[k] == open) depth++;
                        else if (json[k] == close) {
                            depth--;
                            if (depth == 0) return json.substr(p, k - p + 1);
                        }
                    }
                }
            } else {
                size_t k = p;
                while (k < json.size() && json[k] != ',' && json[k] != '}' && json[k] != ']' && !std::isspace((unsigned char)json[k])) k++;
                return json.substr(p, k - p);
            }
        }
        pos += pat.size();
    }
    return "";
}

std::string unquote(const std::string &raw) {
    if (raw.size() >= 2 && raw.front() == '\"' && raw.back() == '\"') {
        return raw.substr(1, raw.size() - 2);
    }
    return raw;
}

std::vector<std::string> parse_json_str_array(const std::string &raw) {
    std::vector<std::string> res;
    if (raw.empty() || raw.front() != '[') return res;
    size_t i = 1;
    while (i < raw.size()) {
        i = skip_ws(raw, i);
        if (i >= raw.size() || raw[i] == ']') break;
        if (raw[i] == '\"') {
            std::string item;
            if (read_json_string(raw, i, item) && !item.empty()) res.push_back(item);
        } else {
            size_t j = i;
            while (j < raw.size() && raw[j] != ',' && raw[j] != ']') j++;
            std::string tok = raw.substr(i, j - i);
            while (!tok.empty() && std::isspace((unsigned char)tok.back())) tok.pop_back();
            if (!tok.empty() && tok != "null") res.push_back(tok);
            i = j;
        }
        i = skip_ws(raw, i);
        if (i < raw.size() && raw[i] == ',') i++;
    }
    return res;
}

std::string join_vec(const std::vector<std::string> &v, const char *sep = ", ") {
    std::string out;
    for (size_t i = 0; i < v.size(); ++i) {
        if (i > 0) out += sep;
        out += v[i];
    }
    return out;
}

} // namespace

extern "C" void tft_predictor_init(tft_predictor_state *s) {
    if (!s) return;
    std::memset(s, 0, sizeof(*s));
    std::snprintf(s->rank_name, sizeof(s->rank_name), "%s", "Bronze I");
    s->lp = 0;
    s->model_version = 1;
    s->is_learning = true;
    s->train_loss = 0.693;
    s->eval_loss = 0.693;

    // Prior weights: positive HP/level/star-power/items correlate with higher win/top4 prob.
    s->top4_weights[0] = 0.0;
    s->top4_weights[1] = 0.70; // hp vs pace
    s->top4_weights[2] = 0.55; // level vs pace
    s->top4_weights[3] = 0.35; // gold
    s->top4_weights[4] = 0.25; // streak
    s->top4_weights[5] = 0.45; // board strength

    s->round_weights[0] = 0.0;
    s->round_weights[1] = 0.50; // level vs pace
    s->round_weights[2] = 0.25; // hp vs pace
    s->round_weights[3] = 0.35; // streak
    s->round_weights[4] = 0.55; // stars
    s->round_weights[5] = 0.45; // items
    s->round_weights[6] = -0.10; // unspent gold slight penalty vs tempo
}

extern "C" tft_parsed_state tft_parse_state_text(const char *text) {
    tft_parsed_state st;
    std::memset(&st, 0, sizeof(st));
    st.stage_major = 2;
    st.stage_minor = 1;
    st.level = 4;
    st.hp = 100;
    if (!text || !*text) return st;

    std::string src(text);
    std::string low = to_lower_ascii(src);

    // Stage: look for "vòng X-Y" or standalone "X-Y" where X in 1..8, Y in 1..7.
    bool found_stage = false;
    for (size_t i = 0; i + 2 < low.size(); ++i) {
        if (low[i] >= '1' && low[i] <= '8' && low[i + 1] == '-' && low[i + 2] >= '1' && low[i + 2] <= '7') {
            bool left_ok = (i == 0 || !std::isdigit((unsigned char)low[i - 1]));
            bool right_ok = (i + 3 >= low.size() || !std::isdigit((unsigned char)low[i + 3]));
            if (left_ok && right_ok) {
                st.stage_major = low[i] - '0';
                st.stage_minor = low[i + 2] - '0';
                found_stage = true;
                break;
            }
        }
    }

    bool found_lvl = parse_int_after(low, {"level", "lv", "cấp", "cap"}, &st.level);
    size_t xp_pos = low.find("xp");
    if (xp_pos != std::string::npos) {
        int cur = 0, mx = 0;
        if (parse_int_after(low, {"xp"}, &cur, xp_pos)) {
            size_t slash = low.find('/', xp_pos);
            if (slash != std::string::npos && slash - xp_pos < 16) {
                mx = (int)std::strtol(low.c_str() + slash + 1, nullptr, 10);
            }
            st.xp_cur = cur;
            st.xp_max = mx;
        }
    }

    bool found_gold = parse_int_after(low, {"vàng", "vang", "gold"}, &st.gold);
    bool found_hp = parse_int_after(low, {"máu", "mau", "hp"}, &st.hp);

    // Streak: "Chuỗi: thắng 3" / "thua 1"
    size_t streak_pos = low.find("chuỗi");
    if (streak_pos == std::string::npos) streak_pos = low.find("chuoi");
    if (streak_pos != std::string::npos) {
        size_t line_end = low.find('\n', streak_pos);
        std::string sub = low.substr(streak_pos, line_end == std::string::npos ? 64 : line_end - streak_pos);
        int val = 0;
        if (parse_int_after(sub, {"thắng", "thang", "win"}, &val)) st.streak = std::abs(val);
        else if (parse_int_after(sub, {"thua", "lose", "loss"}, &val)) st.streak = -std::abs(val);
    }

    // Lobby pace defaults, then override if explicitly stated in text.
    default_stage_pace(st.stage_major, st.stage_minor, &st.top4_level, &st.top4_hp, &st.bot4_hp);
    size_t pace_pos = low.find("top 4");
    if (pace_pos == std::string::npos) pace_pos = low.find("top4");
    if (pace_pos != std::string::npos) {
        float t4l = st.top4_level;
        int t4h = st.top4_hp;
        if (parse_float_after(low, {"level", "lv"}, &t4l, pace_pos)) st.top4_level = t4l;
        if (parse_int_after(low, {"máu", "mau", "hp"}, &t4h, pace_pos)) st.top4_hp = t4h;
    }
    size_t bot_pos = low.find("bot 4");
    if (bot_pos == std::string::npos) bot_pos = low.find("bot4");
    if (bot_pos != std::string::npos) {
        int b4h = st.bot4_hp;
        if (parse_int_after(low, {"máu", "mau", "hp"}, &b4h, bot_pos)) st.bot4_hp = b4h;
        else parse_int_after(low, {"bot 4", "bot4"}, &b4h, bot_pos);
        st.bot4_hp = b4h;
    }

    // Count board units, stars, and items from "Trên sàn:" line.
    size_t board_pos = low.find("trên sàn");
    if (board_pos == std::string::npos) board_pos = low.find("tren san");
    if (board_pos != std::string::npos) {
        size_t colon = src.find(':', board_pos);
        size_t nl = src.find('\n', board_pos);
        if (colon != std::string::npos && (nl == std::string::npos || colon < nl)) {
            std::string board = src.substr(colon + 1, nl == std::string::npos ? std::string::npos : nl - colon - 1);
            int brackets = 0;
            int comma_top = 0;
            bool has_char = false;
            for (char c : board) {
                if (c == '[') brackets++;
                else if (c == ']' && brackets > 0) brackets--;
                else if (c == ',' && brackets == 0) comma_top++;
                if (!std::isspace((unsigned char)c) && c != '.') has_char = true;
            }
            if (has_char) st.board_units = comma_top + 1;

            // Count 2★ / 2* and 3★ / 3*
            for (size_t i = 0; i + 1 < board.size(); ++i) {
                bool is_star = (board[i + 1] == '*') ||
                               (i + 3 < board.size() && (unsigned char)board[i + 1] == 0xE2 &&
                                (unsigned char)board[i + 2] == 0x98 && (unsigned char)board[i + 3] == 0x85);
                if (is_star && board[i] == '2') st.two_star_units++;
                if (is_star && board[i] == '3') st.three_star_units++;
            }

            // Count items inside [...]
            size_t p = 0;
            while ((p = board.find('[', p)) != std::string::npos) {
                size_t q = board.find(']', p + 1);
                if (q == std::string::npos) break;
                std::string inside = board.substr(p + 1, q - p - 1);
                if (!inside.empty()) {
                    st.item_count += 1 + (int)std::count(inside.begin(), inside.end(), ',');
                }
                p = q + 1;
            }
        }
    }

    st.valid = found_stage || found_lvl || found_gold || found_hp;
    return st;
}

static double eval_round_const(const tft_predictor_state *s, const tft_parsed_state *st, double out_f[6]) {
    double f_local[6];
    double *f = out_f ? out_f : f_local;
    build_round_features(st, f);
    double z = s->round_weights[0];
    for (int i = 0; i < 6; ++i) {
        z += s->round_weights[i + 1] * f[i];
    }
    return sigmoid(z);
}

extern "C" double tft_predictor_eval_round(tft_predictor_state *s, const tft_parsed_state *st) {
    if (!s || !st) return 0.5;
    double p = eval_round_const(s, st, s->last_round_features);
    s->last_round_prob = p;
    s->has_last_round_prob = true;
    return p;
}

extern "C" double tft_predictor_eval_top4(const tft_predictor_state *s, const tft_parsed_state *st) {
    if (!s || !st) return 0.5;
    double f[5];
    build_top4_features(st, f);
    double z = s->top4_weights[0];
    for (int i = 0; i < 5; ++i) {
        z += s->top4_weights[i + 1] * f[i];
    }
    return sigmoid(z);
}

extern "C" void tft_predictor_record_round(tft_predictor_state *s, const tft_parsed_state *st, bool won) {
    if (!s) return;
    double p = st ? tft_predictor_eval_round(s, st) : (s->has_last_round_prob ? s->last_round_prob : 0.5);
    double y = won ? 1.0 : 0.0;

    if ((p >= 0.5 && won) || (p < 0.5 && !won)) {
        s->round_correct++;
    }
    s->round_total++;

    // Online SGD step
    const double lr = 0.08;
    const double l2 = 0.001;
    double grad = (p - y);
    s->round_weights[0] -= lr * grad;
    for (int i = 0; i < 6; ++i) {
        s->round_weights[i + 1] -= lr * (grad * s->last_round_features[i] + l2 * s->round_weights[i + 1]);
    }
    if (st) tft_predictor_eval_round(s, st);
}

extern "C" void tft_predictor_record_match(tft_predictor_state *s, const tft_parsed_state *last_st, int placement, int lp_delta) {
    if (!s) return;
    if (placement < 1) placement = 1;
    if (placement > 8) placement = 8;
    bool top4 = (placement <= 4);

    tft_parsed_state fallback;
    if (!last_st || !last_st->valid) {
        std::memset(&fallback, 0, sizeof(fallback));
        fallback.stage_major = 5;
        fallback.stage_minor = 1;
        fallback.level = top4 ? 8 : 7;
        fallback.hp = top4 ? 35 : 0;
        fallback.top4_level = 8.0f;
        fallback.top4_hp = 30;
        fallback.valid = true;
        last_st = &fallback;
    }

    double f[5];
    build_top4_features(last_st, f);
    double z_before = s->top4_weights[0];
    for (int i = 0; i < 5; ++i) z_before += s->top4_weights[i + 1] * f[i];
    double p_before = sigmoid(z_before);
    double pre_loss = log_loss(p_before, top4);

    if ((p_before >= 0.5 && top4) || (p_before < 0.5 && !top4)) {
        s->top4_correct++;
    }
    s->match_count++;
    s->model_version++;

    // Online SGD update
    const double lr = 0.10;
    const double l2 = 0.002;
    double y = top4 ? 1.0 : 0.0;
    double grad = (p_before - y);
    s->top4_weights[0] -= lr * grad;
    for (int i = 0; i < 5; ++i) {
        s->top4_weights[i + 1] -= lr * (grad * f[i] + l2 * s->top4_weights[i + 1]);
    }

    double z_after = s->top4_weights[0];
    for (int i = 0; i < 5; ++i) z_after += s->top4_weights[i + 1] * f[i];
    double post_loss = log_loss(sigmoid(z_after), top4);

    if (s->match_count == 1) {
        s->train_loss = post_loss;
        s->eval_loss = pre_loss;
    } else {
        double alpha = s->match_count < 8 ? (1.0 / s->match_count) : 0.15;
        s->train_loss = (1.0 - alpha) * s->train_loss + alpha * post_loss;
        s->eval_loss = (1.0 - alpha) * s->eval_loss + alpha * pre_loss;
    }

    // Update LP & recent list (most recent at index 0)
    s->lp = std::max(0, s->lp + lp_delta);
    s->last_lp_delta = lp_delta;
    s->has_last_delta = true;
    int move = std::min(s->recent_count, TFT_MAX_RECENT_MATCHES - 1);
    for (int i = move; i > 0; --i) {
        s->recent[i] = s->recent[i - 1];
    }
    s->recent[0].placement = placement;
    s->recent[0].lp_delta = lp_delta;
    if (s->recent_count < TFT_MAX_RECENT_MATCHES) s->recent_count++;
}

extern "C" void tft_predictor_set_rank(tft_predictor_state *s, const char *rank_name, int lp) {
    if (!s) return;
    if (rank_name && *rank_name) {
        std::snprintf(s->rank_name, sizeof(s->rank_name), "%s", rank_name);
    }
    s->lp = std::max(0, lp);
}

extern "C" bool tft_predictor_save(const tft_predictor_state *s, const char *path) {
    if (!s || !path) return false;
    FILE *f = std::fopen(path, "wb");
    if (!f) return false;

    std::ostringstream oss;
    oss << "{\n";
    oss << "  \"rank_name\": \"" << json_escape(s->rank_name) << "\",\n";
    oss << "  \"lp\": " << s->lp << ",\n";
    oss << "  \"last_lp_delta\": " << s->last_lp_delta << ",\n";
    oss << "  \"has_last_delta\": " << (s->has_last_delta ? "true" : "false") << ",\n";
    oss << "  \"model_version\": " << s->model_version << ",\n";
    oss << "  \"match_count\": " << s->match_count << ",\n";
    oss << "  \"top4_correct\": " << s->top4_correct << ",\n";
    oss << "  \"train_loss\": " << s->train_loss << ",\n";
    oss << "  \"eval_loss\": " << s->eval_loss << ",\n";
    oss << "  \"round_total\": " << s->round_total << ",\n";
    oss << "  \"round_correct\": " << s->round_correct << ",\n";
    oss << "  \"top4_weights\": [";
    for (int i = 0; i < 6; ++i) oss << (i ? ", " : "") << s->top4_weights[i];
    oss << "],\n";
    oss << "  \"round_weights\": [";
    for (int i = 0; i < 7; ++i) oss << (i ? ", " : "") << s->round_weights[i];
    oss << "],\n";
    oss << "  \"recent\": [";
    for (int i = 0; i < s->recent_count; ++i) {
        oss << (i ? ", " : "") << "{\"p\": " << s->recent[i].placement << ", \"d\": " << s->recent[i].lp_delta << "}";
    }
    oss << "]\n}\n";

    std::string data = oss.str();
    size_t w = std::fwrite(data.data(), 1, data.size(), f);
    std::fclose(f);
    return w == data.size();
}

extern "C" bool tft_predictor_load(tft_predictor_state *s, const char *path) {
    if (!s || !path) return false;
    tft_predictor_init(s);
    FILE *f = std::fopen(path, "rb");
    if (!f) return false;
    std::string json;
    char buf[4096];
    size_t n;
    while ((n = std::fread(buf, 1, sizeof(buf), f)) > 0) json.append(buf, n);
    std::fclose(f);
    if (json.empty()) return false;

    auto read_i = [&](const char *k, int *dst) {
        std::string r = find_json_raw_value(json, k);
        if (!r.empty()) *dst = (int)std::strtol(r.c_str(), nullptr, 10);
    };
    auto read_d = [&](const char *k, double *dst) {
        std::string r = find_json_raw_value(json, k);
        if (!r.empty()) *dst = std::strtod(r.c_str(), nullptr);
    };

    std::string rn = unquote(find_json_raw_value(json, "rank_name"));
    if (!rn.empty()) std::snprintf(s->rank_name, sizeof(s->rank_name), "%s", rn.c_str());

    read_i("lp", &s->lp);
    read_i("last_lp_delta", &s->last_lp_delta);
    std::string hld = find_json_raw_value(json, "has_last_delta");
    if (!hld.empty()) s->has_last_delta = (hld == "true");
    read_i("model_version", &s->model_version);
    read_i("match_count", &s->match_count);
    read_i("top4_correct", &s->top4_correct);
    read_d("train_loss", &s->train_loss);
    read_d("eval_loss", &s->eval_loss);
    read_i("round_total", &s->round_total);
    read_i("round_correct", &s->round_correct);

    auto read_arr = [&](const char *k, double *dst, int cap) {
        std::string raw = find_json_raw_value(json, k);
        auto items = parse_json_str_array(raw);
        for (int i = 0; i < (int)items.size() && i < cap; ++i) {
            dst[i] = std::strtod(items[i].c_str(), nullptr);
        }
    };
    read_arr("top4_weights", s->top4_weights, 6);
    read_arr("round_weights", s->round_weights, 7);

    std::string rec = find_json_raw_value(json, "recent");
    if (!rec.empty() && rec.front() == '[') {
        size_t pos = 0;
        while (s->recent_count < TFT_MAX_RECENT_MATCHES) {
            size_t obj_start = rec.find('{', pos);
            if (obj_start == std::string::npos) break;
            size_t obj_end = rec.find('}', obj_start);
            if (obj_end == std::string::npos) break;
            std::string obj = rec.substr(obj_start, obj_end - obj_start + 1);
            std::string pv = find_json_raw_value(obj, "p");
            std::string dv = find_json_raw_value(obj, "d");
            if (!pv.empty()) {
                s->recent[s->recent_count].placement = (int)std::strtol(pv.c_str(), nullptr, 10);
                s->recent[s->recent_count].lp_delta = (int)std::strtol(dv.c_str(), nullptr, 10);
                s->recent_count++;
            }
            pos = obj_end + 1;
        }
    }
    return true;
}

extern "C" void tft_format_compact_decision_line(const tft_parsed_state *st,
                                                 const char *json_str,
                                                 char *out,
                                                 size_t out_len) {
    if (!out || out_len == 0) return;
    out[0] = '\0';
    if (!json_str || !*json_str) return;

    std::string js(json_str);
    std::string stage = (st && st->valid)
                            ? (std::to_string(st->stage_major) + "-" + std::to_string(st->stage_minor))
                            : "";

    std::vector<std::string> parts;
    std::string action = unquote(find_json_raw_value(js, "action"));
    std::string pick = unquote(find_json_raw_value(js, "pick"));
    std::string holder = unquote(find_json_raw_value(js, "holder"));

    std::string head = stage.empty() ? "Qwen:" : (stage + " Qwen:");
    if (!action.empty()) head += " " + action;
    else if (!pick.empty()) head += " lõi #" + pick;
    else if (!holder.empty()) head += " đưa đồ cho " + holder;
    parts.push_back(head);

    auto in_arr = parse_json_str_array(find_json_raw_value(js, "in"));
    auto buy_arr = parse_json_str_array(find_json_raw_value(js, "buy"));
    if (!in_arr.empty()) parts.push_back("vào " + join_vec(in_arr));
    else if (!buy_arr.empty()) parts.push_back("mua " + join_vec(buy_arr));

    auto sell_arr = parse_json_str_array(find_json_raw_value(js, "sell"));
    if (!sell_arr.empty()) parts.push_back("bán " + join_vec(sell_arr));

    std::string carry = unquote(find_json_raw_value(js, "carry"));
    if (!carry.empty() && carry != "null") parts.push_back("carry " + carry);

    std::string items_obj = find_json_raw_value(js, "items");
    if (!items_obj.empty() && items_obj.front() == '{') {
        size_t i = 1;
        while (i < items_obj.size()) {
            i = skip_ws(items_obj, i);
            if (i >= items_obj.size() || items_obj[i] == '}') break;
            std::string unit;
            if (!read_json_string(items_obj, i, unit)) break;
            i = skip_ws(items_obj, i);
            if (i < items_obj.size() && items_obj[i] == ':') i++;
            i = skip_ws(items_obj, i);
            if (i < items_obj.size() && items_obj[i] == '[') {
                size_t end_b = items_obj.find(']', i);
                if (end_b == std::string::npos) break;
                auto list = parse_json_str_array(items_obj.substr(i, end_b - i + 1));
                if (!unit.empty() && !list.empty()) {
                    parts.push_back(unit + ": " + join_vec(list));
                }
                i = end_b + 1;
            } else {
                std::string single;
                if (read_json_string(items_obj, i, single) && !unit.empty() && !single.empty()) {
                    parts.push_back(unit + ": " + single);
                }
            }
            i = skip_ws(items_obj, i);
            if (i < items_obj.size() && items_obj[i] == ',') i++;
        }
    }

    auto front_arr = parse_json_str_array(find_json_raw_value(js, "front"));
    if (!front_arr.empty()) parts.push_back("trước: " + join_vec(front_arr));

    std::string line = join_vec(parts, " · ");
    std::snprintf(out, out_len, "%s", line.c_str());
}

extern "C" void tft_format_hud_text(const tft_predictor_state *s,
                                    const tft_parsed_state *st,
                                    double llm_seconds,
                                    const char *llm_think,
                                    const char *llm_action_line,
                                    char *out,
                                    size_t out_len) {
    tft_format_hud_text_full(s, st, llm_seconds, nullptr, nullptr, llm_think, llm_action_line, out, out_len);
}

extern "C" void tft_format_hud_text_full(const tft_predictor_state *s,
                                         const tft_parsed_state *st,
                                         double llm_seconds,
                                         const char *econ_alert_line,
                                         const char *shop_hits,
                                         const char *llm_think,
                                         const char *llm_action_line,
                                         char *out,
                                         size_t out_len) {
    if (!out || out_len == 0) return;
    out[0] = '\0';
    if (!s) return;

    std::ostringstream oss;
    // Line 1: Rank + LP
    oss << s->rank_name << " " << s->lp << " LP";
    if (s->has_last_delta) {
        if (s->last_lp_delta > 0) oss << " +" << s->last_lp_delta;
        else if (s->last_lp_delta < 0) oss << " " << s->last_lp_delta;
        else oss << " ±0";
    }
    oss << "\n";

    // Line 2: Recent placements
    if (s->recent_count > 0) {
        for (int i = 0; i < s->recent_count; ++i) {
            if (i > 0) oss << " · ";
            oss << "#" << s->recent[i].placement << " ";
            int d = s->recent[i].lp_delta;
            if (d > 0) oss << "+" << d;
            else if (d < 0) oss << d;
            else oss << "±0";
        }
        oss << "\n";
    }

    // Line 3: Model stats
    int top4_pct = s->match_count > 0 ? (int)std::lround(100.0 * s->top4_correct / s->match_count) : 0;
    oss << "Model #" << s->model_version << ": " << s->match_count << " trận · top4 đúng " << top4_pct
        << "% · loss " << [&]() {
               char b[64];
               std::snprintf(b, sizeof(b), "%.3f/%.3f", s->train_loss, s->eval_loss);
               return std::string(b);
           }()
        << (s->is_learning ? " · đang học" : "") << "\n";

    // Line 4: Real-time Economy Alert (Save / Roll / Level)
    if (econ_alert_line && *econ_alert_line) {
        oss << econ_alert_line << "\n";
    }
    if (shop_hits && *shop_hits) {
        oss << "🎯 Shop có: " << shop_hits << "\n";
    }

    // Line 5: Local LLM speed
    oss << "LLM local: Qwen3-0.6B TFT";
    if (llm_seconds > 0.0) {
        char b[32];
        std::snprintf(b, sizeof(b), " · %.1fs/quyết định", llm_seconds);
        oss << b;
    }
    oss << "\n";

    // Line 5: Qwen think (condensed to single line, max ~240 bytes)
    if (llm_think && *llm_think) {
        std::string th(llm_think);
        for (char &c : th) {
            if (c == '\n' || c == '\r' || c == '\t') c = ' ';
        }
        if (th.size() > 260) {
            size_t cut = 256;
            while (cut > 0 && ((unsigned char)th[cut] & 0xC0) == 0x80) cut--;
            th.resize(cut);
            th += "…";
        }
        oss << "Qwen nghĩ: " << th << "\n";
    }

    // Line 6: Compact decision line
    if (llm_action_line && *llm_action_line) {
        oss << llm_action_line << "\n";
    }

    // Line 7 & 8: Round win probability & Lobby pace
    if (st && st->valid) {
        double rp = s->has_last_round_prob ? s->last_round_prob : eval_round_const(s, st, nullptr);
        int pct = (int)std::lround(rp * 100.0);
        oss << st->stage_major << "-" << st->stage_minor << ": thắng vòng ~" << pct << "% (đoán đúng "
            << s->round_correct << "/" << s->round_total << ")\n";

        char pace[160];
        std::snprintf(pace, sizeof(pace), "Nhịp: L%d vs top4 L%.1f · máu %d vs top4 %d / bot4 %d",
                      st->level, st->top4_level, st->hp, st->top4_hp, st->bot4_hp);
        oss << pace;
    }

    std::string final_str = oss.str();
    std::snprintf(out, out_len, "%s", final_str.c_str());
}
