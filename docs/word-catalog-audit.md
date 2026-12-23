# Word catalog audit (MAX-10)

Audit of `priv/repo/seeds/words-pt.csv` (MAX-11) and `priv/repo/seeds/words-en.csv` (MAX-14)
after curation. Every count was computed programmatically over both CSVs using the app's
own `Forka.WordText` rules. No code, seed data, or test was changed; fixes are listed here
only.

## Scope and rules

- **Playable length and distinctness** use the app's real rules:
  - `Forka.WordText.supported_letters/0`: returns the uppercase input alphabet (`A`–`Z`).
  - `Forka.WordText.normalize_text/1`: NFD-decomposes text, strips anything other than letters,
    spaces, and hyphens (removing combining diacritics, digits, and punctuation), collapses
    repeated spaces/hyphens, trims, downcases, and NFC-normalizes.
  - `Forka.WordText.playable_text?/1`: runs `normalize_text/1`, removes all whitespace and
    hyphens, and checks that at least one letter remains and every remaining letter is in
    lowercase `a`..`z` (the lowercased `supported_letters/0` set). Because normalization drops
    digits and punctuation and `playable_text?/1` removes all whitespace and hyphens, it returns
    `true` for raw inputs such as `r2d2`, `a!b`, `a--b`, or text with a tab.
  - **CSV answer format (`C-3` in `test/forka/words/catalog_test.exs`)**: stricter than
    `playable_text?/1`. It checks that the raw CSV `name` is already lowercase, passes
    `playable_text?/1`, and matches only letters separated by single ASCII spaces or single
    hyphens (`\p{L}` for `pt`, `a`..`z` for `en`), rejecting digits, punctuation, tabs, and
    repeated, leading, or trailing separators.
  - `Forka.Games.Schemas.Word.letters_count/1`: counts letters excluding spaces and hyphens.
  - `Forka.Words.count_distinct_playable_words/1` and
    `Forka.Words.sample_distinct_playable_words/2`: filter by `playable_text?/1` and group
    distinct entries by `normalize_text/1` within the room's `:language`.
- **Difficulty** has no database or CSV field. It is approximated by the answer length bands
  used in `test/forka/words/catalog_test.exs` (letters after `normalize_text/1`, spaces and
  hyphens removed): `short` (≤ 6), `medium` (7–9), `long` (≥ 10).
- **MAX-20 status:** settled on 2026-12-23, after this audit: single spaces and single hyphens, no length limit (`WordText.check_text/1`).
  This audit checks raw entries against the strict `C-3` seed format (lowercase letters, single
  spaces, and single hyphens) alongside `Forka.WordText` playability, and against the design
  target of **18 letters** (also reflected by the `@word-18` breakpoint in
  `ForkaWeb.GameComponents`).
