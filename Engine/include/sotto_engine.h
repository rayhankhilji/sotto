// SottoEngine — minimal C API over whisper.cpp (speech-to-text) and llama.cpp (text LLM).
// Every function is synchronous and thread-confined to its handle; callers serialize access
// (the Swift side wraps each handle in an actor). Returned strings are heap-allocated and must
// be released with sotto_string_free.
#ifndef SOTTO_ENGINE_H
#define SOTTO_ENGINE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct sotto_stt sotto_stt;
typedef struct sotto_llm sotto_llm;

/// Return true from a cancel callback to abort the current operation.
typedef bool (*sotto_cancel_cb)(void *user_data);
/// Called with each UTF-8 text piece as the LLM produces it. Return false to stop early.
typedef bool (*sotto_token_cb)(const char *piece, void *user_data);

void sotto_engine_init(void);
void sotto_string_free(char *s);

// MARK: Speech-to-text

sotto_stt *sotto_stt_load(const char *model_path, bool use_gpu);
void       sotto_stt_free(sotto_stt *stt);

/// Transcribes 16 kHz mono float PCM. `language` is an ISO code or "auto"; `prompt` biases
/// vocabulary (dictionary words) and may be NULL. Returns NULL on failure or cancellation.
char *sotto_stt_transcribe(sotto_stt *stt,
                           const float *samples, int32_t n_samples,
                           const char *language, const char *prompt,
                           int32_t n_threads,
                           sotto_cancel_cb cancel, void *user_data);

// MARK: LLM

sotto_llm *sotto_llm_load(const char *model_path, int32_t n_ctx, int32_t n_gpu_layers, int32_t n_threads);
void       sotto_llm_free(sotto_llm *llm);

/// Runs one chat turn (system + user) with the model's own chat template, from a fresh context.
/// Thinking blocks (<think>…</think>) are suppressed. Returns the full reply, or NULL on failure.
char *sotto_llm_chat(sotto_llm *llm,
                     const char *system_prompt, const char *user_prompt,
                     int32_t max_tokens, float temperature,
                     sotto_token_cb on_token, void *user_data);

/// Multi-turn variant: `roles[i]` is "system" | "user" | "assistant". Lets callers pass few-shot
/// examples as real turns, which small models follow far better than examples inside a system prompt.
char *sotto_llm_chat_messages(sotto_llm *llm,
                              const char *const *roles, const char *const *contents, int32_t n_messages,
                              int32_t max_tokens, float temperature,
                              sotto_token_cb on_token, void *user_data);

#ifdef __cplusplus
}
#endif

#endif
