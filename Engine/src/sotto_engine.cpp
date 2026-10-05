#include "sotto_engine.h"

#include "llama.h"
#include "whisper.h"

#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace {

char *dup_string(const std::string &s) {
    char *out = static_cast<char *>(std::malloc(s.size() + 1));
    if (!out) return nullptr;
    std::memcpy(out, s.data(), s.size());
    out[s.size()] = '\0';
    return out;
}

std::string trim(const std::string &s) {
    const char *ws = " \t\r\n";
    const auto b = s.find_first_not_of(ws);
    if (b == std::string::npos) return "";
    const auto e = s.find_last_not_of(ws);
    return s.substr(b, e - b + 1);
}

// Length of the longest prefix of `s` that ends on a complete UTF-8 code point.
size_t complete_utf8_prefix(const std::string &s) {
    size_t i = s.size();
    size_t back = 0;
    while (i > 0 && back < 4) {
        const unsigned char c = static_cast<unsigned char>(s[i - 1]);
        if ((c & 0xC0) != 0x80) {             // lead byte (or ASCII)
            size_t need = 1;
            if ((c & 0xE0) == 0xC0) need = 2;
            else if ((c & 0xF0) == 0xE0) need = 3;
            else if ((c & 0xF8) == 0xF0) need = 4;
            return (back + 1 >= need) ? s.size() : i - 1;
        }
        --i;
        ++back;
    }
    return s.size();
}

void quiet_log(ggml_log_level, const char *, void *) {}

} // namespace

extern "C" {

void sotto_engine_init(void) {
    static std::once_flag once;
    std::call_once(once, [] {
        llama_log_set(quiet_log, nullptr);
        whisper_log_set(quiet_log, nullptr);
        llama_backend_init();
    });
}

void sotto_string_free(char *s) { std::free(s); }

// MARK: - Speech-to-text

struct sotto_stt {
    whisper_context *ctx = nullptr;
};

sotto_stt *sotto_stt_load(const char *model_path, bool use_gpu) {
    sotto_engine_init();
    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = use_gpu;
    cparams.flash_attn = use_gpu;
    whisper_context *ctx = whisper_init_from_file_with_params(model_path, cparams);
    if (!ctx) return nullptr;
    auto *stt = new sotto_stt();
    stt->ctx = ctx;
    return stt;
}

void sotto_stt_free(sotto_stt *stt) {
    if (!stt) return;
    whisper_free(stt->ctx);
    delete stt;
}

struct cancel_box {
    sotto_cancel_cb cb;
    void *user_data;
};

static bool stt_abort_trampoline(void *data) {
    auto *box = static_cast<cancel_box *>(data);
    return box->cb && box->cb(box->user_data);
}

char *sotto_stt_transcribe(sotto_stt *stt,
                           const float *samples, int32_t n_samples,
                           const char *language, const char *prompt,
                           int32_t n_threads,
                           sotto_cancel_cb cancel, void *user_data) {
    if (!stt || !samples || n_samples <= 0) return nullptr;

    whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = n_threads > 0 ? n_threads : 4;
    p.language = (language && *language) ? language : "auto";
    p.translate = false;
    p.no_context = true;
    p.no_timestamps = true;
    p.single_segment = false;
    p.print_special = false;
    p.print_progress = false;
    p.print_realtime = false;
    p.print_timestamps = false;
    p.suppress_blank = true;
    p.initial_prompt = (prompt && *prompt) ? prompt : nullptr;

    cancel_box box{cancel, user_data};
    if (cancel) {
        p.abort_callback = stt_abort_trampoline;
        p.abort_callback_user_data = &box;
    }

    if (whisper_full(stt->ctx, p, samples, n_samples) != 0) return nullptr;
    if (cancel && cancel(user_data)) return nullptr;

    std::string text;
    const int n = whisper_full_n_segments(stt->ctx);
    for (int i = 0; i < n; ++i) {
        text += whisper_full_get_segment_text(stt->ctx, i);
    }
    return dup_string(trim(text));
}

// MARK: - LLM

struct sotto_llm {
    llama_model *model = nullptr;
    llama_context *ctx = nullptr;
    const llama_vocab *vocab = nullptr;
    std::string tmpl;
    bool thinking_template = false;
};

sotto_llm *sotto_llm_load(const char *model_path, int32_t n_ctx, int32_t n_gpu_layers, int32_t n_threads) {
    sotto_engine_init();
    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = n_gpu_layers;
    llama_model *model = llama_model_load_from_file(model_path, mparams);
    if (!model) return nullptr;

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = n_ctx > 0 ? n_ctx : 4096;
    cparams.n_batch = cparams.n_ctx;
    cparams.n_threads = n_threads > 0 ? n_threads : 4;
    cparams.n_threads_batch = cparams.n_threads;
    llama_context *ctx = llama_init_from_model(model, cparams);
    if (!ctx) {
        llama_model_free(model);
        return nullptr;
    }

    auto *llm = new sotto_llm();
    llm->model = model;
    llm->ctx = ctx;
    llm->vocab = llama_model_get_vocab(model);
    if (const char *t = llama_model_chat_template(model, nullptr)) llm->tmpl = t;
    llm->thinking_template = llm->tmpl.find("<think>") != std::string::npos;
    return llm;
}

void sotto_llm_free(sotto_llm *llm) {
    if (!llm) return;
    llama_free(llm->ctx);
    llama_model_free(llm->model);
    delete llm;
}

static std::string apply_template(sotto_llm *llm, const std::vector<llama_chat_message> &msgs) {
    const char *tmpl = llm->tmpl.empty() ? nullptr : llm->tmpl.c_str();
    std::vector<char> buf(4096);
    int32_t len = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(), true, buf.data(), (int32_t)buf.size());
    if (len < 0) {
        // Unknown template: fall back to ChatML, which most small instruct models understand.
        len = llama_chat_apply_template("chatml", msgs.data(), msgs.size(), true, buf.data(), (int32_t)buf.size());
        if (len < 0) return "";
        tmpl = "chatml";
    }
    if (len > (int32_t)buf.size()) {
        buf.resize(len);
        len = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(), true, buf.data(), (int32_t)buf.size());
    }
    std::string prompt(buf.data(), len);
    // Hybrid reasoning models (Qwen3): an empty think block switches thinking off.
    if (llm->thinking_template) prompt += "<think>\n\n</think>\n\n";
    return prompt;
}