- **Existing databases:** a deploy does not change the words of a database that already has some. To make the live catalog equal to the files, follow [Publishing a word catalog](deploy-render.md#publishing-a-word-catalog).

## 1. Inventory by language

### Summary

| Metric | `words-pt.csv` (`pt`) | `words-en.csv` (`en`) |
| --- | ---: | ---: |
| Header | `category,language,name,hint` | `category,language,name,hint` |
| Rows / categories | 240 / 8 | 240 / 8 |
| Playable (`Forka.WordText.playable_text?/1`) | 240 (100%) | 240 (100%) |
| Distinct normalized keys (`normalize_text/1`) | 240 | 240 |
| Normalized duplicates within language | 0 | 0 |
| Duplicates across categories (same language) | 0 | 0 |
| Duplicates ignoring spaces and hyphens | 0 | 0 |
| Letter length (min / median / mean / max) | 3 / 8.0 / 8.38 / 22 | 3 / 8.0 / 8.03 / 22 |
| Display length incl. separators (min / median / mean / max) | 3 / 8.0 / 8.75 / 24 | 3 / 8.0 / 8.24 / 23 |
| Longest space-split tile group (`GameComponents`) | 17 (`tamanduá-bandeira`, `mico-leão-dourado`) | 13 (`skateboarding`, `weightlifting`) |
| Difficulty bands (short / medium / long) | 80 / 80 / 80 | 80 / 80 / 80 |
| Hints present / unique exact / unique normalized | 240 / 240 / 240 | 240 / 240 / 240 |
| Hint length in chars (min / median / mean / max) | 24 / 49.0 / 48.21 / 57 | 24 / 42.0 / 41.37 / 58 |
| Hints > 60 chars, with commas, or ending in `.` | 0 | 0 |
| Non-ASCII hints | 148 (expected pt-BR accents) | 0 |

### Portuguese (`words-pt.csv`)

| Category | Total | Playable | Distinct | Short (≤ 6) | Medium (7–9) | Long (≥ 10) | Letters | Max display | Hint chars |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Animais | 30 | 30 | 30 | 10 | 10 | 10 | 4–16 | 17 | 25–53 |
| Comidas | 30 | 30 | 30 | 10 | 10 | 10 | 4–14 | 16 | 42–55 |
| Esportes | 30 | 30 | 30 | 10 | 10 | 10 | 4–18 | 20 | 34–57 |
| Filmes e Séries | 30 | 30 | 30 | 10 | 10 | 10 | 3–21 | 24 | 42–56 |
| Lugares | 30 | 30 | 30 | 10 | 10 | 10 | 4–15 | 17 | 28–55 |
| Música | 30 | 30 | 30 | 10 | 10 | 10 | 4–19 | 21 | 33–54 |
| Objetos | 30 | 30 | 30 | 10 | 10 | 10 | 4–14 | 16 | 24–53 |
| Tecnologia | 30 | 30 | 30 | 10 | 10 | 10 | 4–22 | 23 | 34–55 |

### English (`words-en.csv`)

| Category | Total | Playable | Distinct | Short (≤ 6) | Medium (7–9) | Long (≥ 10) | Letters | Max display | Hint chars |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Animals | 30 | 30 | 30 | 10 | 10 | 10 | 3–13 | 14 | 27–48 |
| Films and Series | 30 | 30 | 30 | 10 | 10 | 10 | 4–17 | 20 | 31–52 |
| Food | 30 | 30 | 30 | 10 | 10 | 10 | 4–14 | 15 | 32–52 |
| Music | 30 | 30 | 30 | 10 | 10 | 10 | 4–12 | 13 | 33–50 |
| Objects | 30 | 30 | 30 | 10 | 10 | 10 | 3–14 | 15 | 26–51 |
| Places | 30 | 30 | 30 | 10 | 10 | 10 | 3–12 | 13 | 24–53 |
| Sports | 30 | 30 | 30 | 10 | 10 | 10 | 4–13 | 15 | 28–52 |
| Technology | 30 | 30 | 30 | 10 | 10 | 10 | 4–22 | 23 | 36–58 |

### Cross-language overlap

Category names have **0** case-insensitive overlaps between `pt` and `en`. Answer names share
**33** normalized keys across the two files (mostly titles and loanwords):

- **Filmes e Séries / Films and Series (16):** `aladdin`, `bambi`, `dumbo`, `encanto`,
  `frozen`, `harry potter`, `madagascar`, `minions`, `moana`, `mulan`, `pokemon` (`pokémon`),
  `shrek`, `star wars`, `tarzan`, `toy story`, `zootopia`.
- **Tecnologia / Technology (10):** `bluetooth`, `camera` (`câmera`), `download`, `drone`,
  `internet`, `monitor`, `mouse`, `selfie`, `tablet`, `wi-fi`.
- **Lugares / Places (2):** `hospital`, `hotel`.
- **Esportes / Sports (2):** `judo` (`judô`), `karate` (`karatê`).
- **Animais / Animals (1):** `zebra`.
- **Comidas / Food (1):** `pizza`.
- **Música / Music (1):** `piano`.

This overlap is harmless in play because `Forka.Words.sample_distinct_playable_words/2` is
filtered to one room language. It would only matter if the picker were called without
`:language`.

## 2. Characters, separators, and length (MAX-20 check)

Today `Forka.WordText.normalize_text/1` folds accents via NFD and keeps other Unicode letters
(so e.g. `ø` stays `ø`), spaces, and hyphens while stripping other characters and collapsing
repeated separators; `playable_text?/1` then checks that at least one letter remains and every
remaining letter is in `a`–`z`. The strict raw-character checks in the table below come
from `C-3` in `test/forka/words/catalog_test.exs` (lowercase letters, single ASCII spaces, and
single hyphens only). `Forka.Games.Schemas.Word.check_word_letters/2` reveals spaces and hyphens
automatically. MAX-20 still needs to decide allowed separators and whether the 18-letter
target counts letters only or display characters (including spaces and hyphens).

| Check (on `name`) | `words-pt.csv` | `words-en.csv` |
| --- | --- | --- |
| Digits (`0-9`) | none | none |
| Punctuation (other than space/hyphen) | none | none |
| Apostrophes (`'`, `’`) | none | none |
| Uppercase, leading/trailing whitespace, repeated separators | none | none |
| Accents stripped unexpectedly (`normalize_text` ≠ strip `\p{Mn}`) | none | none |
| Accented / non-ASCII entries (all fold cleanly to `a`..`z`) | 44 (`á`:7 `â`:1 `ã`:13 `ç`:5 `é`:3 `ê`:3 `í`:3 `ó`:6 `ô`:5 `ú`:2) | none |
| Single-word entries | 183 | 198 |
| Multi-word (space only) | 44 | 40 |
| Hyphenated (hyphen only) | 12 | 2 |
| Both space and hyphen | 1 (`castelo rá-tim-bum`) | 0 |
| Over 18 **letters** | 3 | 1 |
| Exactly 18 **letters** | 1 (`levantamento de peso`, 20 chars) | 0 |
| Over 18 **display chars** (incl. spaces/hyphens) | 4 | 2 |

Note on hints (not processed by `Forka.WordText`): digits appear only in 3 hints (`carros`:
`66`, `xadrez`: `64`, `marathon`: `42`) and hyphens appear in 6 PT and 7 EN hints.

### Hyphenated entries for MAX-20 to rule on

- **`words-pt.csv` (13):**
  - Animais: `bicho-preguiça` (13L/14C), `onça-pintada` (11L/12C), `tamanduá-bandeira`
    (16L/17C), `mico-leão-dourado` (15L/17C), `estrela-do-mar` (12L/14C), `louva-a-deus`
    (10L/12C)
  - Lugares: `pronto-socorro` (13L/14C)
  - Objetos: `guarda-chuva` (11L/12C), `porta-retrato` (12L/13C)
  - Filmes e Séries: `castelo rá-tim-bum` (15L/18C — also contains spaces)
  - Tecnologia: `wi-fi` (4L/5C), `e-mail` (5L/6C)
  - Esportes: `pingue-pongue` (12L/13C)
- **`words-en.csv` (2):**
  - Films and Series: `spider-man` (9L/10C)
  - Technology: `wi-fi` (4L/5C)

`GameComponents.split_word_groups/1` splits on spaces only, so hyphens stay inside one tile
group (`tamanduá-bandeira` and `mico-leão-dourado` render as 17-tile groups).

### Entries over the 18-letter design target (or over 18 display chars)

| Language | Line | Category | Answer | Letters | Display chars | Notes |
| --- | ---: | --- | --- | ---: | ---: | --- |
| `pt` | 179 | Tecnologia | `inteligência artificial` | 22 | 23 | Over 18 letters and chars |
| `pt` | 151 | Filmes e Séries | `sítio do picapau amarelo` | 21 | 24 | Over 18 letters and chars |
| `pt` | 239 | Música | `marchinha de carnaval` | 19 | 21 | Over 18 letters and chars |
| `pt` | 202 | Esportes | `levantamento de peso` | 18 | 20 | Fits 18 letters; over 18 chars |
| `en` | 176 | Technology | `artificial intelligence` | 22 | 23 | Over 18 letters and chars |
| `en` | 151 | Films and Series | `beauty and the beast` | 17 | 20 | Fits 18 letters; over 18 chars |

MAX-20 must confirm whether the 4 entries over 18 letters should be replaced/shortened (or
kept if wrapping handles them cleanly) and whether the 2 entries at 20 display characters
count as over the limit.

## 3. Category coverage for 12-word matches

`Forka.Games.WordAvailability` allows up to **6 players** and requires **2 distinct playable
words per player** — **12 words** for a full 6-player match.

| Scope | Requirement | Actual per category / pool | Margin | Result |
| --- | ---: | ---: | ---: | --- |
| Minimum per category (MAX-10 decision) | 24 | 30 in all 16 categories (8 PT, 8 EN) | +6 per category | Pass |
| 6-player match, single category selected | 12 | 30 distinct playable words in every category | +18 per category | Pass |
| 6-player match, all categories (`pt`) | 12 | 240 distinct playable words | +228 | Pass |
| 6-player match, all categories (`en`) | 12 | 240 distinct playable words | +228 | Pass |

Every category also holds 10 `short`, 10 `medium`, and 10 `long` entries (above the floor of
6 per band enforced by `catalog_test.exs`).

## 4. Entries to rewrite, replace, or retire

**Applied in MAX-29 (2026-12-23):** every suggested clue below is in the files, the optional
ones too. `instrumento` got the new clue and stays. The four entries over 18 letters stay:
MAX-20 set no length limit.

All 480 clues were read manually. No clue violates the automated checks, contains profanity,
politics, religion, or names a real living person. The entries below are worth fixing in a
follow-up curation PR (do not edit CSVs in this audit).

### Portuguese (`words-pt.csv`) — clues to rewrite or entries to replace

| Line | Category | Answer | Current clue | Issue | Suggested fix (clue or entry) |
| ---: | --- | --- | --- | --- | --- |
| 238 | Música | `instrumento` | Tocado com mãos sopro ou arco para produzir melodias | Too generic in a category of specific instruments; dictionary-style; missing comma reads awkwardly | Replace entry (e.g. `partitura` / `metrônomo`), or rewrite clue: «Pode ter cordas ou teclas e serve para tocar notas» |
| 160 | Tecnologia | `chip` | Pastilha minúscula de silício que guarda dados e linha | Conflates microchip (silicon) with SIM card (phone line) | Rewrite for one sense: «Cartão minúsculo colocado no celular para ter linha» |
| 165 | Tecnologia | `monitor` | Tela de mesa ligada por cabo ao gabinete do escritório | Mirrors `computador` clue (L172); both cite "tela de mesa" + "gabinete" | Rewrite: «Segunda tela do notebook ou visor principal na mesa» |
| 172 | Tecnologia | `computador` | Gabinete ligado à tela de mesa para programas e jogos | Mirrors `monitor` (L165) and sounds like only the tower | Rewrite: «Máquina com programas e navegador para trabalhar ou jogar» |
| 174 | Tecnologia | `impressora` | Puxa folhas brancas e devolve o texto colorido em tinta | “colorido” excludes monochrome printers, and “em tinta” excludes laser printers, which use toner (same issue as `en` `printer`, `words-en.csv:168`) | Rewrite: «Puxa folhas brancas e devolve texto ou imagens no papel» |
| 240 | Música | `caixinha de música` | Pequeno cofre à corda que toca ao abrir a tampa | "cofre" is odd; "à corda" avoids crase as "de corda" | Rewrite: «Pequeno estojo de corda que toca ao abrir a tampa» |
| 107 | Objetos | `mochila` | Duas alças nas costas cheias de cadernos e estojo | Grammar agreement: straps aren't full of notebooks | Rewrite: «Duas alças nas costas para levar cadernos e estojo» |
| 29 | Animais | `mico-leão-dourado` | Pequeno primata brasileiro de pelo cor de ouro | Subtle relative leak (`cor de ouro` → `dourado`) | Rewrite: «Pequeno primata brasileiro da Mata Atlântica» |
| 127 | Filmes e Séries | `rio` | Arara-azul criada em gaiola voa entre praias do Brasil | Blu was raised in the US; "praias do Brasil" is vague | Rewrite: «Arara-azul vinda de fora voa sobre o Pão de Açúcar» |
| 150 | Filmes e Séries | `castelo rá-tim-bum` | Nino mora com um cientista e uma cobra e recebe amigos | Omits Tia Morgana (his aunt), who lives there too | Rewrite: «Nino mora numa torre mágica com tios e uma cobra falante» |
| 157 | Tecnologia | `robô` | Máquina programada para tarefas ou passos no chão | "passos no chão" is vague/unnatural | Rewrite: «Máquina programada que monta carros ou limpa a casa» |
| 54 | Comidas | `hambúrguer` | Disco de carne grelhada montado entre duas metades | Slightly vague ("metades" of what?) | Rewrite: «Disco de carne grelhada dentro de um pão redondo» |
| 68 | Lugares | `ilha` | Pedaço de terra cercado de água por todos os lados | Dictionary definition (rule 3) | Rewrite: «Onde um náufrago espera passar um barco» |
| 178 | Tecnologia | `fone de ouvido` | Encaixa na orelha para escutar música em silêncio | Mildly paradoxical ("música em silêncio") | Rewrite: «Encaixa na orelha para escutar música sem atrapalhar» |
| 207 | Esportes | `nado sincronizado` | Equipe faz coreografia elegante debaixo da água | Mostly at the surface; officially renamed *nado artístico* | Optional: keep everyday name, rewrite: «Equipe faz coreografia em piscina no ritmo da música» |

Also review the 3 `pt` entries over 18 letters (section 2) once MAX-20 settles the limit.

### English (`words-en.csv`) — 1 factual fix and minor polish

One clue has a factual error (same laser/toner issue as `impressora` in `words-pt.csv:174`).
No leaking or broken clues were found in `words-en.csv`.

| Line | Category | Answer | Current clue | Note | Suggested fix |
| ---: | --- | --- | --- | --- | --- |
| 168 | Technology | `printer` | Puts your document on paper with ink | Inaccurate for laser printers, which use toner (same issue as `pt` `impressora`, `words-pt.csv:174`) | Rewrite: «Puts text or images from your screen onto paper» |
| 189 | Sports | `skiing` | Glide down snowy slopes on two long boards | Optional polish: slightly quirky wording ("boards" suggests snowboard) | «Glide down snowy slopes on two long narrow planks» |
| 235 | Music | `double bass` | Huge string instrument played standing up | Optional polish: also played seated on a stool in orchestras | «Tallest bowed string instrument of the orchestra» |

Also review `artificial intelligence` (22L/23C) and `beauty and the beast` (17L/20C) once
MAX-20 settles the length limit.

### Known accepted test limit (MAX-14 review)

`test/forka/words/catalog_test.exs` maps `"medium" => ["media"]` in `@en_irregular_plurals`
and checks both directions (`leaks_answer?/3`). As a result, the test rejects a clue for
`social media` containing `"medium"` or `"medium-sized"`, even though `"medium-sized"` does
not reveal the answer. The current clue (`"Where you post photos and follow friends online"`)
avoids the word and passes.

## 5. How to check new contributions

1. Follow the seven clue rules and language specifics in [`docs/word-clues.md`](word-clues.md)
   (American spelling and ASCII-only answers/clues for English; everyday pt-BR for
   Portuguese; no commas, no final period, max 60 chars, no banned openings).
2. Run the catalog test (requires a running PostgreSQL server, because the `test` alias in
   `mix.exs` runs `ecto.create --quiet` and `ecto.migrate --quiet` before ExUnit even though
   this test module only reads the CSV files):

   ```sh
   mix test test/forka/words/catalog_test.exs
   ```

   Currently **19 tests, 0 failures** (7 checks × 2 languages + 5 clue-rule regression tests).
3. Review manually for what `catalog_test.exs` does **not** catch:
   - **Factual accuracy** of the clue (e.g. `castelo rá-tim-bum`, `impressora`, `printer`, `chip`).
   - **Ambiguity or overlap** between answers in the same category (e.g. `monitor` vs
     `computador`).
   - **Relatives and non-prefix leaks** (e.g. `cor de ouro` → `dourado`), and all
     singular/plural leaks in Portuguese (`number_forms/2` is English-only today).
   - **Dictionary-style definitions** (rule 3), grammar, awkwardness from dropping commas,
     and natural everyday phrasing / spelling (pt-BR vs pt-PT, US vs UK English).
   - **Family-table safety** (rule 6): profanity, politics, religion, living people, brands.
   - **Length limit** (18-letter target is not enforced by `catalog_test.exs` or
     `Forka.WordText`).
   - **Database drift:** the test reads the CSV files, not the database. Remember that
     `Forka.Words.import_words/1` is additive and `Forka.Release.seed_words/0` only fills an
     empty `words` table.
