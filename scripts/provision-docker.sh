#!/usr/bin/env bash
# =============================================================================
# Script de provisionnement Docker Engine + Docker Compose (Debian 13 Trixie)
# =============================================================================
# Exécuté automatiquement en tant que root par Vagrant lors du `vagrant up`.

set -euo pipefail

# Évite toute invite interactive lors des installations apt
export DEBIAN_FRONTEND=noninteractive

# Chargement des informations de la distribution (/etc/os-release)
. /etc/os-release

# Vérification de sécurité : ce script est conçu uniquement pour Debian 13 (trixie)
if [[ "${ID:-}" != "debian" || "${VERSION_CODENAME:-}" != "trixie" ]]; then
  echo "Ce script nécessite Debian 13 (trixie)." >&2
  exit 1
fi

# 1. Mise à jour du cache APT et installation des prérequis HTTPS
apt-get update
apt-get install -y ca-certificates curl

# 2. Ajout de la clé GPG officielle de Docker
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg \
  -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

# 3. Ajout du dépôt officiel Docker au format DEB822 (.sources)
cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: ${VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

# 4. Installation de Docker Engine, containerd et du plugin Docker Compose
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin

# 5. Activation et démarrage immédiat du service Docker
systemctl enable --now docker

# 6. Ajout de l'utilisateur vagrant au groupe docker (évite d'utiliser sudo)
usermod -aG docker vagrant

# 7. Vérification de l'installation
docker info --format 'Docker Engine {{.ServerVersion}} est prêt'
docker compose version
