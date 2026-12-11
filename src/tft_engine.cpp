#include "tft_engine.h"
#include "llama.h"

#include <chrono>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

struct tft_engine {
    llama_model *model = nullptr;
    llama_context *ctx = nullptr;
    const llama_vocab *vocab = nullptr;
    int n_ctx = 2048;
};

static void quiet_log(enum ggml_log_level level, const char *text, void *) {
#ifdef TFT_VERBOSE
    fputs(text, stderr);
#else
    if (level == GGML_LOG_LEVEL_ERROR) fputs(text, stderr);
#endif
}

static void set_err(char *err, size_t len, const char *msg) {
    if (err && len) {
        snprintf(err, len, "%s", msg);
    }
}

// Length of the longest prefix of s that is complete UTF-8.
static size_t valid_utf8_prefix(const std::string &s) {
    size_t i = 0, n = s.size(), last_ok = 0;
    while (i < n) {
        unsigned char c = (unsigned char)s[i];
        size_t len = c < 0x80 ? 1 : (c >> 5) == 0x6 ? 2 : (c >> 4) == 0xE ? 3 : (c >> 3) == 0x1E ? 4 : 1;
        if (i + len > n) break;
        i += len;
        last_ok = i;
    }
    return last_ok;
}

extern "C" tft_engine *tft_engine_load(const char *path, int n_gpu_layers, int n_ctx, char *err, size_t err_len) {
    static std::once_flag once;
    std::call_once(once, [] {
        llama_log_set(quiet_log, nullptr);
        llama_backend_init();
    });

    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = n_gpu_layers;
    llama_model *model = llama_model_load_from_file(path, mp);
    if (!model) {
        set_err(err, err_len, "Không nạp được file model (GGUF).");
        return nullptr;
    }

    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = n_ctx > 0 ? n_ctx : 2048;
    cp.n_batch = cp.n_ctx;
    cp.n_ubatch = 512;
    cp.n_threads = 4;
    cp.n_threads_batch = 4;
    llama_context *ctx = llama_init_from_model(model, cp);
    if (!ctx) {
        llama_model_free(model);
        set_err(err, err_len, "Không tạo được context cho model.");
        return nullptr;
    }

    auto *e = new tft_engine();
    e->model = model;
    e->ctx = ctx;
    e->vocab = llama_model_get_vocab(model);
    e->n_ctx = (int)llama_n_ctx(ctx);
    return e;
}

extern "C" void tft_engine_set_threads(tft_engine *e, int n) {
    if (e && e->ctx && n > 0) llama_set_n_threads(e->ctx, n, n);
}

extern "C" int tft_engine_generate(tft_engine *e, const char *system_prompt, const char *user_prompt,
                                   int max_tokens, float temperature,
                                   tft_piece_cb cb, void *user, double *tok_per_sec, char *err, size_t err_len) {
    if (!e) {
        set_err(err, err_len, "Model chưa được nạp.");
        return -1;
    }

    // Mẫu hội thoại: model của người dùng (Llama, Gemma, Mistral, Phi…) dùng mẫu gắn sẵn trong file GGUF;
    // model TFT-Qwen (ChatML) và model không rõ mẫu thì dùng ChatML như lúc huấn luyện.
    std::string prompt;
    const char *tmpl = llama_model_chat_template(e->model, nullptr);
    if (tmpl && !strstr(tmpl, "<|im_start|>")) {
        llama_chat_message msgs[2] = {{"system", system_prompt ? system_prompt : ""}, {"user", user_prompt ? user_prompt : ""}};
        std::vector<char> buf(8192 + (system_prompt ? strlen(system_prompt) : 0) + (user_prompt ? strlen(user_prompt) : 0));
        int len = llama_chat_apply_template(tmpl, msgs, 2, true, buf.data(), (int32_t)buf.size());
        if (len > (int)buf.size()) { buf.resize(len + 1); len = llama_chat_apply_template(tmpl, msgs, 2, true, buf.data(), (int32_t)buf.size()); }
        if (len > 0) prompt.assign(buf.data(), len);
    }
    if (prompt.empty()) {
        prompt += "<|im_start|>system\n";
        prompt += system_prompt ? system_prompt : "";
        prompt += "<|im_end|>\n<|im_start|>user\n";
        prompt += user_prompt ? user_prompt : "";
        prompt += "<|im_end|>\n<|im_start|>assistant\n";
    }

    std::vector<llama_token> tokens(prompt.size() + 16);
    int n = llama_tokenize(e->vocab, prompt.c_str(), (int32_t)prompt.size(), tokens.data(), (int32_t)tokens.size(), false, true);
    if (n < 0) {
        tokens.resize(-n);
        n = llama_tokenize(e->vocab, prompt.c_str(), (int32_t)prompt.size(), tokens.data(), (int32_t)tokens.size(), false, true);
    }
    if (n <= 0) {
        set_err(err, err_len, "Không tách được token cho câu hỏi.");
        return -1;
    }
    tokens.resize(n);
    if (n + max_tokens > e->n_ctx) {
        max_tokens = e->n_ctx - n;
        if (max_tokens < 16) {
            set_err(err, err_len, "Nội dung quá dài, hãy rút gọn bớt.");
            return -1;
        }
    }

    llama_memory_clear(llama_get_memory(e->ctx), true);

    if (llama_decode(e->ctx, llama_batch_get_one(tokens.data(), n)) != 0) {
        set_err(err, err_len, "Lỗi khi xử lý câu hỏi (decode).");
        return -1;
    }

    llama_sampler *smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    if (temperature <= 0.0f) {
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    } else {
        llama_sampler_chain_add(smpl, llama_sampler_init_top_k(20));
        llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.95f, 1));
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(temperature));
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));
    }

    auto t0 = std::chrono::steady_clock::now();
    std::string pending;
    int generated = 0;
    bool stopped = false;
    char buf[256];

    for (; generated < max_tokens; ) {
        llama_token tok = llama_sampler_sample(smpl, e->ctx, -1);
        if (llama_vocab_is_eog(e->vocab, tok)) break;
        generated++;

        int len = llama_token_to_piece(e->vocab, tok, buf, sizeof(buf), 0, false);
        if (len > 0) {
            pending.append(buf, len);
            size_t ok = valid_utf8_prefix(pending);
            if (ok > 0) {
                std::string out = pending.substr(0, ok);
                pending.erase(0, ok);
                if (cb && !cb(out.c_str(), user)) { stopped = true; break; }
            }
        }

        llama_token next = tok;
        if (llama_decode(e->ctx, llama_batch_get_one(&next, 1)) != 0) {
            llama_sampler_free(smpl);
            set_err(err, err_len, "Lỗi khi sinh chữ (decode).");
            return -1;
        }
    }
    if (!stopped && !pending.empty() && cb) cb(pending.c_str(), user);

    double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    if (tok_per_sec) *tok_per_sec = secs > 0 ? generated / secs : 0;
    llama_sampler_free(smpl);
    return generated;
}

extern "C" void tft_engine_free(tft_engine *e) {
    if (!e) return;
    if (e->ctx) llama_free(e->ctx);
    if (e->model) llama_model_free(e->model);
    delete e;
}
