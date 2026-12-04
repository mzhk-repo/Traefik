# CHANGELOG 2026 VOL 01

Статус: `active`
Відкрито: `2026-04-19`
Контекст: продовження Фази 8.


# 2026-04-17 — ROADMAP Phase 8 rewritten: CI/CD Integration with SOPS decrypt in GitHub Actions + per-repo orchestration scripts

- **Context:** На основі детального аналізу requirement-ів для Фази 8 (voir Phase 8 CI/CD flow) потрібно було переписати ROADMAP Фаза 8, щоб явно описати архітектуру: спільний SOPS age key у GitHub Environment Secrets, дешифрування env.dev.enc/env.prod.enc в CI runtime в-memory, Ansible playbook --tags secrets для Docker Secrets, per-repo orchestration скрипти як місце для app-specific логіки, та ранбуки як source of truth для manual ops.
- **Change:** Повністю переписано розділ "## Фаза 8 — CI/CD Integration (Shared GitHub Actions Workflow)" у `docs/ROADMAP.md` з наступними деталями:
  - **Архітектурні принципи:** 5 пунктів про розподіл відповідально (runbooks + CI automation, SOPS key scoping, Environment Secrets для dev/prod розділення, per-repo scripts vs shared workflow orchestration)
  - **8.1 GitHub Environment Secrets:** явна таблиця з dev + prod Environment mappings (SOPS_AGE_KEY як спільний, SERVER_HOST як різний)
  - **8.2 Shared Workflow Enhancement:** new bash код для SOPS install + decrypt step, Ansible checkout, per-repo orchestration script invocation через SSH, cleanup step для rm /tmp/env.decrypted
  - **8.3 Per-Repo Orchestration Script:** детальний template bash-скрипт (git fetch/checkout, Ansible --tags secrets invocation, docker compose config + stack deploy, force service update, smoke-check, cleanup)
  - **8.4 Per-Repo main.yml:** YAML приклад з `use_ansible: true` і параметрами для dev/prod jobs
  - **8.5 Ansible Playbook:** примітка що `playbooks/swarm.yml --tags secrets` вже готова (no changes)
  - **8.6 Documentation: docs/CI-CD.md:** нова документація (須創 в Фазі 8)
  - **Залежності, ризики, DoD, чекліст:** узгоджено з узгодженими вимогами (БЕЗ apt update/upgrade, force redeploy як per-repo logic, no duplication runbooks-CI)
- **Verification:** Оновлений ROADMAP містить: явну diff від попередньої версії (более коротке описання SOPS流 у старій версії), детальні YAML/bash приклади для CI integraton, посилання на per-repo orchestration як місце для app-specific деплою-логіки, 5 архітектурних принципів, явні GitHub UI steps та per-repo поточання.
- **Docs:** Оновлено також таблицю у розділі "Структура docs/" для явного посилання на `CI-CD.md` (Фаза 8) із деталізованим описом flow.
- **Notes:** Це чисто планова/документаційна зміна без інфраструктурних модифікацій; фактична імплементація (Ansible playbook updates, shared-ci-cd.yml rewrite, per-repo script creation) залишається на рівні Фази 8 under DoD execution notes.


# 2026-05-07 — Versioned Docker secret renderer for Traefik Swarm env payload

- **Context:** Для Swarm-деплою Traefik потрібно створювати immutable Docker secret для runtime env payload з hash-based назвою, щоб зміна env payload змінювала Swarm service spec і гарантовано підхоплювалася під час `docker stack deploy`.
- **Change:** Додано `scripts/render-versioned-env-secret.sh` за аналогією з DSpace-реалізацією, але адаптовано під Traefik: рендериться `TRAEFIK_APP_ENV_PAYLOAD_SECRET_NAME`, generated key виключається з payload, назва secret формується як `traefik_app_env_payload_<sha256:12>`, підтримано `--env-file`, `--write-env-file`, `--print-export` і fallback на `.env` тільки для локального dev.
- **Change:** `scripts/deploy-orchestrator-swarm.sh` тепер перед `docker compose config` створює versioned env secret, пише згенеровану назву у тимчасову копію env-файлу та передає саме її у deploy-adjacent scripts і `docker compose --env-file`; тимчасові файли прибираються через `trap`.
- **Verification:** Виконано `bash -n` для нового renderer і swarm-оркестратора. Додатково виконано mock-тести без реального Docker daemon: перевірено відповідність hash у secret name фактичному payload, зміну hash після зміни env, виключення `TRAEFIK_APP_ENV_PAYLOAD_SECRET_NAME` з payload і передачу rendered env у `docker compose`.


# 2026-05-10 — Removed Traefik host-published 8080 entrypoint

- **Context:** Traefik використовується як reverse proxy за Cloudflare Tunnel, а зовнішній доступ має проходити через tunnel, не через відкритий host-порт Traefik.
- **Change:** Прибрано `ports` mapping для Traefik з `docker-compose.yml` та Swarm override у `docker-compose.swarm.yml`, щоб HTTP entrypoint `:80` був доступний тільки всередині Docker-мережі.
- **Docs:** Оновлено `README.md`: Cloudflare Tunnel має звертатися до `http://traefik:80` у `proxy-net`, а smoke-check виконується з контейнера в тій самій мережі.


# 2026-05-10 — Traefik access log filtering and host logrotate policy

