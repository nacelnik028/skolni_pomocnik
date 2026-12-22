# Školní plánovač

Aplikace pro **Android** (Nothing Phone) a **Windows 11**. Napíšeš česky volnou větou test nebo úkol
(„další hodinu PSI píšu test z DHCP“), aplikace ji rozebere (vše v zařízení, offline), podle rozvrhu najde
správnou hodinu a zapíše položku do Notion databáze **Testy & úkoly** (napojené na Notion Calendar).
Den předem v 18:00 přijde upozornění. Úkoly a písemky, které učitel napíše k hodině ve veřejném
rozvrhu Bakalářů, se zapíšou samy.

## Jak to funguje

1. **Pravidla** (`lib/core/fallback_parser.dart`) větu hned rozeberou: opraví překlepy v klíčových
   slovech, najdou čas, předmět, učitele a typ, rozdělí víc povinností a zbytek je téma.
   Když předmět ve větě chybí („test na sonety“), doplní ho podle významu **lokální model**
   (Qwen3.5 přes llama.cpp, offline). Odpovídá jen kódem předmětu nebo „nic“ (GBNF gramatika);
   datum, typ ani téma nikdy neurčuje. Odhad modelu je na kartě označený.
2. **Resolver** (`lib/core/resolver.dart`) z výsledku + rozvrhu + prázdnin spočítá přesný den a hodinu
   (lichý/sudý týden, prázdniny, svátky, letní čas, „po Vánocích“, „před jarňáky“, učitel → předmět).
3. **Náhled**: karta „Test z PSI – DHCP · st 16. 12. 2026 · 8:50–9:35“, jde upravit. Nejasnosti
   (neznámý předmět, ten den předmět není, učitel učí víc předmětů…) se vždy zeptají.
4. **Zápis do Notionu** (kontrola duplicit, offline fronta) a naplánování upozornění.

Když předmět opravíš (nebo uložíš odhad modelu), aplikace si slova z tématu zapamatuje a příště předmět
pozná sama. Naučená slova jdou smazat v Nastavení → Lokální model. Bez modelu funguje všechno ostatní,
jen se předmět v takové větě musí vybrat ručně.

## Model z Hugging Face

