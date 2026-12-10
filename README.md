# Školní plánovač

Aplikace pro **Android** (Nothing Phone) a **Windows 11**. Napíšeš česky volnou větou test nebo úkol
(„další hodinu PSI píšu test z DHCP“), aplikace ji rozebere lokálním AI modelem, podle rozvrhu najde
správnou hodinu a zapíše položku do Notion databáze **Testy & úkoly** (napojené na Notion Calendar).
Den předem v 18:00 přijde upozornění.

## Jak to funguje

1. **Model** (Qwen2.5 přes llama.cpp, běží v telefonu/PC, offline) převede větu na JSON: předmět, učitel,
   typ, popis a *druh* časového údaje. Výstup je omezený GBNF gramatikou, takže je vždy validní.
   Model **nikdy nepočítá datum**.
2. **Resolver** (`lib/core/resolver.dart`) z JSON + rozvrhu + prázdnin spočítá přesný den a hodinu
   (lichý/sudý týden, prázdniny, svátky, letní čas, „po Vánocích“, „před jarňáky“, učitel → předmět).
3. **Náhled**: karta „Test z PSI – DHCP · st 16. 12. 2026 · 8:50–9:35“, jde upravit. Nejasnosti
   (neznámý předmět, ten den předmět není, učitel učí víc předmětů…) se vždy zeptají.
4. **Zápis do Notionu** (kontrola duplicit, offline fronta) a naplánování upozornění.

Když model chybí nebo selže, použije se **záložní parser na pravidlech** (`lib/core/fallback_parser.dart`).
Výstup modelu se pravidly i kontroluje: jednoznačný časový údaj („zítra“, „příští úterý“, „po Vánocích“)
a typ podle klíčového slova („test“, „DÚ“, „odevzdat“) mají přednost, předmět se srovná se zmíněným
učitelem (Havelka → MAT) a vymyšlený učitel se zahodí.

## Model z Hugging Face

| Volba | Repo | Soubor | Velikost | SHA256 |
|---|---|---|---|---|
| výchozí | [`Qwen/Qwen2.5-1.5B-Instruct-GGUF`](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) | `qwen2.5-1.5b-instruct-q4_k_m.gguf` | 1,04 GiB | `6a1a2eb6…e434e9407e` |
| menší | [`Qwen/Qwen2.5-0.5B-Instruct-GGUF`](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF) | `qwen2.5-0.5b-instruct-q4_k_m.gguf` | 469 MiB | `74a4da8c…7b93d7a9db` |

Model se stáhne v aplikaci (Nastavení → Lokální model), ověří se SHA256 a do APK se nebalí.

Rychlost na Nothing Phone (A059, 4 vlákna CPU): systémový prompt má ~4 800 tokenů a jeho první
zpracování po stažení trvá ~80–90 s. Výsledek (KV cache) se uloží vedle modelu (`*.gguf.kv`, ~140 MB),
takže při dalších spuštěních je model připravený za ~5 s. Jedna věta pak trvá ~20–35 s; během přípravy
modelu se věta rozebere pravidly.

## Nastavení Notionu

1. Na <https://www.notion.so/profile/integrations> vytvoř **interní integraci** a zkopíruj token.
2. V Notionu u databází **Testy & úkoly** a **Zápisy 2.D (2026/2027)** dej ••• → **Connections** → přidat integraci.
3. V aplikaci: Nastavení → Notion token → Uložit → Ověřit připojení.

Používá se `Notion-Version: 2026-12-01` (zápis přes data source). Verze jde změnit v nastavení.

## Bezpečnost – tokeny a klíče

- **Notion token se nikdy neukládá do kódu ani do gitu.** Zadává se jen v aplikaci a ukládá do
  `flutter_secure_storage` (Android Keystore / Windows DPAPI).
- `.gitignore` vylučuje `android/key.properties`, `*.jks`, `*.keystore`, `.env*`, `local.properties`
  a stažené modely `*.gguf`.
- Podpisový klíč pro release APK patří jen do **GitHub Secrets** (viz níže), nikdy do repozitáře.
- Testy používají jen falešný token (`test-token-not-real`).

## Vývoj

```powershell
flutter pub get
flutter test
```

Požadavky: Flutter 3.24+, Android SDK + NDK 28 + CMake 3.22.1 (Android), Visual Studio 2022
s „Desktop development with C++“ (Windows). llama.cpp (`v1.1.1`) se stáhne automaticky při prvním
nativním buildu (CMake FetchContent), do repozitáře nepatří.

### Build

```powershell
flutter build apk --release --target-platform android-arm64
```

```powershell
flutter build windows --release
```

### Podepsaný release (GitHub Releases)

Lokálně: vytvoř klíč a soubor `android/key.properties` (je v `.gitignore`):

```powershell
keytool -genkey -v -keystore android/app/upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

```
storeFile=upload-keystore.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

Na GitHubu: workflow `.github/workflows/release.yml` po pushnutí tagu `v*` spustí testy, sestaví APK
i Windows ZIP a nahraje je do Releases. Do **Settings → Secrets and variables → Actions** přidej
`ANDROID_KEYSTORE_BASE64` (base64 souboru `.jks`), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
`ANDROID_KEY_PASSWORD`. Bez nich se APK podepíše debug klíčem.

## Struktura

```
assets/rozvrh.json      rozvrh, učitelé, prázdniny (upravitelné v nastavení)
assets/predmety.json    předměty, aliasy, témata (upravitelné v nastavení)
lib/core/               resolver, rozvrh, slovník, parsery, náhled (čistý Dart, testováno)
lib/llm/                prompt, GBNF gramatika, FFI na llama.cpp, stahování modelu
lib/notion/             Notion REST klient, offline fronta
lib/notifications/      upozornění, synchronizace (WorkManager)
lib/ui/                 obrazovky
native/                 C++ vrstva nad llama.cpp (Android NDK + Windows)
test/                   unit testy
```
