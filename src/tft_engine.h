#pragma once
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct tft_engine tft_engine;

// Called for each new piece of valid UTF-8 text. Return false to stop generating.
typedef bool (*tft_piece_cb)(const char *utf8, void *user);

// Load a GGUF model. Returns NULL on failure and writes a message to err.
tft_engine *tft_engine_load(const char *path, int n_gpu_layers, int n_ctx, char *err, size_t err_len);

// Run one chat turn (system + user). Returns number of generated tokens, or -1 on error.
// tok_per_sec receives the generation speed (may be NULL).
int tft_engine_generate(tft_engine *e, const char *system_prompt, const char *user_prompt,
                        int max_tokens, float temperature,
                        tft_piece_cb cb, void *user, double *tok_per_sec, char *err, size_t err_len);

// Đổi số luồng CPU (khi chạy nền dùng ít luồng cho game mượt).
void tft_engine_set_threads(tft_engine *e, int n);

void tft_engine_free(tft_engine *e);

#ifdef __cplusplus
}
#endif
