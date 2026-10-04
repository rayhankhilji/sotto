// Engine smoke test: transcribe a 16 kHz mono WAV and run one LLM turn, printing latency.
#include "sotto_engine.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

static float *read_wav(const char *path, int *n) {
    FILE *f = fopen(path, "rb"); if (!f) return NULL;
    fseek(f, 0, SEEK_END); long size = ftell(f); fseek(f, 44, SEEK_SET);
    int count = (int)((size - 44) / 2);
    short *pcm = malloc(count * 2); fread(pcm, 2, count, f); fclose(f);
    float *out = malloc(count * sizeof(float));
    for (int i = 0; i < count; i++) out[i] = pcm[i] / 32768.0f;
    free(pcm); *n = count; return out;
}

static bool print_piece(const char *p, void *u) { (void)u; fputs(p, stdout); fflush(stdout); return true; }

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: smoke <whisper.bin> <llm.gguf> <audio.wav>\n"); return 1; }
    int threads = (int)sysconf(_SC_NPROCESSORS_ONLN); if (threads > 8) threads = 8;
    int n; float *pcm = read_wav(argv[3], &n);
    if (!pcm) { fprintf(stderr, "cannot read wav\n"); return 1; }

    double t = now();
    sotto_stt *stt = sotto_stt_load(argv[1], false);
    printf("stt load: %.2fs\n", now() - t);
    t = now();
    char *text = sotto_stt_transcribe(stt, pcm, n, "en", NULL, threads, NULL, NULL);
    printf("stt: %.2fs for %.1fs audio → \"%s\"\n", now() - t, n / 16000.0, text ? text : "(null)");

    t = now();
    sotto_llm *llm = sotto_llm_load(argv[2], 2048, 0, threads);
    printf("llm load: %.2fs\n", now() - t);
    t = now();
    char *reply = sotto_llm_chat(llm, "Rewrite the user's dictated text so it reads as a polished message. Output only the rewritten text.",
                                 text, 128, 0.0f, print_piece, NULL);
    printf("\nllm: %.2fs\n", now() - t);

    sotto_string_free(text); sotto_string_free(reply);
    sotto_stt_free(stt); sotto_llm_free(llm); free(pcm);
    return reply ? 0 : 2;
}
