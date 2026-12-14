# Bakaláři → kalendář „Škola“ (Google Apps Script)

Skript běží v tvém Google účtu každých 10 minut (i když máš vypnutý telefon i PC). Stáhne veřejný
rozvrh 2.D (skupina 1) na tento a příští týden a upraví hodiny v Google kalendáři **Škola**, který
zobrazuje Notion Calendar:

| V Bakalářích | V kalendáři (všechny změny červeně) |
|---|---|
| hodina zrušená, nic místo ní | hodina zmizí, na jejím místě **„TVZ – odpadá“** (v popisu důvod) |
| přesun / výměna | událost se **přesune** („OBN · přesun“); když původní místo zůstane prázdné, je tam „OBN – přesunuto → po 7. 12. 11:35“ |
| změna učebny | přepíše se místo („NEJ · učebna U46“) |
| suplování | přepíše se předmět/učitel („MAT · supl.“, v popisu „Původně: HW“) |
| hodina navíc | nová událost („ANJ · navíc“) |
| půlka dvouhodinovky odpadá | událost se zkrátí („TVZ · zkráceno“), ve zbytku „TVZ – odpadá“ |
| akce (exkurze, výlet …) | událost **„Exkurze“** místo hodin, oříznutá na dobu výuky (první až poslední hodina), hodiny v tu dobu zmizí (bez „odpadá“) |
| volný den | hodiny zmizí a místo nich je událost s názvem volna (**„Vánoční prázdniny“**) od první do poslední hodiny |
| praxe | jedna událost „Praxe“ – dílna, učitel ani místnost nic nemění; zmizí jen když nemá praxi **ani jedna** dílna |

Když místo zrušené hodiny přijde jiná hodina nebo akce, „odpadá“ se tam nepíše.
Když změna z Bakalářů zmizí, hodina se vrátí do původní podoby. Jiných událostí v kalendáři Škola
(cokoli, co není předmět z rozvrhu) se skript nedotkne. Od září se třída sama posune (2.D → 3.D)
a dokud nová třída v Bakalářích není, kalendář se nemění.

## Instalace (jednou, ~3 minuty)

Celý skript je jeden soubor [`Code.gs`](Code.gs).

1. Otevři <https://script.google.com> (účet, kde je kalendář Škola) → **Nový projekt**.
   Nahoře ho přejmenuj třeba na „Bakaláři → Škola“.
2. V souboru **`Kód.gs`** smaž původní obsah, vlož celý obsah [`Code.gs`](Code.gs) a ulož (Ctrl+S).
3. Vlevo u **Služby** klikni na **+** → vyber **Google Calendar API** → **Přidat**
   (tím se v projektu zapne Calendar API, jinak skript skončí chybou 403).
4. Nahoře vyber funkci **`zkusitNanecisto`** → **Spustit**. Google se zeptá na oprávnění:
   **Zkontrolovat oprávnění** → vyber účet → (pokud ukáže „Google tuto aplikaci neověřil“:
   *Rozšířené* → *Přejít na projekt*, je to tvůj vlastní skript) → **Povolit**.
   Dole v **Protokolu provádění** uvidíš, co by se v kalendáři změnilo – nic se zatím nezapíše.
5. Když to sedí, vyber funkci **`spustit`** → **Spustit**. Tohle jedno tlačítko udělá všechno:
   nastaví spouštěč každých 10 minut (vlevo **Spouštěče** ho uvidíš) a hned synchronizuje.
   Po každé nové verzi skriptu stačí vložit soubor, uložit a znovu **`spustit`**.

Oprávnění: kalendář (upravovat hodiny ve Škole), externí požadavky (stáhnout veřejný rozvrh
z `bakalari.spssol.cz`) a spouštěče. Žádné heslo do Bakalářů skript nezná.

## Kdyby něco

- **`synchronizovat`** – synchronizace hned teď (výsledek v Protokolu provádění).
- **`vratitVse`** – vrátí všechny hodiny, na které skript sáhl, smaže jeho události
  („– odpadá“, „· navíc“, akce) a vypne spouštěč.
- Jiná skupina / kalendář / barvy: uprav `CONFIG` nahoře v `Code.gs`
  (`groups`, `calendarName`, `changedColor` …). Barvy jsou čísla barev Google Kalendáře
  (11 rajčatová = červená, 6 mandarinková, 10 bazalková …).
- Když skript selže (třeba výpadek Bakalářů), Google pošle e-mail a příští běh to zkusí znovu.

## Testy (lokálně, bez Googlu)

```powershell
node apps_script/bakalari_kalendar/test/run_tests.js
```

Testy pouští `Code.gs` proti falešnému Google API a kalendáři poskládanému ze stálého rozvrhu
(stejně jako skutečný kalendář Škola). Data jsou ořezané skutečné stránky Bakalářů z 11. 12. 2026
(`test/fixtures`); jako argument jde zadat složku s čerstvě staženými `Actual.html`, `Next.html`
a `Permanent.html`.
