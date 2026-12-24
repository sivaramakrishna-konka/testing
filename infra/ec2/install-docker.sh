#!/usr/bin/env bash
#
# install-docker.sh
#
# Installs Docker Engine, the Docker Compose v2 plugin and Buildx on
# Amazon Linux 2023, plus the Kubernetes tools for local clusters:
# kind, kubectl, helm, kubectx, kubens and k9s, and the kernel settings kind and
# Elasticsearch need (vm.max_map_count, inotify limits). Run it ON the instance:
#
#   sudo bash install-docker.sh                          # latest Docker CE (29.x)
#   sudo DOCKER_VERSION=29.9.3 bash install-docker.sh    # pin an exact version
#   sudo DOCKER_SOURCE=amazon bash install-docker.sh     # AL2023's own package (older, AWS-supported)
#   sudo K8S_TOOLS=false bash install-docker.sh          # Docker only, skip the Kubernetes tools
#   sudo KIND_VERSION=v0.33.0 KUBECTL_VERSION=v1.37.4 HELM_VERSION=v4.3.3 KUBECTX_VERSION=v0.11.0 \
#        K9S_VERSION=v0.60.0 bash install-docker.sh                          # pin tool versions (default: latest)
#
# It also works as --user-data for create-docker-host.sh (runs as root at first boot).
#
# Sources:
#   docker  (default)  Docker's official RHEL 9 repo. AL2023 is RHEL 9-compatible,
#                      so the packages install cleanly and stay current with `dnf upgrade`.
#                      Docker Inc. doesn't officially support Amazon Linux, though.
#   amazon             AL2023 repo `docker` package (25.x at the time of writing),
#                      supported by AWS. Compose and Buildx come from GitHub releases,
#                      checked against the published SHA-256 sums.
#
# Re-running is safe; switching sources replaces the other source's packages.
#
set -euo pipefail

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || exec sudo -E bash "$0" "$@"

DOCKER_SOURCE="${DOCKER_SOURCE:-docker}"
DOCKER_VERSION="${DOCKER_VERSION:-}"            # e.g. 29.9.3 (docker source only); empty = latest
DOCKER_USER="${DOCKER_USER:-${SUDO_USER:-ec2-user}}"
DEPLOY_PUBKEY="${DEPLOY_PUBKEY:-}"              # set = create user "deploy" for CI with this SSH key
K8S_TOOLS="${K8S_TOOLS:-true}"                  # kind, kubectl, helm, kubectx, kubens, k9s
REPO_FILE=/etc/yum.repos.d/docker-ce.repo

# shellcheck source=/dev/null
. /etc/os-release
[[ ${ID:-} == amzn && ${VERSION_ID:-} == 2023 ]] \
  || die "This script targets Amazon Linux 2023 (found: ${PRETTY_NAME:-unknown})"
[[ $(uname -m) == x86_64 || $(uname -m) == aarch64 ]] || die "Unsupported architecture: $(uname -m)"

latest_tag() {  # follow GitHub's /releases/latest redirect (no API rate limit)
  curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest" | sed 's#.*/tag/##'
}

# ---------- Docker CE from Docker's repo ----------
install_from_docker() {
  log "Adding Docker's RHEL 9 repository"
  # Pin to RHEL 9: AL2023's $releasever (2023.x) doesn't exist in Docker's repo.
  cat > "$REPO_FILE" <<'EOF'
[docker-ce-stable]
name=Docker CE Stable - $basearch
baseurl=https://download.docker.com/linux/rhel/9/$basearch/stable
enabled=1
gpgcheck=1
gpgkey=https://download.docker.com/linux/rhel/gpg
EOF

  local suffix=""
  [[ -n $DOCKER_VERSION ]] && suffix="-$DOCKER_VERSION"
  log "Installing Docker CE ${DOCKER_VERSION:-latest}"
  # --allowerasing replaces AL2023's docker/containerd/runc if they're installed.
  dnf install -y --allowerasing \
    "docker-ce$suffix" "docker-ce-cli$suffix" containerd.io docker-buildx-plugin docker-compose-plugin

  # Remove plugins a previous "amazon" run put in /usr/local, so they don't shadow the packaged ones.
  rm -f /usr/local/lib/docker/cli-plugins/docker-compose /usr/local/lib/docker/cli-plugins/docker-buildx
  ln -sf /usr/libexec/docker/cli-plugins/docker-compose /usr/local/bin/docker-compose   # legacy `docker-compose`
}

