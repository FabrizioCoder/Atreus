# Image cards

Atreus answers with PNG cards drawn from SVG templates (#15). This page is the kit every card
uses; the design reasons are in [ADR-0003](adr/0003-card-renderer.md) and the issue.

## Pieces

| Code | What it does |
|---|---|
| `render/theme.v` | Color tokens, canvas width, margins, minimum text sizes, height per command |
| `render.Frame` | Background, header (command, page tabs, metadata, Atreus mark), footer (trace, `ATREUS`), and the optional splash with the Atreus cut |
| `render.State` | The 1200 × 360 card for "not found", "no data" and "degraded" (#19) |
| `render.Svg` | An SVG builder that escapes every text it gets |
| `render.Fonts` | Measures text with the embedded fonts: `fit` cuts with an ellipsis, `Face.wrap` breaks lines |
| `render.Renderer` | SVG to PNG through resvg; one per process, safe from several threads |
| `render.Cache` | Rendered pages in Redis, keyed by command, hashed arguments, page, data version and locale |
| `commands.Page`, `app.paged`, `Pager` | Page controls under the image (below) |

A card draws its body between y = 100 and `height - 64`:

```v
mut s := render.Frame{
	command: '/profile'
	tabs:    [tr.t('profile.tab.summary', {}), tr.t('profile.tab.ranked', {})]
	active:  page
	meta:    'LAN · ${tr.t('unit.patch', {'patch': patch})}'
	trace:   '${id} · ${tr.t('trace.riot', {})} · ${time}'
	splash:  assets.splash(champion) // a local file from the Data Dragon store (#20)
}.draw(r)
s.text(render.margin, 200, r.fonts.fit(name, title, 560), title)
img := r.png(s.str())!
```

## Rules

- **Every string that comes from users or Riot goes through `fonts.fit` or `wrap`** with the
  width of its box. SVG does not cut text; an unfitted Riot ID overlaps what is next to it.
  `render_test.v` draws the longest Riot ID (16 + `#` + 5) and long translations.
- **Minimum sizes**: 16 px for mono labels, 18 px for text, on the 1200 px canvas; Discord shows
  cards about 550 px wide. `Svg` records the smallest sizes it drew, and tests assert them.
- **Same height for every page of a command** (`theme.v`), so the message does not jump.
- **Images are local**: a path or a data URI. resvg does not fetch URLs.
- **Coral means going up**, win/loss colors are for match results only, team colors for sides.

## Pages and controls

A paged command registers how it renders a page, answers through `app.deferred`, and returns
`app.page_message`:

```v
app.paged('profile', fn (args string, page int, fresh bool, tr i18n.Translator) !commands.Page {
	// render page `page`; skip caches when `fresh`
})
```

The message is Components v2: a one-line text fallback, the image with its alt text, a select
listing every page, and `◀`, `n / N` (disabled), `▶` and Refresh. A click:

- from anyone but who ran the command gets a private "these controls are not yours" and edits
  nothing;
- after 15 minutes takes the controls away and keeps the image;
- otherwise defers the update and replaces the image. The edit lists the new file as the only
  attachment, since veyfert's edits would keep the old ones
  ([veyfert#4](https://github.com/MARCROCK22/veyfert/issues/4)).

`custom_id` is `pg:<command>:<args hash>:<owner>:<page>:<action>`; the arguments themselves
stay in Redis (`atreus:pages:<command>:<hash>`, 24 h).

## Previews

`make previews` writes every card of the kit in Spanish and English to `bin/previews/`, with
a real splash from Data Dragon. A pull request that changes how a card looks embeds these
images, so reviewers see the result, not just the drawing code. When a command adds its
card, it also adds a case to `tools/card_preview`.

## Performance

`v -prod run tools/render_bench [runs]` renders the kit's cards and prints the percentiles.
`make bench-render` builds it with `-prod` and runs it 200 times.

Measured 2026-12-09 on a 4-core x86-64 machine, scale 1, one card at a time. Two other
builds kept the load average near 7 during the run, so these numbers are pessimistic:

| Card | Size | p50 | p95 | max | PNG |
|---|---|---|---|---|---|
| State card (text and shapes) | 1200 × 360 | 21 ms | 45 ms | 74 ms | 32 KB |
| Frame with splash art and the cut | 1200 × 675 | 209 ms | 340 ms | 387 ms | 132 KB |

An earlier run with the machine idle took 80–90 ms for the splash frame. The cost is almost
all resvg decoding and scaling the 1280 × 755 splash. The PNG encoder takes about 17 ms of a
full card; it uses zlib level 3 with the Up filter.

**SLO.** p95 page render under 300 ms on an idle core, measured with `make bench-render`
before each release. A cached page is a Redis read and costs a few milliseconds, so users
see this time once per page every 15 minutes. If the p95 goes over, the first step is to
store splash art at card size when it is synced (#20). `image-rendering: optimizeSpeed`
cut 43% in a test, but it blurs the art and was not adopted.
