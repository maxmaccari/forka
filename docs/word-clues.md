# Word clues (dicas)

The rule for the `hint` column of the seed catalogs in `priv/repo/seeds/`. Written for
the pt-BR catalog (MAX-11); MAX-14 applies the same rule to English (see "English"
below). A player sees the clue under the word tiles (`.agents/rules/ui-profile.md` §7,
"Word clue").

## The rule

1. **One short phrase:** at most 60 characters, starting with a capital letter, with no
   final period.
2. **Never gives the answer away:** it doesn't contain the answer, any word of the
   answer with 4 or more letters (accents folded, plurals too), or an obvious relative
   of it (`chuva` → `chover`, `sorvete` → `sorveteria`).
3. **Says something about the thing,** not what the dictionary says it is: what it
   does, where you find it, when people use it, a fact everyone knows. Never "Animal
   que…", "Objeto usado para…".
4. **Never opens with** "Estudo", "Que", "Aquele" or "Aquela".
5. **Fair:** a player who knows the word recognises it at once; a player who doesn't
   can still narrow it down. It points to one answer of its category, not to several
   equally (judô and karatê both use a quimono; say the ippon). Too vague is unfair too.
6. **Safe for a family table:** no profanity, politics or religion, no real living
   person, no brand mentioned only to sell. In Filmes e Séries the title is the answer,
   so the clue names a character, a place or the plot, never the title or an actor.
7. **Everyday language** of the catalog (pt-BR for `words-pt.csv`, English for
   `words-en.csv`), with no commas, so the CSV needs no quoting.

`test/forka/words/catalog_test.exs` checks each catalog for rules 1, 4, the "word of the
answer" part of rule 2, the comma of rule 7, that every clue exists and is unique, and
for English that answers and clues are ASCII. Rules 3, 5, 6 and the "relative" part of
rule 2 are for review.

## Good clues

- `tartaruga` → «Carrega a casa nas costas»
- `brigadeiro` → «Docinho de chocolate de toda festa de aniversário»
- `cachoeira` → «Água despencando de uma pedra bem alta»
- `guarda-chuva` → «Abre na hora do temporal»
- `procurando nemo` → «Um pai peixe-palhaço cruza o oceano atrás do filho»
- `pandeiro` → «Pele esticada e platinelas no samba de roda»

## Bad clues, and why

- `gato` → «Felino doméstico»: a dictionary definition (rule 3).
- `pipoca` → «Milho de pipoca estourado»: contains the answer (rule 2).
- `guarda-chuva` → «Abre quando começa a chover»: "chover" is a relative of "chuva" (rule 2).
- `biblioteca` → «Estudo dos livros e lugar de leitura»: opens with "Estudo" (rule 4).
- `ventilador` → «Aquele aparelho que gira e refresca o quarto nas noites de verão»: opens with "Aquele" and runs past 60 characters (rules 1, 4).
- `harry potter` → «Bruxo criado por J. K. Rowling»: names a real living person (rule 6).

## English

The same seven rules apply to `words-en.csv`, with these English specifics:

- **Rule 4 in English: never opens with** "Study", "That", "Which", "A thing" or
  "Something".
- **Rule 6 in English:** in Films and Series the title is the answer, so the clue
  names a character, a place or the plot, never a word of the title or an actor.
- **ASCII only:** answers are lowercase letters a to z with single spaces or single
  hyphens between words (no accents, no apostrophes, no digits: pick another word);
  clues are plain ASCII.
- **Spelling:** American (`color`, `theater`, `kilometers`).
- **Relatives in English** (rule 2): `toast` → `toaster`, `popcorn` → `pops`,
  `french fries` → `fryer`, `sailing` → `sails`, `songwriter` → `writes`.

### Good clues

- `giraffe` → «Has the longest neck on the savanna»
- `bagel` → «Ring of bread boiled before baking»
- `lighthouse` → «Tower by the sea that guides ships at night»
- `umbrella` → «Opens when the rain starts»
- `finding nemo` → «A clownfish dad crosses the ocean after his son»
- `trombone` → «Brass horn with a slide you push and pull»

### Bad clues, and why

- `cat` → «Small domestic feline»: a dictionary definition (rule 3).
- `toast` → «Bread that pops out of the toaster»: "toaster" starts with the answer (rule 2).
- `popcorn` → «Pops in the pan at the movies»: "pops" is a relative of the answer (rule 2).
- `library` → «Study space full of books»: opens with "Study" (rule 4).
- `sailing` → «Something you do with a boat with sails and a mast on windy days»: opens with "Something", runs past 60 characters, and "sails" is a relative (rules 1, 2, 4).
- `harry potter` → «Boy wizard created by J. K. Rowling»: names a real living person (rule 6).