static char *run_chat(sotto_llm *llm, const std::vector<llama_chat_message> &msgs,
                      int32_t max_tokens, float temperature,
                      sotto_token_cb on_token, void *user_data);

char *sotto_llm_chat(sotto_llm *llm,
                     const char *system_prompt, const char *user_prompt,
                     int32_t max_tokens, float temperature,
                     sotto_token_cb on_token, void *user_data) {
    if (!llm) return nullptr;
    std::vector<llama_chat_message> msgs;
    if (system_prompt && *system_prompt) msgs.push_back({"system", system_prompt});
    msgs.push_back({"user", user_prompt ? user_prompt : ""});
    return run_chat(llm, msgs, max_tokens, temperature, on_token, user_data);
}

char *sotto_llm_chat_messages(sotto_llm *llm,
                              const char *const *roles, const char *const *contents, int32_t n_messages,
                              int32_t max_tokens, float temperature,
                              sotto_token_cb on_token, void *user_data) {
    if (!llm || n_messages <= 0) return nullptr;
    std::vector<llama_chat_message> msgs;
    for (int32_t i = 0; i < n_messages; ++i) msgs.push_back({roles[i], contents[i] ? contents[i] : ""});
    return run_chat(llm, msgs, max_tokens, temperature, on_token, user_data);
}

static char *run_chat(sotto_llm *llm, const std::vector<llama_chat_message> &msgs,
                      int32_t max_tokens, float temperature,
                      sotto_token_cb on_token, void *user_data) {
    const std::string prompt = apply_template(llm, msgs);
    if (prompt.empty()) return nullptr;

    llama_memory_clear(llama_get_memory(llm->ctx), true);

    const int32_t n_prompt = -llama_tokenize(llm->vocab, prompt.c_str(), (int32_t)prompt.size(), nullptr, 0, true, true);
    std::vector<llama_token> tokens(n_prompt);
    if (llama_tokenize(llm->vocab, prompt.c_str(), (int32_t)prompt.size(), tokens.data(), n_prompt, true, true) < 0) {
        return nullptr;
    }
    const int32_t n_ctx = (int32_t)llama_n_ctx(llm->ctx);
    if (n_prompt + 8 >= n_ctx) return nullptr;
    if (max_tokens <= 0 || n_prompt + max_tokens > n_ctx) max_tokens = n_ctx - n_prompt;

    llama_sampler *smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    if (temperature <= 0.0f) {
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    } else {
        llama_sampler_chain_add(smpl, llama_sampler_init_penalties(llama_vocab_n_tokens(llm->vocab), 64, 1.1f, 0.0f, 0.0f));
        llama_sampler_chain_add(smpl, llama_sampler_init_top_k(40));
        llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.9f, 1));
        llama_sampler_chain_add(smpl, llama_sampler_init_min_p(0.05f, 1));
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(temperature));
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));
    }

    std::string out;        // full reply, think-block removed
    std::string pending;    // bytes not yet sent to the callback (incomplete UTF-8 / possible think tag)
    bool in_think = false;
    bool ok = true;

    llama_batch batch = llama_batch_get_one(tokens.data(), (int32_t)tokens.size());
    llama_token tok;
    for (int32_t i = 0; i < max_tokens; ++i) {
        if (llama_decode(llm->ctx, batch) != 0) { ok = false; break; }
        tok = llama_sampler_sample(smpl, llm->ctx, -1);
        if (llama_vocab_is_eog(llm->vocab, tok)) break;

        char piece[256];
        const int n = llama_token_to_piece(llm->vocab, tok, piece, sizeof(piece), 0, true);
        if (n < 0) { ok = false; break; }
        pending.append(piece, n);

        // Strip any reasoning block the model emits despite the empty-think prefix.
        if (!in_think) {
            const auto open = pending.find("<think>");
            if (open != std::string::npos) {
                in_think = true;
                pending.erase(open);
            }
        }
        if (in_think) {
            const auto close = pending.find("</think>");
            if (close == std::string::npos) {
                batch = llama_batch_get_one(&tok, 1);
                continue;
            }
            pending.erase(0, close + strlen("</think>"));
            in_think = false;
        }
        // Hold back a possible partial "<think" at the tail.
        size_t hold = 0;
        for (size_t k = 1; k < 7 && k <= pending.size(); ++k) {
            if (std::string("<think>").compare(0, k, pending, pending.size() - k, k) == 0) hold = k;
        }
        const size_t emit_len = complete_utf8_prefix(pending.substr(0, pending.size() - hold));
        if (emit_len > 0) {
            const std::string chunk = pending.substr(0, emit_len);
            pending.erase(0, emit_len);
            out += chunk;
            if (on_token && !on_token(chunk.c_str(), user_data)) break;
        }
        batch = llama_batch_get_one(&tok, 1);
    }
    if (!in_think && !pending.empty()) {
        out += pending;
        if (on_token) on_token(pending.c_str(), user_data);
    }
    llama_sampler_free(smpl);
    if (!ok) return nullptr;
    return dup_string(trim(out));
}

} // extern "C"
