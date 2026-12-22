// Tenká C vrstva nad llama.cpp: načtení modelu a generování s GBNF gramatikou.
// Dart (FFI) vidí jen jednoduché funkce s ukazateli a čísly, takže změny
// struktur v llama.h řeší kompilátor, ne Dart.
#include "llama.h"

#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <mutex>
#include <chrono>
#include <cmath>
#include <algorithm>
#include <cstdint>

#if defined(__ANDROID__)
#include <android/log.h>
#define PL_LOG(...) __android_log_print(ANDROID_LOG_INFO, "planovac_llm", __VA_ARGS__)
#else
#define PL_LOG(...) ((void)0)
#endif

#if defined(_WIN32)
#define PL_API extern "C" __declspec(dllexport)
#else
#define PL_API extern "C" __attribute__((visibility("default")))
#endif

namespace {
std::mutex g_mutex;
llama_model *g_model = nullptr;
llama_context *g_ctx = nullptr;
const llama_vocab *g_vocab = nullptr;
std::vector<llama_token> g_cached;  // tokeny, které jsou v KV cache
// Zpracovaný neměnný začátek promptu. Modely s rekurentní pamětí (Qwen3.5)
// neumí z paměti ubrat konec, tak se před dalším dotazem vrátí celý začátek.
std::vector<llama_token> g_prefix;
std::vector<uint8_t> g_prefix_state;
std::string g_error;
int g_n_batch = 512;
size_t g_last_prefilled = 0;  // kolik tokenů poslední prompt skutečně počítal

long long ms_since(std::chrono::steady_clock::time_point t0) {
  return (long long)std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::steady_clock::now() - t0)
      .count();
}

void quiet_log(enum ggml_log_level level, const char *text, void *) {
  (void)level;
  (void)text;
}

char *dup_string(const std::string &s) {
  char *out = static_cast<char *>(std::malloc(s.size() + 1));
  if (!out) return nullptr;
  std::memcpy(out, s.data(), s.size());
  out[s.size()] = '\0';
  return out;
}

void unload_locked() {
  if (g_ctx) llama_free(g_ctx);
  if (g_model) llama_model_free(g_model);
  g_ctx = nullptr;
  g_model = nullptr;
  g_vocab = nullptr;
  g_cached.clear();
  g_prefix.clear();
  g_prefix_state.clear();
}

bool tokenize(const char *text, std::vector<llama_token> &tokens) {
  const int len = (int)std::strlen(text);
  tokens.resize(len + 16);
  int n = llama_tokenize(g_vocab, text, len, tokens.data(), (int)tokens.size(),
                         /*add_special*/ false, /*parse_special*/ true);
  if (n < 0) {
    tokens.resize(-n);
    n = llama_tokenize(g_vocab, text, len, tokens.data(), (int)tokens.size(), false, true);
  }
  if (n <= 0) {
    g_error = "Tokenizace selhala.";
    return false;
  }
  tokens.resize(n);
  return true;
}

bool starts_with(const std::vector<llama_token> &t, const std::vector<llama_token> &prefix) {
  return prefix.size() <= t.size() && std::equal(prefix.begin(), prefix.end(), t.begin());
}

// Zapamatuje si obsah paměti modelu jako začátek dalších promptů.
void snapshot_prefix() {
  g_prefix_state.resize(llama_state_seq_get_size(g_ctx, 0));
  const size_t n = llama_state_seq_get_data(g_ctx, g_prefix_state.data(), g_prefix_state.size(), 0);
  if (n == 0) {
    g_prefix.clear();
    g_prefix_state.clear();
    return;
  }
  g_prefix_state.resize(n);
  g_prefix = g_cached;
}

