// Polish-quality harness: runs the rewrite prompt over sample transcripts with a local GGUF.
#include "sotto_engine.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static char *slurp(const char *p) { FILE *f = fopen(p, "rb"); fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f);
  char *b = malloc(n + 1); fread(b, 1, n, f); b[n] = 0; fclose(f); return b; }
int main(int argc, char **argv) {
  sotto_llm *llm = sotto_llm_load(argv[1], 4096, 0, 8);
  char *sys = slurp(argv[2]);
  for (int i = 3; i < argc; i++) {
    char user[2048]; snprintf(user, sizeof user, "Transcript:\n%s\n\nOutput:", argv[i]);
    double t = now();
    char *out = sotto_llm_chat(llm, sys, user, 200, 0.1f, NULL, NULL);
    printf("IN : %s\nOUT: %s\n(%.2fs)\n\n", argv[i], out ? out : "(null)", now() - t);
    sotto_string_free(out);
  }
  return 0;
}
