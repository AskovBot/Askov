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
GITHUB_TOKEN=ghp_... WEBHOOK_SECRET=... PORT=3000 npm start
```

Environment variables:

| Variable | Required | Description |
| --- | --- | --- |
| `GITHUB_TOKEN` | Yes | Personal access token (or app token) with access to the repositories the bot should work in. |
| `WEBHOOK_SECRET` | No, recommended | Secret configured on the GitHub webhook. Without it, webhook signatures are not verified. |
| `PORT` | No | Port the server listens on. Default: `3000`. |

The server listens on:

- `GET /` — a small status document.
- `POST /webhooks/github` — the GitHub webhook endpoint.

## Add Askov to a repository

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
