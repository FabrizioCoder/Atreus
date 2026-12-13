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
| `img/` | Cards rendered by `make previews`, as WebP |

**Before publishing** (the owner, [docs/launch.md](../docs/launch.md)):

1. Have the privacy policy and the terms read by whoever answers for the product. They are a
   starting point written from what the code does, not legal advice. Add a contact email and,
   if needed, the governing law.
2. Replace the "Invite: coming soon" button in `index.html` with the invite link once the
   launch checklist is done.
3. Publish it: `cmd/web` serves this folder ([docs/operations.md](../docs/operations.md#the-website))
   and needs an HTTPS proxy in front. Any static host works too, such as GitHub Pages. Then set
   `ATREUS_WEBSITE` to its URL, so `/about` links it, and use the same URL in the Riot and
   Discord registrations.

When commands or stored data change, update `commands.html` or `privacy.html` in the same pull
request as `docs/commands.md` or `docs/privacy.md`.
