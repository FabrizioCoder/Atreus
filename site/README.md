# Atreus product site

The product site for [#67](https://github.com/FabrizioCoder/Atreus/issues/67). It is plain static
HTML and CSS with no build step: a landing page, the commands, the privacy policy and the terms,
with the Riot legal notice in every footer.

| File | What |
|---|---|
| `index.html` | Landing page |
| `commands.html` | Every command, from the English catalog's `cmd.*.description` |
| `privacy.html` | Privacy policy, the public form of [docs/privacy.md](../docs/privacy.md) |
| `terms.html` | Terms of use |
| `style.css` | The card system's colors and type ([render/theme.v](../render/theme.v)) |
| `fonts/` | Space Grotesk and JetBrains Mono, from [render/fonts](../render/fonts) cut to the Latin alphabets, with their licenses |
| `img/` | Cards rendered by `make previews`, as WebP |

**Before publishing** (the owner, [docs/launch.md](../docs/launch.md)):

1. Have the privacy policy and the terms read by whoever answers for the product. They are a
   starting point written from what the code does, not legal advice. Add a contact email and,
   if needed, the governing law.
2. The "Add to Discord" button in `index.html` is the public invite: publish it only once the
   launch checklist is done. What it asks for is set in Discord
   ([docs/configuration.md](../docs/configuration.md#permissions)).
3. Publish it with `tools/publish_site.sh` ([docs/operations.md](../docs/operations.md#the-website)).
   Then set `ATREUS_WEBSITE` to its URL, so `/about` links it, and use the same URL in the Riot and
   Discord registrations.

The pages load nothing from other sites, so no one else learns who visits; `web/site_test.v` checks
it. To make the fonts again, with `pip install fonttools brotli`, for each file:

```sh
python3 -m fontTools.subset render/fonts/SpaceGrotesk-Bold.ttf --flavor=woff2 --layout-features='*' \
	--unicodes='U+0000-024F,U+1E00-1EFF,U+2000-206F,U+2070-209F,U+20A0-20CF,U+2100-214F,U+2190-21FF,U+2212,U+2215,U+FEFF,U+FFFD' \
	--output-file=site/fonts/SpaceGrotesk-Bold.woff2
```

When commands or stored data change, update `commands.html` or `privacy.html` in the same pull
request as `docs/commands.md` or `docs/privacy.md`.
