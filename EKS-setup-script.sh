#!/bin/bash
# =============================================================================
# mini-flipkart DevOps Server — One-shot installer (Ubuntu 22.04 / 24.04)
# Run: bash devops-install-all.sh
# =============================================================================
set -euo pipefail

log()  { echo -e "\n\033[1;32m========== $1 ==========\033[0m"; }
fail() { echo -e "\033[1;31mERROR: $1\033[0m" >&2; exit 1; }

# -----------------------------------------------------------------------------
# SECTION 0 — Base packages
# -----------------------------------------------------------------------------
log "SECTION 0: Base packages"
sudo apt-get update -y
sudo apt-get install -y \
  ca-certificates \
  curl \
  gnupg \
  lsb-release \
  unzip \
  jq \
  git \
  apt-transport-https \
  software-properties-common \
  dnsutils \
  net-tools \
  htop
echo "Base packages OK"

# -----------------------------------------------------------------------------
# SECTION 1 — AWS CLI v2
# -----------------------------------------------------------------------------
log "SECTION 1: AWS CLI v2"
if command -v aws >/dev/null 2>&1; then
  echo "Already installed: $(aws --version)"
else
  TMPDIR_AWS=$(mktemp -d)
  curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "$TMPDIR_AWS/awscliv2.zip"
  unzip -q "$TMPDIR_AWS/awscliv2.zip" -d "$TMPDIR_AWS"
  sudo "$TMPDIR_AWS/aws/install" --update
  rm -rf "$TMPDIR_AWS"
  aws --version || fail "AWS CLI install failed"
fi
echo "AWS CLI OK"

# -----------------------------------------------------------------------------
# SECTION 2 — kubectl
# -----------------------------------------------------------------------------
log "SECTION 2: kubectl"
if command -v kubectl >/dev/null 2>&1; then
  echo "Already installed: $(kubectl version --client=true 2>/dev/null | head -1)"
else
  KUBECTL_VERSION="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
  curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" -o /tmp/kubectl
  chmod +x /tmp/kubectl
  sudo mv /tmp/kubectl /usr/local/bin/kubectl
  kubectl version --client=true || fail "kubectl install failed"
  echo "Installed: ${KUBECTL_VERSION}"
fi
echo "kubectl OK"

# -----------------------------------------------------------------------------
# SECTION 3 — Terraform
# -----------------------------------------------------------------------------
log "SECTION 3: Terraform"
if command -v terraform >/dev/null 2>&1; then
  echo "Already installed: $(terraform version | head -1)"
else
  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://apt.releases.hashicorp.com/gpg | \
    sudo gpg --dearmor -o /etc/apt/keyrings/hashicorp.gpg
  sudo chmod a+r /etc/apt/keyrings/hashicorp.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/hashicorp.gpg] \
https://apt.releases.hashicorp.com $(lsb_release -cs) main" | \
    sudo tee /etc/apt/sources.list.d/hashicorp.list > /dev/null
  sudo apt-get update -y
  sudo apt-get install -y terraform
  terraform version || fail "Terraform install failed"
fi
echo "Terraform OK"

# -----------------------------------------------------------------------------
# SECTION 4 — Docker + Docker Compose
# -----------------------------------------------------------------------------
log "SECTION 4: Docker"
if command -v docker >/dev/null 2>&1; then
  echo "Already installed: $(docker --version)"
else
  for pkg in docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc; do
    sudo apt-get remove -y "$pkg" 2>/dev/null || true
  done

  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | \
    sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  sudo chmod a+r /etc/apt/keyrings/docker.gpg

  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
    sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

  sudo apt-get update -y
  sudo apt-get install -y \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-buildx-plugin \
    docker-compose-plugin

  sudo systemctl enable docker
  sudo systemctl start docker
  docker --version || fail "Docker install failed"
  docker compose version || fail "Docker Compose install failed"
fi

# Add user to docker group (no manual newgrp needed)
sudo usermod -aG docker "$USER" 2>/dev/null || true
echo "Docker OK"

# -----------------------------------------------------------------------------
# SECTION 5 — Helm
# -----------------------------------------------------------------------------
log "SECTION 5: Helm"
if command -v helm >/dev/null 2>&1; then
  echo "Already installed: $(helm version --short)"
else
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
  helm version --short || fail "Helm install failed"
fi
echo "Helm OK"

# -----------------------------------------------------------------------------
# SECTION 6 — eksctl
# -----------------------------------------------------------------------------
log "SECTION 6: eksctl"
if command -v eksctl >/dev/null 2>&1; then
  echo "Already installed: $(eksctl version)"
else
  curl -fsSL "https://github.com/weaveworks/eksctl/releases/latest/download/eksctl_Linux_amd64.tar.gz" \
    | sudo tar xz -C /usr/local/bin
  eksctl version || fail "eksctl install failed"
fi
echo "eksctl OK"

# -----------------------------------------------------------------------------
# SECTION 7 — Shell environment
# -----------------------------------------------------------------------------
log "SECTION 7: Environment variables"
grep -q 'export AWS_REGION=us-east-1' ~/.bashrc 2>/dev/null || \
  echo 'export AWS_REGION=us-east-1' >> ~/.bashrc
grep -q 'export AWS_DEFAULT_REGION=us-east-1' ~/.bashrc 2>/dev/null || \
  echo 'export AWS_DEFAULT_REGION=us-east-1' >> ~/.bashrc
export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
echo "Environment OK"

# -----------------------------------------------------------------------------
# SECTION 8 — Final verification (all tools)
# -----------------------------------------------------------------------------
log "SECTION 8: Final verification"

echo "--- Versions ---"
aws --version
kubectl version --client=true 2>/dev/null | head -1
terraform version | head -1
docker --version
docker compose version
helm version --short
eksctl version
git --version
jq --version

echo "--- AWS identity (needs IAM role or credentials) ---"
if aws sts get-caller-identity; then
  echo "AWS auth OK"
else
  echo "WARN: AWS auth failed — attach IAM role to EC2 or run aws configure"
fi

echo "--- Docker test (no newgrp needed) ---"
if sg docker -c "docker run --rm hello-world" >/dev/null 2>&1; then
  echo "Docker run OK"
else
  sudo docker run --rm hello-world >/dev/null 2>&1 && echo "Docker run OK (via sudo)" || fail "Docker test failed"
fi

# -----------------------------------------------------------------------------
# DONE
# -----------------------------------------------------------------------------
log "ALL INSTALLATIONS COMPLETE"
cat << 'EOF'

Next commands for mini-flipkart EKS:
  aws eks update-kubeconfig --region us-east-1 --name mini-flipkart-eks
  kubectl get nodes
  git clone https://github.com/devopsmate7/E-commerce-Application-Deployment-on-EKS.git

Note: docker group added — if "docker" fails in NEW terminal, reconnect EC2 once.
EOF