// Zpracuje tokeny tak, aby jich v paměti bylo přesně [tokens]; co už tam
// je od začátku stejné, se znovu nepočítá.
bool prefill(std::vector<llama_token> &tokens) {
  size_t common = 0;
  while (common < g_cached.size() && common < tokens.size() &&
         g_cached[common] == tokens[common]) {
    common++;
  }
  if (common >= tokens.size()) common = tokens.size() - 1;  // aspoň 1 token kvůli logitům
  llama_memory_t mem = llama_get_memory(g_ctx);
  if (common < g_cached.size() && !llama_memory_seq_rm(mem, 0, (llama_pos)common, -1)) {
    llama_memory_clear(mem, true);
    common = 0;
    if (!g_prefix.empty() && g_prefix.size() < tokens.size() && starts_with(tokens, g_prefix) &&
        llama_state_seq_set_data(g_ctx, g_prefix_state.data(), g_prefix_state.size(), 0) > 0) {
      common = g_prefix.size();
    }
  }
  g_cached.assign(tokens.begin(), tokens.begin() + common);
  g_last_prefilled = tokens.size() - common;
  for (size_t i = common; i < tokens.size(); i += g_n_batch) {
    int chunk = (int)std::min<size_t>(g_n_batch, tokens.size() - i);
    llama_batch batch = llama_batch_get_one(tokens.data() + i, chunk);
    if (llama_decode(g_ctx, batch) != 0) {
      g_error = "Zpracování promptu selhalo.";
      llama_memory_clear(mem, true);
      g_cached.clear();
      return false;
    }
    g_cached.insert(g_cached.end(), tokens.begin() + i, tokens.begin() + i + chunk);
  }
  return true;
}
}  // namespace

PL_API const char *pl_last_error() { return g_error.c_str(); }

PL_API int pl_load(const char *model_path, int n_ctx, int n_threads) {
  std::lock_guard<std::mutex> lock(g_mutex);
  unload_locked();
  llama_log_set(quiet_log, nullptr);
  llama_backend_init();

  llama_model_params mp = llama_model_default_params();
  mp.n_gpu_layers = 0;  // jen CPU, spolehlivé na všech zařízeních
  g_model = llama_model_load_from_file(model_path, mp);
  if (!g_model) {
    g_error = "Model se nepodařilo načíst.";
    return -1;
  }
  llama_context_params cp = llama_context_default_params();
  cp.n_ctx = n_ctx > 0 ? (uint32_t)n_ctx : 4096;
  cp.n_batch = (uint32_t)g_n_batch;
  cp.n_ubatch = (uint32_t)g_n_batch;
  if (n_threads > 0) {
    cp.n_threads = n_threads;
    cp.n_threads_batch = n_threads;
  }
  g_ctx = llama_init_from_model(g_model, cp);
  if (!g_ctx) {
    g_error = "Kontext modelu se nepodařilo vytvořit.";
    unload_locked();
    return -2;
  }
  g_vocab = llama_model_get_vocab(g_model);
  g_cached.clear();
  g_prefix.clear();
  g_prefix_state.clear();
  return 0;
}

PL_API void pl_unload() {
  std::lock_guard<std::mutex> lock(g_mutex);
  unload_locked();
}

PL_API void pl_free_string(char *s) { std::free(s); }

// Zpracuje neměnný začátek promptu a zapamatuje si ho. 0 = ok, <0 chyba.
PL_API int pl_set_prefix(const char *prefix) {
  std::lock_guard<std::mutex> lock(g_mutex);
  if (!g_ctx) return -1;
  std::vector<llama_token> tokens;
  if (!tokenize(prefix, tokens)) return -2;
  if (g_prefix == tokens) {
    g_last_prefilled = 0;
    return 0;
  }
  auto t0 = std::chrono::steady_clock::now();
  if (!prefill(tokens)) return -3;
  snapshot_prefix();
  PL_LOG("prefix %zu tok, computed %zu, %lld ms", tokens.size(), g_last_prefilled, ms_since(t0));
  return 0;
}

// Uloží KV cache (zpracovaný systémový prompt) na disk, ať další start
// aplikace nemusí prompt počítat znovu. Ukládá jen když poslední prompt
// skutečně přepočítal aspoň min_new tokenů. 1 = uloženo, 0 = netřeba, <0 chyba.
PL_API int pl_save_state(const char *path, int min_new) {
  std::lock_guard<std::mutex> lock(g_mutex);
  if (!g_ctx || g_cached.empty()) return -1;
  if (g_last_prefilled < (size_t)(min_new > 0 ? min_new : 0)) return 0;
  auto t0 = std::chrono::steady_clock::now();
  if (!llama_state_save_file(g_ctx, path, g_cached.data(), g_cached.size())) {
    g_error = "Uložení stavu modelu selhalo.";
    return -2;
  }
  g_last_prefilled = 0;
  PL_LOG("state saved, %zu tok, %lld ms", g_cached.size(), ms_since(t0));
  return 1;
}

