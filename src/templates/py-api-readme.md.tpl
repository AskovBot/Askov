# {{NAME}}

A small Python REST API using only the standard library (no dependencies to install).

## Run

```sh
python3 main.py
```

The API listens on `PORT` (default 3000). Python 3.8 or newer is required.

## Endpoints

- `GET /` — service name and status.
- `GET /api/health` — health check with uptime.
- `GET /hello/<name>` — a greeting for `<name>`.
