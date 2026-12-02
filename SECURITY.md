# Security policy

## Reporting a vulnerability

Please **do not open a public issue** for security problems. Use GitHub's private vulnerability reporting ("Security" tab, "Report a vulnerability") on this repository.

Include what you found, how to reproduce it and the impact you expect. You will get an acknowledgement as soon as the maintainers can respond.

## Scope

In scope: the bot, the worker, deployment files and anything that handles tokens, API keys, user data or Discord and Riot credentials.

## Secrets

- Discord tokens and Riot API keys live only in the environment or a secret manager, never in the repository, issues or logs.
- If a key or token is exposed anywhere, treat it as compromised: rotate it first, then report it.
