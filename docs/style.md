# Docs and text style

## Documentation
- English, plain and short. Lead with what the reader needs to do or decide; explain why after.
- One topic per file. Every file under `docs/` is linked from [the index](README.md)
  (`tools/check_docs.vsh` checks it, with every relative link).
- Present tense, active voice: "the worker polls", not "the worker will be polling".
- Code, commands, paths, environment variables and identifiers in backticks.
- Tables for reference material (options, variables, endpoints); prose for reasoning.
- Link issues as `[#12](https://github.com/FabrizioCoder/Atreus/issues/12)` when they explain
  a decision. Architecture changes go into an ADR in `docs/adr/` first.
- Never paste tokens, keys, real Riot IDs or Discord IDs of real people. Use sample data.

## Code comments
- Every public function, struct and const has a comment that starts with its name and says what
  it does and anything surprising about it.
- Comments explain why, not what the next line does.

## User-facing text (the bot's replies)
- Never in code: every string a user can see lives in the catalogs in `i18n/locales/` (es and
  en), including command names and descriptions. `i18n_test.v` fails when a key, placeholder or
  plural form is missing in one language.
- Spanish is neutral Latin American Spanish ("tú", "partida", "inténtalo"), readable in Spain.
- Short sentences, no blame ("That Riot ID wasn't found", not "You typed a wrong Riot ID"), and
  always the next step ("Check the spelling and the #tag").
- Numbers through the translator (`tr.int`, `tr.decimal`, `tr.percent`), never `.str()`.
- Riot's own terms stay as players know them: LP, KDA, CS, Flex, ARAM.
