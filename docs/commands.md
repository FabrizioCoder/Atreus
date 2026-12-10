# Writing commands

How a command answers, fails and speaks the user's language. The code is in `commands/`.

## Answering

- Every message goes through `commands.reply` or `commands.edit` (`commands/safe.v`), which set
  `allowed_mentions` to ping nobody unless the command names the users. `mentions_test.v` fails
  when code calls `ctx.write`, `edit_response` or `followup` directly (#12).
- A command that calls Riot, the database or anything slower than a cache read uses
  `app.deferred` (#10). It defers at once, so Discord's 3 second limit never applies, runs the
  work on its own thread and edits the deferral with what the work returns:

```v
fn (p Profile) run(mut ctx veyfert.CommandContext) ! {
	id := p.riot_id
	p.app.deferred(mut ctx, 'profile', false, fn [id] (tr i18n.Translator) !veyfert.MessageOptions {
		account := riot_lookup(id)! // may take seconds
		return veyfert.MessageOptions{ content: tr.t('profile.title', { 'name': account.name }) }
	})!
}
```

| After | The user sees | Setting |
|---|---|---|
| 0 s | Discord's "thinking" state | — |
| `soft` | `error.slow`: still working, Riot is slow | `Deadlines.soft`, 8 s |
| `hard` | `error.timeout`, and the work's late result is dropped | `Deadlines.hard`, 30 s |

The work never touches the interaction, so it cannot answer twice or leave it unanswered.
Every outcome counts in `commands_total{command,outcome}` and `command_seconds`.

## Failing

| Error | The user sees |
|---|---|
| `input.InputError` | What to fix, from `input.<problem>` |
| `commands.UserError{key, args}` | That catalog entry |
| Anything else | `error.generic_ref` with a request id; the error itself is only logged |

`commands.install_defaults` replaces veyfert's English answers for bad options, guard denials,
missing permissions and failed commands with these, all private (#11).

## Cooldowns

`commands.cooldown(app, uses, per)` is a guard field like `veyfert.cooldown`, but it counts in
the shared store, so a user who switches shards does not get a fresh allowance. If the store is
down it lets the command run. Guards of our own deny with `commands.deny_key(key, args)` so the
reason is translated.

## Text

Names, descriptions, option names and choices come from `cmd.<command>.*` in the catalogs
(`i18n/locales/`); the English text in `@[veyfert.Declare]` must equal the `en` catalog, which
`testing_test.v` checks. The user's language is resolved as described in the
[architecture overview](architecture.md). Formatting rules for the text itself are in
[style.md](style.md).
