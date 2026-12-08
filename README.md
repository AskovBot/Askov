# Askov

Askov is a GitHub automation bot. Add it to a repository and it answers
commands in issues and pull requests, and scaffolds code into the repository.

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
- Reads per-repository configuration from `askov.yml` (see
  [askov-config](https://github.com/AskovBot/askov-config)). When the file
  does not exist, built-in defaults are used.
- Verifies webhook signatures with HMAC-SHA256 when a webhook secret is set.
- Authenticates to GitHub either as a GitHub App (recommended) or with a
  personal access token (see [Authentication](#authentication)).

The bot runs on Node.js with no runtime dependencies — the GitHub API is
called with the built-in `fetch`.

## Install

Requires Node.js 20 or newer.

```sh
npm install
npm run build
```

## Run

```sh
ASKOV_APP_ID=... ASKOV_PRIVATE_KEY=... ASKOV_INSTALLATION_ID=... WEBHOOK_SECRET=... PORT=3000 npm start
```

Environment variables:

| Variable | Required | Description |
| --- | --- | --- |
| `ASKOV_APP_ID` | For GitHub App mode | ID of the GitHub App. |
| `ASKOV_PRIVATE_KEY` | For GitHub App mode | Private key of the GitHub App: the `.pem` contents, or the path of the `.pem` file. Never commit it to a repository. |
| `ASKOV_INSTALLATION_ID` | For GitHub App mode | Installation ID of the GitHub App. |
| `GITHUB_TOKEN` | Only when App mode is not used | Personal access token with access to the repositories the bot should work in. |
| `WEBHOOK_SECRET` | No, recommended | Secret configured on the GitHub webhook. Without it, webhook signatures are not verified. |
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

1. Register the App on GitHub (another agent is doing this; the install
   URL will be `https://github.com/apps/askovbot/installations/new`).
   The App needs these repository permissions: Issues (read and write),
   Pull requests (read and write), Contents (read and write), Metadata
   (read). Subscribe it to the `issue_comment`, `issues` and
   `pull_request` events.
2. Install the App on the repositories Askov should work in.
3. Set `ASKOV_APP_ID`, `ASKOV_PRIVATE_KEY` and `ASKOV_INSTALLATION_ID`
   on the server. `ASKOV_PRIVATE_KEY` accepts the `.pem` contents
   (newlines may be escaped as `\n`) or the path of the `.pem` file.
   Keep the private key out of every repository and out of version
   control.
4. Configure the webhook on the App with the payload URL
   `https://your-host/webhooks/github`, content type `application/json`,
   and the same secret as `WEBHOOK_SECRET`.

### Personal access token

Set `GITHUB_TOKEN` to a personal access token of an account with Write
access to the repositories the bot should work in. Nothing else changes:
commands, configuration and the webhook work the same way.

## Add Askov to a repository

### With the GitHub App

1. Deploy this server somewhere reachable from GitHub (any host that runs
   Node.js) and note its public URL.
2. Install the App on the repository at
   `https://github.com/apps/askovbot/installations/new`.
3. The App's webhook is already configured on the App itself; no
   per-repository webhook is needed.
4. Optional: add an `askov.yml` file at the repository root or at
   `.github/askov.yml` to configure the bot. The format, the field list and
   ready-made presets live in the
   [askov-config](https://github.com/AskovBot/askov-config) repository.
5. Write `@askovbot help` in an issue comment to check that it answers.

### With a personal access token

1. Deploy this server somewhere reachable from GitHub (any host that runs
   Node.js) and note its public URL.
2. In the repository, go to Settings → Webhooks → Add webhook:
   - Payload URL: `https://your-host/webhooks/github`
   - Content type: `application/json`
   - Secret: the same value as `WEBHOOK_SECRET`
   - Events: select "Issue comments" (and "Ping" is sent automatically).
3. Make sure the `GITHUB_TOKEN` account has access to the repository
   (for example, add it as a collaborator with Write access).
4. Optional: add an `askov.yml` file at the repository root or at
   `.github/askov.yml` to configure the bot. The format, the field list and
   ready-made presets live in the
   [askov-config](https://github.com/AskovBot/askov-config) repository.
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

## Development

```sh
npm run typecheck   # tsc --noEmit
npm run build       # compile to dist/ and copy the scaffold templates
npm test            # build + run the test suite (node:test)
npm run dev         # build and start the server
```

## Website

- https://github.com/AskovBot/Askov-website
- https://askov-website.vercel.app
- https://askovbot.github.io/Askov-website/

## License

MIT — see [LICENSE](LICENSE).
