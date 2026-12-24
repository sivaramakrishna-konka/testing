#!/usr/bin/env bash
#
# install-gitlab-runner.sh
#
# Installs Docker Engine and GitLab Runner on Ubuntu, then registers the runner
# with the Docker executor (privileged, so jobs can use docker:dind to build images).
# Run it ON the instance.
#
# 1. Create the runner in GitLab first:
#      Project > Settings > CI/CD > Runners > New project runner
#      (set tags / "run untagged" there), then copy the glrt-... token.
# 2. Run:
#      sudo bash install-gitlab-runner.sh                         # prompts for the token
#      sudo RUNNER_TOKEN=glrt-xxxx bash install-gitlab-runner.sh  # non-interactive
#
# Environment variables (all optional):
#   RUNNER_TOKEN   runner authentication token (glrt-...). Empty = install only, register later.
#   GITLAB_URL     GitLab instance URL           (default: https://gitlab.com)
#   RUNNER_NAME    name in config.toml           (default: hostname)
#   DEFAULT_IMAGE  image for jobs without image: (default: alpine:latest)
#   CONCURRENT     max jobs run in parallel      (default: 2)
#
set -euo pipefail

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || exec sudo -E bash "$0" "$@"

RUNNER_TOKEN="${RUNNER_TOKEN:-}"
GITLAB_URL="${GITLAB_URL:-https://gitlab.com}"
RUNNER_NAME="${RUNNER_NAME:-$(hostname)}"
DEFAULT_IMAGE="${DEFAULT_IMAGE:-alpine:latest}"
CONCURRENT="${CONCURRENT:-2}"
CONFIG=/etc/gitlab-runner/config.toml

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
# Wait instead of failing if unattended-upgrades holds the dpkg lock right after boot.
apt_get() { apt-get -o DPkg::Lock::Timeout=300 -y "$@"; }

# shellcheck source=/dev/null
. /etc/os-release
[[ ${ID:-} == ubuntu ]] || die "This script targets Ubuntu (found: ${PRETTY_NAME:-unknown})"

# Ask for the token up front so the rest runs unattended.
if [[ -z $RUNNER_TOKEN && -t 0 ]]; then
  read -rsp "GitLab runner token (glrt-..., leave empty to skip registration): " RUNNER_TOKEN
  echo
fi
if [[ -n $RUNNER_TOKEN && $RUNNER_TOKEN != glrt-* ]]; then
  warn "Token does not start with 'glrt-'. Legacy registration tokens are deprecated; create the runner in the GitLab UI."
fi

# ---------- Docker Engine (official Docker apt repo) ----------
log "Installing Docker Engine"
apt_get update
apt_get install ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${UBUNTU_CODENAME:-$VERSION_CODENAME} stable" \
  > /etc/apt/sources.list.d/docker.list
apt_get update
apt_get install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker

# ---------- GitLab Runner (official GitLab apt repo) ----------
log "Installing GitLab Runner"
curl -fsSL "https://packages.gitlab.com/install/repositories/runner/gitlab-runner/script.deb.sh" | bash
apt_get install gitlab-runner

usermod -aG docker gitlab-runner                  # needed if you ever add a shell executor
id ubuntu &>/dev/null && usermod -aG docker ubuntu

# ---------- Register ----------
if grep -qs '^\[\[runners\]\]' "$CONFIG"; then
  log "A runner is already registered in $CONFIG; skipping registration"
elif [[ -n $RUNNER_TOKEN ]]; then
  log "Registering runner '$RUNNER_NAME' with $GITLAB_URL"
  # Tags, run-untagged, locked etc. come from the GitLab UI for glrt- tokens.
  gitlab-runner register --non-interactive \
    --url "$GITLAB_URL" \
    --token "$RUNNER_TOKEN" \
    --name "$RUNNER_NAME" \
    --executor docker \
    --docker-image "$DEFAULT_IMAGE" \
    --docker-privileged \
    --docker-volumes /certs/client \
    --docker-volumes /cache
else
  warn "No token given; runner installed but NOT registered. Re-run with RUNNER_TOKEN=glrt-... to register."
fi

if [[ -f $CONFIG ]]; then
  sed -i "s/^concurrent = .*/concurrent = ${CONCURRENT}/" "$CONFIG"
  log "Set concurrent = $CONCURRENT"
fi

# ---------- Disk hygiene ----------
# CI jobs pull many images and leave build cache and volumes behind. Clean daily.
cat > /etc/cron.daily/docker-prune <<'EOF'
#!/bin/sh
# Remove stopped containers, unused images, networks and build cache older than 3 days,
# plus unused volumes (this also clears per-job cache volumes).
docker system prune -af --filter "until=72h" >/dev/null 2>&1
docker volume prune -af >/dev/null 2>&1
exit 0
EOF
chmod 0755 /etc/cron.daily/docker-prune
log "Installed daily docker cleanup (/etc/cron.daily/docker-prune)"

# ---------- verify ----------
log "Verifying"
docker version --format 'Docker Engine {{.Server.Version}}'
docker compose version
gitlab-runner --version | head -n 1
systemctl is-active --quiet gitlab-runner && log "gitlab-runner service is active"
if grep -qs '^\[\[runners\]\]' "$CONFIG"; then
  gitlab-runner verify
fi

log "Done. The runner should show as online under Settings > CI/CD > Runners."
