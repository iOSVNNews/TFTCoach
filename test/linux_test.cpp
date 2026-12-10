#include "tft_engine.h"
#include <cstdio>
#include <string>

static bool on_piece(const char *s, void *u) {
    fputs(s, stdout);
    fflush(stdout);
    ((std::string *)u)->append(s);
    return true;
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s model.gguf system.txt user.txt\n", argv[0]); return 1; }
    auto rd = [](const char *p) { std::string s; FILE *f = fopen(p, "rb"); char b[4096]; size_t n; while ((n = fread(b, 1, sizeof b, f)) > 0) s.append(b, n); fclose(f); return s; };
    char err[256] = {0};
    tft_engine *e = tft_engine_load(argv[1], 0, 2048, err, sizeof err);
    if (!e) { fprintf(stderr, "load failed: %s\n", err); return 1; }
    std::string out; double tps = 0;
    int n = tft_engine_generate(e, rd(argv[2]).c_str(), rd(argv[3]).c_str(), 400, 0.0f, on_piece, &out, &tps, err, sizeof err);
    fprintf(stderr, "\n[%d tokens, %.1f tok/s] %s\n", n, tps, err);
    tft_engine_free(e);
    return 0;
}
