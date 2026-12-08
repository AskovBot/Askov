# Askov

Askov is a GitHub automation bot. Add it to a repository and it answers
commands in issues and pull requests, and scaffolds code into the repository.

This is the Ruby implementation, using only the Ruby standard library
(TCPServer, Net::HTTP, OpenSSL, Psych, Minitest). No gems are required.

## What it does

- Listens for GitHub webhook events (`ping` and `issue_comment`).
- Answers these commands when someone writes `@askovbot` in an issue or
  pull request comment:
  - `@askovbot help` — list the available commands.
  - `@askovbot scaffold api` — generate a small TypeScript REST API in the
    repository (files under the configured directory).
  - `@askovbot scaffold site` — generate a small static website in the
    repository.
  - `@askovbot scaffold python-api` — generate a small Python REST API
    (standard library only) in the repository.
  - `@askovbot label <name>` — add a label to the issue or pull request.
  - `@askovbot close` — close the issue or pull request.
  - `@askovbot summary` — summarize the issue or pull request (state,
    labels, participants, comment count).
  - `@askovbot triage` — apply labels from the issue title and body using
    the `triage` keyword map in `askov.yml`.
- Reads per-repository configuration from `askov.yml`. When the file
  does not exist, built-in defaults are used.
- Verifies webhook signatures with HMAC-SHA256 when a webhook secret is set.
- Authenticates to GitHub either as a GitHub App (recommended) or with a
  personal access token (see [Authentication](#authentication)).

## Install

Requires Ruby 3.2 or newer. No gems to install.

```sh
ruby -c lib/askov.rb
```

## Run

The bot needs nothing but the environment variables below: it works
through the GitHub API, authenticating with the GitHub App ID, private
key and installation ID (or with a personal access token), and answering
the webhook events GitHub sends it. No other service or provider is
involved.

```sh
ASKOV_APP_ID=... ASKOV_PRIVATE_KEY=... ASKOV_INSTALLATION_ID=... WEBHOOK_SECRET=... PORT=3000 ruby bin/askov
```

Environment variables:

| Variable | Required | Description |
| --- | --- | --- |
| `ASKOV_APP_ID` | For GitHub App mode | ID of the GitHub App. |
| `ASKOV_PRIVATE_KEY` | For GitHub App mode | Private key of the GitHub App: the `.pem` contents, or the path of the `.pem` file. Never commit it to a repository. |
| `ASKOV_INSTALLATION_ID` | For GitHub App mode | Installation ID of the GitHub App. |
| `GITHUB_TOKEN` | Only when App mode is not used | Personal access token with access to the repositories the bot should work in. |
| `WEBHOOK_SECRET` | No, recommended | Secret configured on the GitHub webhook. Without it, webhook signatures are not verified. |
| `OPENROUTER_API_KEY` | No, for the install analysis | API key for OpenRouter. Without it, the install analysis is skipped and the bot keeps working. Never commit it to a repository. |
| `OPENROUTER_MODEL` | No | Model used for the install analysis on OpenRouter. Default: `openai/gpt-4o-mini`. |
| `PORT` | No | Port the server listens on. Default: `3000`. |

The server listens on:

- `GET /` — a small status document.
- `POST /webhooks/github` — the GitHub webhook endpoint.

## Authentication

Askov has two ways to authenticate to the GitHub API. GitHub App mode
wins when `ASKOV_APP_ID`, `ASKOV_PRIVATE_KEY` and
`ASKOV_INSTALLATION_ID` are all set; otherwise the bot falls back to the
personal access token in `GITHUB_TOKEN`.

### GitHub App (recommended)

The bot runs as a GitHub App, so it acts with the App's own identity and
permissions instead of a personal account, and its installation token is
short-lived (one hour) and refreshed automatically.

The Askov GitHub App is already registered as
[AskovBot](https://github.com/apps/askovbot) (App ID `6113637`); install
it at `https://github.com/apps/askovbot/installations/new`.
The App needs these repository permissions:

- Issues: read and write
- Pull requests: read and write
- Contents: read and write
- Metadata: read

Subscribe it to the `issue_comment`, `issues` and `pull_request`
events.

1. Install the App on the repositories Askov should work in.
2. Set `ASKOV_APP_ID`, `ASKOV_PRIVATE_KEY` and `ASKOV_INSTALLATION_ID`
   on the server. `ASKOV_PRIVATE_KEY` accepts the `.pem` contents
   (newlines may be escaped as `\n`) or the path of the `.pem` file.
   Keep the private key out of every repository and out of version
   control.
3. Configure the webhook on the App with the payload URL of the bot
   (the public URL where it listens, with the path `/webhooks/github`),
   content type `application/json`, and the same secret as
   `WEBHOOK_SECRET`.

### Personal access token

Set `GITHUB_TOKEN` to a personal access token of an account with Write
access to the repositories the bot should work in. Nothing else changes:
commands, configuration and the webhook work the same way.

## Add Askov to a repository

### With the GitHub App

1. Start the bot with the GitHub App variables set (see Run). The bot
   lives on the GitHub API: it authenticates with `ASKOV_APP_ID`,
   `ASKOV_PRIVATE_KEY` and `ASKOV_INSTALLATION_ID`, and the App sends
   it the webhook events. No other hosting is needed.
2. Install the App on the repository at
   `https://github.com/apps/askovbot/installations/new`.
3. The App's webhook is already configured on the App itself; no
   per-repository webhook is needed.
4. When the App is installed, Askov reads the repository and asks
   OpenRouter for a project analysis, kept as project context (see
   [Install analysis](#install-analysis-openrouter)). This needs
   `OPENROUTER_API_KEY` set where the bot runs; without it, the
   analysis is skipped.
4. Optional: add an `askov.yml` file at the repository root or at
   `.github/askov.yml` to configure the bot.
5. Write `@askovbot help` in an issue comment to check that it answers.

### With a personal access token

1. Start the bot with `GITHUB_TOKEN` and `WEBHOOK_SECRET` set (see Run).
2. In the repository, go to Settings → Webhooks → Add webhook:
   - Payload URL: the public URL where the bot listens, with the path
     `/webhooks/github`
   - Content type: `application/json`
   - Secret: the same value as `WEBHOOK_SECRET`
   - Events: select "Issue comments" (and "Ping" is sent automatically).
3. Make sure the `GITHUB_TOKEN` account has access to the repository
   (for example, add it as a collaborator with Write access).
4. Optional: add an `askov.yml` file at the repository root or at
   `.github/askov.yml` to configure the bot.
5. Write `@askovbot help` in an issue comment to check that it answers.

## Commands

Commands are enabled or disabled per repository through `askov.yml`
(`commands.help`, `commands.scaffold`, `commands.label`, `commands.close`,
`commands.summary`, `commands.triage`). A disabled command gets a short
reply saying so.

## Triage

The `triage` command reads the issue title and body and applies labels
for the keywords found there, using the `triage` map in `askov.yml`:

```yaml
triage:
  bug: bug
  erro: bug
  docs: documentation
```

Keywords are matched case-insensitively. A label that is already on the
issue is reported, not applied twice. When no `triage` map is configured,
the command replies explaining how to add one.

## Install analysis (OpenRouter)

When the App is installed on a repository, GitHub sends an
`installation` event with the action `created`. Askov then:

1. Reads the full repository tree through the GitHub API: every text
   file, up to 100 KB per file and 1 MB in total. Binary files,
   `node_modules`, `.git`, `vendor`, `dist`, `build` and similar
   generated directories, lock files and minified files are skipped.
2. Sends that overview to OpenRouter chat completions
   (`https://openrouter.ai/api/v1/chat/completions`) asking for a
   project analysis: what the project does, the main technologies, the
   structure, the entry points and notable patterns.
3. Keeps the analysis as project context, in memory, associated with
   the repository and the installation. The `@askovbot summary` command
   includes a short excerpt of it, and the read is recorded in the
   server log.

The API key comes from `OPENROUTER_API_KEY` (never hardcode it) and the
model from `OPENROUTER_MODEL` (default `openai/gpt-4o-mini`). Without
the key, the analysis is skipped and logged, and the bot keeps working
normally.

## Development

```sh
ruby -c lib/askov.rb                                   # syntax check
ruby -Ilib -Itest test/run_tests.rb                    # run the test suite
ruby bin/askov --help                                  # usage
```

## Website

- https://github.com/AskovBot/Askov-website
- https://askov-website.vercel.app
- https://askovbot.github.io/Askov-website/

## License

GPL-3.0 — see [LICENSE](LICENSE).
