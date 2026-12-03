#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

MODE="${ORCHESTRATOR_MODE:-noop}"
STACK_NAME="${STACK_NAME:-traefik}"
ENV_FILE="${ORCHESTRATOR_ENV_FILE:-/tmp/env.decrypted}"
VERSIONED_ENV_FILE=""

log() {
  printf '[deploy-orchestrator] %s\n' "$*"
}

detect_compose_file() {
  if [[ -f "docker-compose.yaml" ]]; then
    echo "docker-compose.yaml"
  elif [[ -f "docker-compose.yml" ]]; then
    echo "docker-compose.yml"
  else
    echo ""
  fi
}

run_ansible_secrets_if_configured() {
  local infra_repo_path environment inventory_env inventory_path playbook_path

  infra_repo_path="${INFRA_REPO_PATH:-}"
  environment="${ENVIRONMENT_NAME:-}"

  if [[ -z "${infra_repo_path}" ]]; then
    log "INFRA_REPO_PATH is not set; skip ansible secrets refresh"
    return 0
  fi

  if [[ ! -d "${infra_repo_path}" ]]; then
    log "ERROR: INFRA_REPO_PATH does not exist: ${infra_repo_path}"
    exit 1
  fi

  if ! command -v ansible-playbook >/dev/null 2>&1; then
    log "ERROR: ansible-playbook not found on host"
    exit 1
  fi

  case "${environment}" in
    development|dev)
      inventory_env="dev"
      ;;
    production|prod)
      inventory_env="prod"
      ;;
    *)
      log "ERROR: unsupported ENVIRONMENT_NAME=${environment} (expected: development|production)"
      exit 1
      ;;
  esac

  inventory_path="${infra_repo_path}/ansible/inventories/${inventory_env}/hosts.yml"
  playbook_path="${infra_repo_path}/ansible/playbooks/swarm.yml"

  if [[ ! -f "${inventory_path}" ]]; then
    log "ERROR: inventory file not found: ${inventory_path}"
    exit 1
  fi
  if [[ ! -f "${playbook_path}" ]]; then
    log "ERROR: playbook file not found: ${playbook_path}"
    exit 1
  fi

  log "Refreshing Swarm secrets via Ansible (inventory=${inventory_env})"
  ANSIBLE_CONFIG="${infra_repo_path}/ansible/ansible.cfg" \
    ansible-playbook \
    -i "${inventory_path}" \
    "${playbook_path}" \
    --tags secrets
}

run_deploy_adjacent_scripts() {
  local init_script logrotate_script
  init_script="${SCRIPT_DIR}/init-volumes.sh"
  logrotate_script="${SCRIPT_DIR}/install-logrotate.sh"

  if [[ ! -f "${init_script}" ]]; then
    log "ERROR: deploy-adjacent script not found: ${init_script}"
    exit 1
  fi

  if [[ ! -x "${init_script}" ]]; then
    log "Running deploy-adjacent script via bash: ${init_script}"
    ORCHESTRATOR_ENV_FILE="${ENV_FILE}" bash "${init_script}"
    return 0
  fi

  log "Running deploy-adjacent script: ${init_script}"
  ORCHESTRATOR_ENV_FILE="${ENV_FILE}" "${init_script}"

  if [[ ! -f "${logrotate_script}" ]]; then
    log "ERROR: deploy-adjacent script not found: ${logrotate_script}"
    exit 1
  fi

  if [[ ! -x "${logrotate_script}" ]]; then
    log "Running deploy-adjacent script via bash: ${logrotate_script}"
    ORCHESTRATOR_ENV_FILE="${ENV_FILE}" bash "${logrotate_script}"
    return 0
  fi

  log "Running deploy-adjacent script: ${logrotate_script}"
  ORCHESTRATOR_ENV_FILE="${ENV_FILE}" "${logrotate_script}"
}

