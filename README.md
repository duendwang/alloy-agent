# Alloy log shipper (VPS -> central Loki)

Containerized Grafana Alloy that ships every server's **systemd journal** and **all Docker container logs** to the
central Loki on the logging server, viewable in Grafana.
The files are identical on every server; only `.env` differs.

## Labels (how to tell where a line came from)

| label | value |
|---|---|
| `job` | always `vps` (router/AP syslog uses `job="syslog"` / `"syslog-udp"`) |
| `host` | `HOST_NAME` from `.env` (e.g. `my-server`) |
| `source` | `journal` or `docker` |
| `unit` | journal only: systemd unit (`ssh.service`, `docker.service`), or the syslog identifier (`kernel`, `sudo`) for unit-less lines |
| `level` | journal only: priority keyword (`info`, `warning`, `err`...) |
| `container`, `compose_project`, `compose_service`, `stream` | docker only |

No container IDs are used as labels. Note: in the syslog streams `host` is the device hostname and `source` is
"hostname (ip)"; always add `job="vps"` or `job=~"syslog.*"` to a query.

## Grafana (Explore -> Loki) examples

```
{job="vps", host="my-server"}                                     # everything from one server
{job="vps", host="my-server", source="docker", container="traefik-traefik-1"}
{job="vps", host="my-server", compose_project="mailman3"}         # every container of one compose stack
{job="vps", compose_service="traefik"} |= "error"                 # one service on all servers
{job="vps", host="logging-server", source="journal", unit="ssh.service"} |= "Accepted"
{job="vps", source="journal", unit="sudo"}                        # sudo use on all servers
{job="vps", source="journal", level=~"err|crit|alert|emerg"}
sum by (host, source) (count_over_time({job="vps"}[5m]))          # volume per server
```

## Transport

- Remote servers push to `https://<GRAFANA_HOST>/loki/api/v1/push` (Traefik on the logging server, Let's Encrypt,
  basic auth). Only that exact path is routed to Loki; everything else on the host goes to Grafana.
- The logging server's own agent pushes to `http://loki:3100/loki/api/v1/push` over the Loki compose network
  (`LOKI_NETWORK` / `LOKI_NETWORK_EXTERNAL=true` in `.env`; see `.env.example`).
- Credentials: `LOKI_PUSH_USER` / `LOKI_PUSH_PASSWORD` live in the logging server's logging-stack `.env` (with the bcrypt
  `LOKI_PUSH_HTPASSWD` Traefik uses) and are copied into each server's `alloy/.env` (chmod 600). Never commit them.

## Docker API

Uses the host's read-only socket-proxy (`tcp://socket-proxy:2375` on the `socket-proxy` network), not the Docker socket.
The proxy needs `CONTAINERS=1`, `EVENTS=1`, `NETWORKS=1` (discovery lists networks), `POST=0`.

## Setup on a new server

1. Docker, the docker user and the socket-proxy stack must already exist.
2. Copy this folder to the install directory (default `/home/docker/docker/alloy`, owner docker), `cp .env.example .env`, `chmod 600 .env`, fill in
   (`id -u docker`, `id -g docker`, `getent group systemd-journal`). `mkdir data` (owner docker).
3. `sudo -u docker -H sh -c 'cd /home/docker/docker/alloy && docker compose config -q && docker compose up -d'`
4. Check: `sudo -u docker -H docker logs --tail 50 alloy-alloy-1` (only warnings/errors are logged), then the Grafana queries above.

Or from a machine that can SSH to both the target and the logging host: set `LOKI_HOST_SSH` (env or a local `.env`; see `.env.example`) and run `scripts/deploy.sh <ssh-alias>`. Use `scripts/deploy.sh <logging-host-ssh-alias> local` when installing on the Loki host itself.

## Notes

- Journal must be persistent (`/var/log/journal` exists); otherwise only `/run/log/journal` since boot is read.
- First start: Docker returns each container's full history; lines older than `MAX_LOG_AGE` (12h) are dropped.
- The socket-proxy's successful GET lines are dropped (it logs every Docker API call); denied/failed ones are kept.
- If Loki/DNS is unreachable, Alloy retries (backoff up to 5 min, 20 tries) and reading pauses meanwhile.