| Volba | Repo | Soubor | Velikost | SHA256 |
|---|---|---|---|---|
| výchozí na PC | [`unsloth/Qwen3.5-4B-GGUF`](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF) | `Qwen3.5-4B-Q4_K_M.gguf` | 2,55 GiB | `00fe7986…69ef11a4` |
| výchozí na mobilu | [`unsloth/Qwen3.5-2B-GGUF`](https://huggingface.co/unsloth/Qwen3.5-2B-GGUF) | `Qwen3.5-2B-Q4_K_M.gguf` | 1,19 GiB | `aaf42c8b…14699223` |

Model se stáhne v aplikaci (Nastavení → Lokální model), ověří se SHA256 a do APK se nebalí.

Měření na PC (74 vět bez napsaného předmětu z `test/rozpoznavani_vety.dart`): 4B pozná správně 73, 2B 62;
jeden dotaz trvá 0,2–0,4 s. Neměnný začátek zadání se zpracuje jednou a uloží vedle modelu
(`*.gguf.kv`, 30–80 MB), takže další start ho jen načte. Modely Qwen2.5 z verzí do 1.2.0 se po stažení
nového smažou.

## Nastavení Notionu

1. Na <https://www.notion.so/profile/integrations> vytvoř **interní integraci** a zkopíruj token.
2. V Notionu u databází **Testy & úkoly** a **Zápisy 2.D (2026/2027)** dej ••• → **Connections** → přidat integraci.
3. V aplikaci: Nastavení → Notion token → Uložit → Ověřit připojení.

Používá se `Notion-Version: 2026-12-01` (zápis přes data source). Verze jde změnit v nastavení.

## Rozvrh a změny z Bakalářů (veřejný rozvrh, bez přihlášení)

Aplikace je přednastavená na **2.D, skupina 1**. Jiná třída: Nastavení → **Bakaláři – rozvrh a úkoly**
→ Odpojit → vlož odkaz na veřejný rozvrh třídy z webu školy
(`https://…/bakaweb/Timetable/Public/Permanent/Class/<id>`) → Připojit. Žádné jméno ani heslo.
Skupina se odhadne podle `rozvrh.json` (2.D = skupina 1) a jde změnit čipy v nastavení;
hodiny celé třídy platí vždy, střídající se dílny (D1–D3) se berou samy.

Při každé synchronizaci (otevření aplikace, Obnovit, každých 30 min v otevřené aplikaci, na Androidu každou hodinu na pozadí) se stáhnou tři stránky:
stálý rozvrh, tento a příští týden. Pak:

- **stálý rozvrh** z Bakalářů nahradí hodiny z `rozvrh.json` (učitelé a předměty nového ročníku
  se doplní; skloňované tvary jmen zůstanou z `rozvrh.json`),
- **resolver** počítá se skutečnými hodinami („další hodinu PSI“ přeskočí zrušenou hodinu, volné dny),
- **test / úkol na zrušené hodině** se v Notionu přesune na nejbližší další hodinu předmětu
  a do stránky se připíše, odkud a proč (úkol na den bez školy → den další hodiny předmětu),
- **volné dny a dny bez výuky** se zapíšou do „Testy & úkoly“ se štítkem **Změna rozvrhu**
  („Volno – Ředitelské volno“, „Bez výuky – exkurze“). Když změna zmizí, záznam jde do koše,
- **praxe** je jedna hodina bez ohledu na dílnu (D1–D3); odpadá, jen když nemá praxi žádná dílna.

- **úkoly a testy z rozvrhu** se zapíšou na svou hodinu se štítkem **Úkol** / **Test** a přijde upozornění.
  Berou se ze seznamu úkolů u hodiny, z poznámky a z tématu – z poznámky a tématu jen to, co výslovně
  mluví o úkolu nebo písemce („DÚ: …“, „písemka z …“; „oprava písemky“ ne). U praxe se poznámky neberou.
  Proti dvojímu zápisu si aplikace do databáze přidá textovou vlastnost **Bakaláři ID**; záznam smazaný
  v Notionu se znovu nezapíše. Vypnout jde v nastavení.

> **Omezení:** úkoly zadané v Bakalářích přes „Domácí úkoly“ škola veřejně neukazuje – ve veřejném
> rozvrhu byl jejich seznam 22. 12. 2026 prázdný u všech 21 tříd. Bez přihlášení se k nim aplikace nedostane;
> kdyby je škola začala zveřejňovat, načtou se samy.

**Rozvrh v Notion Calendari** (Google kalendář „Škola“) upravuje zvlášť Google Apps Script
[`apps_script/bakalari_kalendar`](apps_script/bakalari_kalendar/README.md): zrušená hodina zmizí
a na jejím místě je červené „TVZ – odpadá“ (jen když místo ní nic není), přesunutá se přesune,
suplování / změna učebny / hodina navíc / exkurze se do kalendáře propíšou – všechny změny červeně. Běží v Google účtu každých 30 minut, nezávisle na aplikaci.

**Upozornění na změnu rozvrhu:** po každé synchronizaci se tento a příští týden porovná s tím, co už víš.
Odpadlá hodina, suplování, volno nebo jiný začátek či konec dne se ohlásí jednou („Zítra: začínáš až v 8:50
místo v 8:00“); když změna zmizí, přijde oprava. Mezi 22. a 6. hodinou chodí potichu. Na pozadí se
kontroluje jen na Androidu (zhruba jednou za hodinu, systém to může zdržet), na Windows při spuštěné aplikaci.

**Další ročník:** třída se pamatuje názvem a školním rokem zadání. Od 1. září se ročník posune
sám (2.D → 3.D → 4.D) a ID třídy se v Bakalářích dohledá podle názvu. Dokud nová třída v Bakalářích
není, nic se nemění (jen hláška v nastavení). Konec školního roku a státní svátky (vč. Velikonoc)
se pro nový rok dopočítají; **prázdniny** vyhlašuje MŠMT – do resolveru se dostanou z Bakalářů
nejpozději týden předem, případně je doplň do `rozvrh.json`.

Pojistky: přesouvá se jen předmět, jehož zkratku se podařilo spárovat, jen položky navázané na hodinu
ze stálého rozvrhu, nic v minulosti ani za hranicí stažených dvou týdnů. Týden bez jediné hodiny
se ignoruje. Zpětně (když hodina zase je) se nic nepřesouvá. Úpravy Notionu jdou vypnout přepínačem.

## Aktualizace z GitHubu

Aplikace se nejvýš jednou za 12 hodin podívá na poslední vydání. Novou verzi stáhne, ověří velikost
a SHA-256 podle GitHubu a nainstaluje:

- **Android** – stahuje na Wi-Fi. První aktualizaci je potřeba potvrdit (a povolit aplikaci instalování),
  další na Androidu 12+ proběhnou samy, když aplikaci odložíš.
- **Windows** – nainstaluje se při příštím spuštění, nebo hned tlačítkem. Když se výměna souborů nepovede,
  vrátí se původní.

Vypnout jde v Nastavení → Aplikace. Aby to fungovalo, musí platit dvě věci:

1. **Aplikace vidí vydání.** U soukromého repozitáře vlož v Nastavení → Aplikace → GitHub token
   fine-grained token jen pro tento repozitář s právem *Contents: Read-only*. U veřejného není potřeba.
2. **APK má stálý podpis** (viz níže). Verze do 1.1.3 ho nemají, takže přechod na první podepsanou
   verzi znamená starou aplikaci jednou odinstalovat a zadat Notion token znovu.

## Bezpečnost – tokeny a klíče

- **Notion token se nikdy neukládá do kódu ani do gitu.** Zadává se jen v aplikaci a ukládá do
  `flutter_secure_storage` (Android Keystore / Windows DPAPI).
- **GitHub token** (jen u soukromého repozitáře) je ve stejném úložišti a posílá se jen na `api.github.com`.
- **Bakaláři bez přihlášení** – čte se jen veřejný rozvrh, aplikace nezná žádné heslo ani token školy.
  Jen HTTPS (`http://` se přepíše, jméno/heslo/parametry v odkazu se zahodí), přesměrování se
  nenásleduje, odpověď je omezená na 4 MB.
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

Jednou spusť skript. Vytvoří podpisový klíč a `android/key.properties` (oba jsou v `.gitignore`)
a přes přihlášené `gh` je nahraje do GitHub Secrets:

```powershell
powershell -ExecutionPolicy Bypass -File tool/podpisovy_klic.ps1
```

Oba soubory si zazálohuj – bez nich už telefon novou verzi přes starou nenainstaluje.

Vydání: zvyš `version` v `pubspec.yaml` (i číslo za `+`) a `appVersion` v `lib/app/update_check.dart` a pushni tag se stejnou
verzí (`v1.3.0`). Workflow `.github/workflows/release.yml` zkontroluje shodu tagu, spustí testy, sestaví APK
i Windows ZIP a nahraje je do Releases. Bez podpisového klíče se vydání zastaví.

## Struktura

```
assets/rozvrh.json      rozvrh, učitelé, prázdniny (upravitelné v nastavení)
assets/predmety.json    předměty, aliasy, témata (upravitelné v nastavení)
lib/core/               resolver, rozvrh, slovník, parsery, náhled (čistý Dart, testováno)
lib/llm/                otázka na předmět, FFI na llama.cpp, stahování modelu
lib/app/                nastavení, stav, aktualizace z GitHubu
lib/bakalari/           veřejný rozvrh, změny a úkoly → Notion
lib/notion/             Notion REST klient, offline fronta
lib/notifications/      upozornění, synchronizace (WorkManager)
lib/ui/                 obrazovky
tool/                   skript na podpisový klíč
native/                 C++ vrstva nad llama.cpp (Android NDK + Windows)
test/                   unit testy
```