- **Context:** `/data/Traefik/logs/traefik/access.log` може швидко рости, якщо логувати кожен запит через reverse proxy.
- **Change:** Додано Traefik access log filters: за замовчуванням логуються тільки `500-599`, retry attempts і запити довші за `TRAEFIK_ACCESSLOG_MIN_DURATION` (`5s` default).
- **Change:** Додано `scripts/install-logrotate.sh`, який ідемпотентно встановлює host policy `/etc/logrotate.d/traefik` для `${VOL_LOGS_PATH}/traefik/*.log` з `su root root`, `daily`, `maxsize 100M`, `rotate 14`, `compress`, `copytruncate`.
- **Change:** `scripts/deploy-orchestrator-swarm.sh` запускає `install-logrotate.sh` як deploy-adjacent step після `init-volumes.sh`.
- **Docs:** Оновлено `README.md` і `docs/scripts_runbook.md` з політикою access log/logrotate.


# 2026-05-11 — Traefik Swarm provider labels migration

- **Context:** Для Docker Swarm Traefik має читати routing labels із service labels (`deploy.labels`), а не з top-level container labels.
- **Change:** `docker-compose.yml` Traefik перемкнуто з Docker provider на Swarm provider (`providers.swarm=true`, `providers.swarm.exposedbydefault=false`, `providers.swarm.network=${EXTERNAL_NETWORK}`).
- **Change:** Traefik dashboard labels перенесено у `deploy.labels`.
- **Change:** У сервісних compose-файлах DSpace, KDV Integrator, Koha, Matomo та VictoriaMetrics/Grafana Traefik labels перенесено з top-level `labels` у `deploy.labels`; наявні `networks` блоки та підключення сервісів до Docker-мереж не змінювались.
- **Change:** DSpace router middlewares більше не посилаються на `@docker`, щоб вони резолвились у Swarm provider після переходу Traefik на `providers.swarm`.
- **Verification:** Виконано `docker compose config --quiet` для Traefik і DSpace; `docker compose --env-file .env.example config --quiet` для KDV Integrator і Koha; `docker compose --env-file .env.example config --quiet --no-env-resolution` для Matomo та VictoriaMetrics/Grafana, бо їхні service-level `env_file: .env` файли відсутні у робочих директоріях. Додатково перевірено відсутність top-level `labels`, `@docker` middleware refs і `providers.docker` у змінених compose-файлах.
- **Fix:** Після runtime-перевірки Swarm provider додано explicit dummy service port label для Traefik dashboard/API (`traefik.http.services.traefik.loadbalancer.server.port=8080`), щоб Traefik не відкидав власний service config з помилкою `port is missing`.
- **Fix:** Застарілі `traefik.docker.network` labels замінено на `traefik.swarm.network` у Traefik-managed Swarm compose-файлах без зміни Docker `networks` блоків.

# 2026-11-23 — Prepare shared Traefik entrypoint for OpenCloud uploads

- **Context:** OpenCloud TUS uploads share the existing Cloudflare Tunnel and Traefik `web` entrypoint with other services.
- **Change:** Set the shared entrypoint request read timeout to five minutes and documented the routing, TLS termination, streaming and forwarding timeout assumptions.
- **Verification:** `docker compose config --quiet` passed for the combined Traefik Swarm configuration with placeholder values; `git diff --check` passed. Live acceptance is pending. OpenCloud service labels and network attachment are still required in its repository.

# 2026-11-25 — Remove obsolete timezone file mount

- **Context:** Swarm rejected Traefik tasks after the host upgrade because `/etc/timezone` was absent.
- **Change:** Removed the `/etc/timezone` bind mount; the existing read-only `/etc/localtime` mount remains.
- **Verification:** The host's `/etc/localtime` points to `Europe/Kyiv`. Deployment and runtime acceptance remain pending.

# 2026-12-03 — Add a dedicated cloudflared transit network

- **Context:** Forwarded headers from cloudflared must reach Traefik without trusting the shared backend network.
- **Change:** Connect Swarm Traefik to the external tunnel network; derive its CIDR during orchestrated deployment and add it to the existing forwarded-header trust range.
- **Verification:** Compose rendering and ShellCheck passed; the live service converged and became healthy. Existing DSpace, Grafana and OpenCloud HTTP responses matched their pre-change values.
- **Risks:** Production ingress has one replica. The external tunnel network must exist before later Swarm deployments; retain the existing trusted range until separately reviewed.
- **Rollback:** Restore the previous service specification and revert the network, trust and orchestrator changes after coordinating with cloudflared.

# 2026-12-03 — Add isolated Drupal staging ingress

- **Context:** Drupal staging requires a dedicated trusted Traefik-to-Nginx network.
- **Change:** Connect Swarm Traefik to the external Drupal staging ingress overlay in addition to its existing networks.
- **Verification:** Compose rendering passed; the live Traefik task became healthy and existing DSpace, Grafana and OpenCloud routes retained their baseline HTTP responses.
- **Risks:** The external staging ingress network must exist on later deployments; Traefik has one replica.
- **Rollback:** Detach Traefik from the staging ingress network and revert the compose and documentation changes after coordinating with Drupal staging.

# 2026-12-04 — Move deploy orchestrator temp manifests out of repo with EXIT cleanup

- **Context:** `scripts/deploy-orchestrator-swarm.sh` created temporary `.traefik.env.rendered.*`, `.traefik.stack.raw.*.yml`, and `.traefik.stack.deploy.*.yml` files inside the repository root and used a `RETURN` trap, leaving untracked manifests in the repo on failure (`exit` / `set -e`).
- **Change:** Moved all temporary orchestrator files into a private `mktemp -d` (`chmod 700`) directory outside the repo cleaned up by an `EXIT` trap, added ignore patterns to `.gitignore`, and removed the leftover manifest files from the workspace.
- **Verification:** `bash -n`, `shellcheck`, `ORCHESTRATOR_MODE=noop`, and a simulated `ORCHESTRATOR_MODE=swarm` failure test with custom `TMPDIR` passed with zero leftover files.