# ---------- AL2023 package + plugins from GitHub ----------
install_from_amazon() {
  local plugin_dir=/usr/local/lib/docker/cli-plugins compose_arch buildx_arch compose_v buildx_v
  case "$(uname -m)" in
    x86_64)  compose_arch=x86_64;  buildx_arch=amd64 ;;
    aarch64) compose_arch=aarch64; buildx_arch=arm64 ;;
  esac

  log "Installing Docker from the Amazon Linux repo"
  rm -f "$REPO_FILE"
  dnf install -y --allowerasing docker

  install_plugin() {  # <plugin-name> <owner/repo> <version> <asset>
    local name=$1 repo=$2 version=$3 asset=$4 tmp expected
    local base="https://github.com/$repo/releases/download/$version"
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/$asset" "$base/$asset"
    expected=$(curl -fsSL "$base/checksums.txt" \
      | awk -v a="$asset" '{ f = $2; sub(/^\*/, "", f) } f == a { print $1 }')
    [[ -n $expected ]] || die "No checksum for $asset in $base/checksums.txt"
    echo "$expected  $tmp/$asset" | sha256sum -c --quiet - || die "Checksum mismatch for $asset"
    install -D -m 0755 "$tmp/$asset" "$plugin_dir/$name"
    rm -rf "$tmp"
  }

  compose_v="${COMPOSE_VERSION:-$(latest_tag docker/compose)}"
  buildx_v="${BUILDX_VERSION:-$(latest_tag docker/buildx)}"
  [[ -n $compose_v && -n $buildx_v ]] || die "Could not resolve plugin versions from GitHub"
  log "Installing Docker Compose $compose_v and Buildx $buildx_v"
  install_plugin docker-compose docker/compose "$compose_v" "docker-compose-linux-$compose_arch"
  install_plugin docker-buildx  docker/buildx  "$buildx_v"  "buildx-$buildx_v.linux-$buildx_arch"
  ln -sf "$plugin_dir/docker-compose" /usr/local/bin/docker-compose
}

case $DOCKER_SOURCE in
  docker) install_from_docker ;;
  amazon) install_from_amazon ;;
  *)      die "DOCKER_SOURCE must be 'docker' or 'amazon' (got '$DOCKER_SOURCE')" ;;
esac

# ---------- daemon config + service ----------
# Rotate container logs so a long-running host doesn't fill its disk.
if [[ ! -f /etc/docker/daemon.json ]]; then
  mkdir -p /etc/docker
  cat > /etc/docker/daemon.json <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
EOF
fi
systemctl daemon-reload
systemctl enable containerd docker
systemctl restart containerd docker

if id "$DOCKER_USER" &>/dev/null; then
  usermod -aG docker "$DOCKER_USER"
  log "Added $DOCKER_USER to the docker group"
fi

# ---------- CI deploy user ----------
# Pipelines SSH in as "deploy" (docker group, no sudo) and deploy into ~deploy/apps/<project>.
# ec2-lab.sh injects DEPLOY_PUBKEY into this script's user-data on new Docker hosts.
if [[ -n $DEPLOY_PUBKEY ]]; then
  id deploy &>/dev/null || useradd -m -s /bin/bash deploy
  usermod -aG docker deploy
  install -d -m 700 -o deploy -g deploy /home/deploy/.ssh /home/deploy/apps
  touch /home/deploy/.ssh/authorized_keys
  grep -qxF "$DEPLOY_PUBKEY" /home/deploy/.ssh/authorized_keys || echo "$DEPLOY_PUBKEY" >> /home/deploy/.ssh/authorized_keys
  chown deploy:deploy /home/deploy/.ssh/authorized_keys
  chmod 600 /home/deploy/.ssh/authorized_keys
  log "CI deploy user 'deploy' ready (key: ${DEPLOY_PUBKEY##* })"
fi

# ---------- Kubernetes tools ----------
# kind (Kubernetes in Docker), kubectl, helm, kubectx/kubens, k9s, all into /usr/local/bin.
# Every download is checked against the SHA-256 the project publishes next to it.
verify() {  # verify <file> <expected-sha256>
  [[ -n $2 ]] || die "No checksum found for $1"
  echo "$2  $1" | sha256sum -c --quiet - || die "Checksum mismatch for $1"
}