// Načte KV cache uloženou pl_save_state. 0 = ok, <0 chyba (cache se vyprázdní).
PL_API int pl_load_state(const char *path) {
  std::lock_guard<std::mutex> lock(g_mutex);
  if (!g_ctx) return -1;
  auto t0 = std::chrono::steady_clock::now();
  std::vector<llama_token> toks(llama_n_ctx(g_ctx));
  size_t count = 0;
  if (!llama_state_load_file(g_ctx, path, toks.data(), toks.size(), &count)) {
    llama_memory_clear(llama_get_memory(g_ctx), true);
    g_cached.clear();
    g_error = "Uložený stav modelu nejde načíst.";
    return -2;
  }
  toks.resize(count);
  g_cached = toks;
  g_last_prefilled = 0;
  snapshot_prefix();
  PL_LOG("state loaded, %zu tok, %lld ms", count, ms_since(t0));
  return 0;
}

// Vrací malloc-ovaný řetězec (uvolnit pl_free_string) nebo NULL při chybě.
PL_API char *pl_generate(const char *prompt, const char *grammar, int max_tokens) {
  std::lock_guard<std::mutex> lock(g_mutex);
  if (!g_ctx) {
    g_error = "Model není načtený.";
    return nullptr;
  }
  std::vector<llama_token> tokens;
  if (!tokenize(prompt, tokens)) return nullptr;
  if ((int)tokens.size() + max_tokens > (int)llama_n_ctx(g_ctx)) {
    g_error = "Prompt je příliš dlouhý pro kontext modelu.";
    return nullptr;
  }
  auto t0 = std::chrono::steady_clock::now();
  if (!prefill(tokens)) return nullptr;
  llama_memory_t mem = llama_get_memory(g_ctx);
  PL_LOG("prompt %zu tok, computed %zu, prefill %lld ms", tokens.size(), g_last_prefilled,
         ms_since(t0));

  llama_sampler *gram = nullptr;
  if (grammar && grammar[0]) {
    gram = llama_sampler_init_grammar(g_vocab, grammar, "root");
    if (!gram) {
      g_error = "Neplatná GBNF gramatika.";
      return nullptr;
    }
  }

  // Greedy s gramatikou: nejdřív nejpravděpodobnější token a jen ten se
  // ověří gramatikou; celý slovník (~150k tokenů) se gramatikou filtruje
  // jen když ho gramatika odmítne. Výsledek je stejný, ale řádově rychlejší.
  const int n_vocab = llama_vocab_n_tokens(g_vocab);
  std::vector<llama_token_data> cand((size_t)n_vocab);
  auto t1 = std::chrono::steady_clock::now();
  std::string out;
  char piece[256];
  int generated = 0;
  bool failed = false;
  for (int i = 0; i < max_tokens; i++) {
    const float *logits = llama_get_logits_ith(g_ctx, -1);
    llama_token tok = 0;
    for (int v = 1; v < n_vocab; v++) {
      if (logits[v] > logits[tok]) tok = v;
    }
    if (gram) {
      llama_token_data one = {tok, logits[tok], 0.0f};
      llama_token_data_array arr1 = {&one, 1, -1, false};
      llama_sampler_apply(gram, &arr1);
      if (std::isinf(arr1.data[0].logit) && arr1.data[0].logit < 0) {
        for (int v = 0; v < n_vocab; v++) cand[(size_t)v] = {v, logits[v], 0.0f};
        llama_token_data_array arr = {cand.data(), (size_t)n_vocab, -1, false};
        llama_sampler_apply(gram, &arr);
        size_t best = 0;
        for (size_t k = 1; k < arr.size; k++) {
          if (arr.data[k].logit > arr.data[best].logit) best = k;
        }
        if (std::isinf(arr.data[best].logit) && arr.data[best].logit < 0) {
          g_error = "Gramatika nepovolila žádný token.";
          failed = true;
          break;
        }
        tok = arr.data[best].id;
      }
    }
    if (llama_vocab_is_eog(g_vocab, tok)) break;
    if (gram) llama_sampler_accept(gram, tok);
    int pn = llama_token_to_piece(g_vocab, tok, piece, sizeof(piece), 0, false);
    if (pn > 0) out.append(piece, pn);
    generated++;
    llama_batch batch = llama_batch_get_one(&tok, 1);
    if (llama_decode(g_ctx, batch) != 0) {
      g_error = "Generování selhalo.";
      failed = true;
      llama_memory_clear(mem, true);
      g_cached.clear();
      break;
    }
    g_cached.push_back(tok);
  }
  if (gram) llama_sampler_free(gram);
  PL_LOG("generated %d tok in %lld ms", generated, ms_since(t1));
  if (failed) return nullptr;
  return dup_string(out);
}