render_versioned_env_secrets() {
  local render_script
  render_script="${SCRIPT_DIR}/render-versioned-env-secret.sh"

  if [[ ! -f "${render_script}" ]]; then
    log "ERROR: versioned env secret renderer not found: ${render_script}"
    exit 1
  fi

  VERSIONED_ENV_FILE="$(mktemp "${PROJECT_ROOT}/.${STACK_NAME}.env.rendered.XXXXXX")"
  chmod 600 "${VERSIONED_ENV_FILE}"
  cp "${ENV_FILE}" "${VERSIONED_ENV_FILE}"

  log "Rendering versioned Docker secrets from env payload"
  if [[ ! -x "${render_script}" ]]; then
    ORCHESTRATOR_ENV_FILE="${ENV_FILE}" bash "${render_script}" \
      --env-file "${ENV_FILE}" \
      --write-env-file "${VERSIONED_ENV_FILE}" >/dev/null
  else
    ORCHESTRATOR_ENV_FILE="${ENV_FILE}" "${render_script}" \
      --env-file "${ENV_FILE}" \
      --write-env-file "${VERSIONED_ENV_FILE}" >/dev/null
  fi

  ENV_FILE="${VERSIONED_ENV_FILE}"
}

deploy_swarm() {
  local compose_file swarm_file raw_manifest deploy_manifest

  compose_file="$(detect_compose_file)"
  swarm_file="docker-compose.swarm.yml"
  raw_manifest="$(mktemp "${PROJECT_ROOT}/.${STACK_NAME}.stack.raw.XXXXXX.yml")"
  deploy_manifest="$(mktemp "${PROJECT_ROOT}/.${STACK_NAME}.stack.deploy.XXXXXX.yml")"
  trap 'rm -f "${raw_manifest:-}" "${deploy_manifest:-}" "${VERSIONED_ENV_FILE:-}"' RETURN

  if [[ -z "${compose_file}" ]]; then
    log "ERROR: compose file not found (expected docker-compose.yaml|yml)"
    exit 1
  fi
  if [[ ! -f "${swarm_file}" ]]; then
    log "ERROR: ${swarm_file} not found"
    exit 1
  fi

  local tunnel_subnet
  export TUNNEL_NET_NAME="${TUNNEL_NET_NAME:-tunnel-net}"
  tunnel_subnet="$(docker network inspect "${TUNNEL_NET_NAME}" --format '{{(index .IPAM.Config 0).Subnet}}')"
  if [[ -z "${tunnel_subnet}" ]]; then
    log "ERROR: tunnel network subnet is unavailable"
    exit 1
  fi
  export TUNNEL_NET_TRUST_SUFFIX=",${tunnel_subnet}"

  if [[ ! -f "${ENV_FILE}" ]]; then
    if [[ -f ".env" ]]; then
      ENV_FILE=".env"
      log "WARNING: env.*.enc не знайдено або ORCHESTRATOR_ENV_FILE не передано. Fallback на локальний .env — тільки для dev-середовища."
    else
      log "ERROR: env file not found (${ORCHESTRATOR_ENV_FILE:-/tmp/env.decrypted}) and .env missing"
      exit 1
    fi
  fi

  run_ansible_secrets_if_configured
  render_versioned_env_secrets
  run_deploy_adjacent_scripts

  log "Rendering Swarm manifest (stack=${STACK_NAME}, env_file=${ENV_FILE})"
  docker compose --env-file "${ENV_FILE}" \
    -f "${compose_file}" \
    -f "${swarm_file}" \
    config > "${raw_manifest}"

  awk 'NR==1 && $1=="name:" {next} {print}' "${raw_manifest}" \
    | sed -E 's/^([[:space:]]*published:[[:space:]]*)"([0-9]+)"$/\1\2/' \
    > "${deploy_manifest}"

  log "Deploying stack ${STACK_NAME}"
  docker stack deploy -c "${deploy_manifest}" "${STACK_NAME}"

  log "Swarm deploy completed"
}

cd "${PROJECT_ROOT}"

case "${MODE}" in
  noop)
    log "No-op mode. Set ORCHESTRATOR_MODE=swarm to enable Phase 8 Swarm deploy path."
    ;;
  swarm)
    deploy_swarm
    ;;
  *)
    log "ERROR: unknown ORCHESTRATOR_MODE=${MODE}. Supported: noop, swarm"
    exit 1
    ;;
esac