install_k8s_tools() {
  local arch xarch tmp kind_v kubectl_v helm_v kubectx_v k9s_v sum helm_tgz base tool tgz
  case "$(uname -m)" in
    x86_64)  arch=amd64; xarch=x86_64 ;;
    aarch64) arch=arm64; xarch=arm64 ;;
  esac
  kind_v="${KIND_VERSION:-$(latest_tag kubernetes-sigs/kind)}"
  kubectl_v="${KUBECTL_VERSION:-$(curl -fsSL https://dl.k8s.io/release/stable.txt)}"
  helm_v="${HELM_VERSION:-$(latest_tag helm/helm)}"
  kubectx_v="${KUBECTX_VERSION:-$(latest_tag ahmetb/kubectx)}"
  k9s_v="${K9S_VERSION:-$(latest_tag derailed/k9s)}"
  [[ -n $kind_v && -n $kubectl_v && -n $helm_v && -n $kubectx_v && -n $k9s_v ]] || die "Could not resolve Kubernetes tool versions"
  tmp=$(mktemp -d)

  log "Installing kind $kind_v"
  curl -fsSL -o "$tmp/kind" "https://kind.sigs.k8s.io/dl/$kind_v/kind-linux-$arch"
  sum=$(curl -fsSL "https://kind.sigs.k8s.io/dl/$kind_v/kind-linux-$arch.sha256sum" | awk '{print $1}')
  verify "$tmp/kind" "$sum"
  install -m 0755 "$tmp/kind" /usr/local/bin/kind

  log "Installing kubectl $kubectl_v"
  curl -fsSL -o "$tmp/kubectl" "https://dl.k8s.io/release/$kubectl_v/bin/linux/$arch/kubectl"
  sum=$(curl -fsSL "https://dl.k8s.io/release/$kubectl_v/bin/linux/$arch/kubectl.sha256")
  verify "$tmp/kubectl" "$sum"
  install -m 0755 "$tmp/kubectl" /usr/local/bin/kubectl

  log "Installing helm $helm_v"
  helm_tgz="helm-$helm_v-linux-$arch.tar.gz"
  curl -fsSL -o "$tmp/$helm_tgz" "https://get.helm.sh/$helm_tgz"
  sum=$(curl -fsSL "https://get.helm.sh/$helm_tgz.sha256sum" | awk '{print $1}')
  verify "$tmp/$helm_tgz" "$sum"
  tar -xzf "$tmp/$helm_tgz" -C "$tmp" "linux-$arch/helm"
  install -m 0755 "$tmp/linux-$arch/helm" /usr/local/bin/helm

  log "Installing kubectx and kubens $kubectx_v"
  base="https://github.com/ahmetb/kubectx/releases/download/$kubectx_v"
  curl -fsSL -o "$tmp/checksums.txt" "$base/checksums.txt"
  for tool in kubectx kubens; do
    tgz="${tool}_${kubectx_v}_linux_${xarch}.tar.gz"
    curl -fsSL -o "$tmp/$tgz" "$base/$tgz"
    verify "$tmp/$tgz" "$(awk -v f="$tgz" '$2 == f {print $1}' "$tmp/checksums.txt")"
    tar -xzf "$tmp/$tgz" -C "$tmp" "$tool"
    install -m 0755 "$tmp/$tool" "/usr/local/bin/$tool"
  done

  # k9s: terminal UI for the cluster (pods, logs, exec, describe) on top of your kubeconfig
  log "Installing k9s $k9s_v"
  base="https://github.com/derailed/k9s/releases/download/$k9s_v"
  tgz="k9s_Linux_${arch}.tar.gz"
  curl -fsSL -o "$tmp/$tgz" "$base/$tgz"
  verify "$tmp/$tgz" "$(curl -fsSL "$base/checksums.sha256" | awk -v f="$tgz" '$2 == f {print $1}')"
  tar -xzf "$tmp/$tgz" -C "$tmp" k9s
  install -m 0755 "$tmp/k9s" /usr/local/bin/k9s
  rm -rf "$tmp"

  # Tab completion for every login shell, plus the short alias k = kubectl
  dnf install -y bash-completion >/dev/null
  cat > /etc/profile.d/k8s-tools.sh <<'PROFILE'
# Added by install-docker.sh: tab completion for the Kubernetes tools, and k = kubectl
if [ -n "$BASH_VERSION" ]; then
  source <(kubectl completion bash)
  source <(helm completion bash)
  source <(kind completion bash)
  alias k=kubectl
  complete -o default -F __start_kubectl k
fi
PROFILE
}

# ---------- kernel settings for kind + observability ----------
# Written to /etc/sysctl.d so they also survive reboots. kind nodes share this host's kernel,
# so pods can't set these themselves.
#   vm.max_map_count          Elasticsearch refuses to start below 262144
#   fs.inotify.max_user_*     kind + Fluent Bit (tails every container log) run out of the defaults:
#                             "too many open files" / pods stuck in CrashLoopBackOff
tune_kernel() {
  log "Kernel settings for kind and Elasticsearch (/etc/sysctl.d/99-kind-observability.conf)"
  cat > /etc/sysctl.d/99-kind-observability.conf <<'EOF'
# Added by install-docker.sh
vm.max_map_count = 262144
fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 512
EOF
  sysctl --system >/dev/null
}

case $K8S_TOOLS in
  true)  install_k8s_tools; tune_kernel ;;
  false) log "Skipping Kubernetes tools (K8S_TOOLS=false)" ;;
  *)     die "K8S_TOOLS must be true or false (got '$K8S_TOOLS')" ;;
esac

# ---------- verify ----------
log "Verifying"
docker version --format 'Docker Engine {{.Server.Version}} (client {{.Client.Version}})'
docker compose version
docker buildx version
docker run --rm hello-world >/dev/null && log "hello-world container ran OK"
if [[ $K8S_TOOLS == true ]]; then
  kind version
  kubectl version --client 2>/dev/null | head -1
  helm version --short
  printf 'kubectx %s\n' "$(kubectx --version 2>/dev/null || echo ok)"
  printf 'kubens  %s\n' "$(kubens --version 2>/dev/null || echo ok)"
  k9s version --short 2>/dev/null | head -1
  sysctl vm.max_map_count fs.inotify.max_user_watches fs.inotify.max_user_instances
fi

log "Done. Log out and back in (or run 'newgrp docker') so $DOCKER_USER can use docker without sudo"
log "(a new login also loads kubectl/helm/kind tab completion and the alias k=kubectl)."
