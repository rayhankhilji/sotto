// Polish harness using few-shot examples as real chat turns.
#include "sotto_engine.h"
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static char *slurp(const char *p) { FILE *f = fopen(p, "rb"); fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f);
  char *b = malloc(n + 1); fread(b, 1, n, f); b[n] = 0; fclose(f); return b; }
int main(int argc, char **argv) {
  sotto_llm *llm = sotto_llm_load(argv[1], 4096, 0, 8);
  char *sys = slurp(argv[2]);
  for (int i = 3; i < argc; i++) {
    const char *roles[] = {"system", "user", "assistant", "user", "assistant", "user", "assistant", "user"};
    const char *contents[] = {sys,
      "um so let's meet on tuesday at two no wait three and uh bring the the deck", "Let's meet on Tuesday at 3 and bring the deck.",
      "things I need milk eggs and bread oh and coffee", "Things I need:\n- Milk\n- Eggs\n- Bread\n- Coffee",
      "what's the best way to learn swift", "What's the best way to learn Swift?",
      argv[i]};
    double t = now();
    char *out = sotto_llm_chat_messages(llm, roles, contents, 8, 200, 0.1f, NULL, NULL);
    printf("IN : %s\nOUT: %s\n(%.2fs)\n\n", argv[i], out ? out : "(null)", now() - t);
    sotto_string_free(out);
  }
  return 0;
}
