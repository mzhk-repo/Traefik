# Traefik

Окремий Docker-стек для `Traefik` (ingress reverse proxy) для DSpace.

## Архітектура трафіку

`Cloudflare Tunnel -> Traefik -> dspace-angular / dspace`

The Swarm service joins `proxy-net` for existing backends, external `tunnel-net` for cloudflared, and external `drupal-net` for Drupal staging. The HTTP entrypoint is not published on the host; cloudflared reaches `http://traefik:80` over `tunnel-net`. The Swarm deploy orchestrator discovers the transit network subnet and adds it to the existing forwarded-header trust range. Set `TUNNEL_NET_NAME` and `DRUPAL_STG_INGRESS_NETWORK` consistently when using different names; both networks must exist before deployment.

## OpenCloud integration

OpenCloud must join the same external overlay network and expose its Swarm service
to the Traefik provider using service labels. Route its hostname through Cloudflare
Tunnel to `http://traefik:80`; TLS terminates at Cloudflare, so the `web` router
itself uses HTTP. The OpenCloud backend protocol and its certificate trust must
be configured consistently with the service. Do not attach a buffering middleware
to its router: TUS upload chunks need to stream through Traefik.

The shared `web` entrypoint allows five minutes to read each complete request,
including its body. This affects every service on that entrypoint. The default
backend forwarding timeouts remain unchanged: connection 30 seconds, response
headers unlimited, idle connection 90 seconds. Verify OpenCloud uploads and
existing services after deployment; Cloudflare may impose additional request
size and timeout limits.

## Швидкий старт

```bash
cp .env.example .env
# відредагуй домен/доступ до dashboard при потребі
# за потреби онови CSP для зовнішніх інтеграцій, напр. Matomo, через CSP_REPORT_ONLY_POLICY

docker compose up -d
docker compose ps
```

## Вимоги

- Мережа `proxy-net` повинна існувати (створюється DSpace-стеком).
- Контейнери DSpace (`dspace`, `dspace-angular`) мають бути у тій же мережі `proxy-net`.

## Логи

Traefik пише service log і access log у `${VOL_LOGS_PATH}/traefik`.

Access log не збирає всі успішні запити. За замовчуванням логуються тільки:
- HTTP `5xx`;
- запити з retry attempts;
- запити довші за `TRAEFIK_ACCESSLOG_MIN_DURATION` (`5s` за замовчуванням).

Дефолтний фільтр status code: `TRAEFIK_ACCESSLOG_STATUS_CODES=500-599`.

Під час Swarm deploy `scripts/install-logrotate.sh` встановлює host logrotate policy для `${VOL_LOGS_PATH}/traefik/*.log` у `/etc/logrotate.d/traefik`. Дефолт: `su root root`, `daily`, `maxsize 100M`, `rotate 14`, `compress`, `copytruncate`.

## Перевірка

```bash
docker run --rm --network proxy-net curlimages/curl:latest \
  -H 'Host: <DSPACE_HOSTNAME>' http://traefik/

docker run --rm --network proxy-net curlimages/curl:latest \
  -H 'Host: <DSPACE_HOSTNAME>' http://traefik/server/api/core/sites
```

Очікування: HTTP `200` для UI і API.

## Traefik Dashboard через Cloudflare Zero Trust (Azure AD)

У цьому стеку локальний `basic auth` для dashboard вимкнено — автентифікація має виконуватись у Cloudflare Access.

1. У Cloudflare Zero Trust додай **Access Application** (Self-hosted) для домену dashboard:
	- Domain: `traefik.pinokew.buzz` (або значення `TRAEFIK_DASHBOARD_HOST`)
	- Policy: `Allow` для Azure AD identity provider (потрібні групи/користувачі)
2. У Tunnel (`Public Hostname`) налаштуй маршрут на Traefik:
	- Hostname: `traefik.pinokew.buzz`
	- Service: `http://traefik:80`
	- `HTTP Host Header`: `traefik.pinokew.buzz`
3. Перезапусти стек:

```bash
docker compose up -d
```

Після цього вхід у dashboard буде через Cloudflare Access (Azure AD), без локального логіна Traefik.
