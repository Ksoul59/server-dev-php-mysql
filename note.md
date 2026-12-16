# PROJET — Audit, Correction et Déploiement DevOps de AfpaBike (`server-dev-php-mysql`)

## Contexte de la mission

**Situation :** Tu es administrateur DevOps. L'équipe de développement vient de te livrer le dépôt `server-dev-php-mysql` (une application PHP 8.2 / Apache + MySQL 8.0) avec un `Dockerfile`, un `config_afpabike_dev.ini` et un `docker-compose.yml` qui ne fonctionnent pas en l'état.

**Objectif :**
1. **Étape 1 :** Mettre en place la VM Debian 13 avec Vagrant + libvirt et Docker Engine (comme dans `PROJET06`).
2. **Étape 2 :** Corriger les fichiers cassés par les devs (avec les anciennes lignes en commentaire pour comprendre chaque erreur).
3. **Étape 3 :** Lancer la stack avec Docker Compose (`up`) et vérifier son bon fonctionnement.
4. **Étape 4 :** Accéder à l'application via un tunnel SSH sécurisé et savoir nettoyer l'environnement.
5. **Deuxième temps :** Découvrir les améliorations DevOps possibles pour aller plus loin.

---

## Étape 1 : Mise en place de la VM (Vagrant + Docker)

### Les concepts
- **Vagrant + libvirt (KVM/QEMU)** : Automatise la création d'une VM Debian 13 (`afpabike-lab`, 1 vCPU, 2 Gio de RAM) sur un réseau virtuel isolé (`dmz-lab`, `192.168.100.0/24`).
- **Pourquoi `synced_folder` est désactivé ?**
  - Par défaut, `vagrant-libvirt` essaie de partager le dossier courant via **NFS** (qui nécessite `nfs-kernel-server` sur l'hôte).
  - `rsync` nécessite le paquet `rsync` sur l'hôte, et `9p` (`virtio-9p`) échoue si l'utilisateur `libvirt-qemu` n'a pas les droits sur `/home/<user>`.
  - **Solution :** Comme dans `PROJET06`, on désactive `synced_folder` (`disabled: true`) et on utilise le **provisioner `file`** qui copie le projet via SSH dans `~/afpabike`.
- **Provisioning (`shell`)** : Exécute `scripts/provision-docker.sh` en `root` au premier démarrage pour installer Docker Engine + Docker Compose et ajouter `vagrant` au groupe `docker`.

### Fichiers de la VM

#### `Vagrantfile`
```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "debian/trixie64"
  config.vm.box_version = "13.20260519.1"
  config.vm.box_check_update = false

  config.vm.hostname = "afpabike-lab"

  # ANCIEN / PAR DEFAUT (PAS OK sur cet hôte) :
  # Sans cette ligne, Vagrant tente un montage NFS (échoue sans nfsd),
  # rsync échoue si rsync est absent, et 9p échoue par manque de droits libvirt-qemu.
  config.vm.synced_folder ".", "/vagrant", disabled: true

  config.vm.define "afpabike" do |vm|
    vm.vm.provider "libvirt" do |libvirt|
      libvirt.uri = "qemu:///system"
      libvirt.memory = 2048
      libvirt.cpus = 1

      libvirt.management_network_name = "dmz-lab"
      libvirt.management_network_address = "192.168.100.0/24"
      libvirt.management_network_mode = "nat"
      libvirt.management_network_keep = true
    end

    # Copie le projet dans ~/afpabike via SSH sans dossier partagé
    vm.vm.provision "file",
      source: ".",
      destination: "/home/vagrant/afpabike"

    # Installe Docker Engine + Docker Compose
    vm.vm.provision "shell",
      path: "scripts/provision-docker.sh",
      privileged: true
  end
end
```

#### `scripts/provision-docker.sh`
```bash
#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
. /etc/os-release

if [[ "${ID:-}" != "debian" || "${VERSION_CODENAME:-}" != "trixie" ]]; then
  echo "Ce script nécessite Debian 13 (trixie)." >&2
  exit 1
fi

apt-get update
apt-get install -y ca-certificates curl

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg \
  -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: ${VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin

systemctl enable --now docker
usermod -aG docker vagrant

docker info --format 'Docker Engine {{.ServerVersion}} est prêt'
docker compose version
```

### Commandes sur l'hôte
```bash
cd /home/ks/Documents/PROJETS/server-dev-php-mysql
vagrant status
vagrant up --provider=libvirt
vagrant ssh afpabike
```
Dans la VM :
```bash
cd ~/afpabike
docker --version
docker compose version
```

---

## Étape 2 : Correction des fichiers

Voici chaque fichier complet avec **les anciennes lignes des devs laissées en commentaire** juste au-dessus des corrections, et l'explication associée.

### 1. `config_afpabike_dev.ini`
> **Explication :** Les devs avaient mis une IP fixe (`172.18.0.2`), qui change à chaque redémarrage de conteneur. Dans un réseau Docker Compose, on utilise le **DNS interne Docker** : le nom du service (`db`).

```ini
[PATHS]
PATH_HOME       = /var/www/
PATH_FILES      = files/afpabike/HTML/
PATH_SQL        = files/afpabike/SQL/
PATH_CLASS      = modules/afpabike/

[DATABASE]
; ANCIEN (PAS OK) : IP fixe d'un ancien conteneur qui change au redémarrage
; DB_HOST  = 172.18.0.2
; NOUVEAU (OK) : Nom du service dans compose.yaml (résolu par le DNS Docker)
DB_HOST    = db
DB_LOGIN   = afpabike
DB_PSW     = afpabike
DB_NAME    = gestion_afpabike_db
```

---

### 2. `Dockerfile`
> **Explication :**
> - Suppression d'`openssh-server`, `nano`, `vim`, `dos2unix`, `netcat-traditional` (inutiles dans un conteneur PHP) et nettoyage du cache APT pour alléger l'image.
> - Suppression du `COPY` vers `/docker-entrypoint-initdb.d/` : ce dossier n'est lu que par le conteneur **MySQL**, pas par Apache/PHP.
> - Suppression de `grant_bdd.sql` / `grant_bdd.sh` : l'image officielle `mysql:8.0` crée déjà `MYSQL_USER` avec tous les droits sur `MYSQL_DATABASE`.

```dockerfile
FROM php:8.2-apache

# ANCIEN (PAS OK) : paquets inutiles (dont openssh-server) et cache APT non nettoyé
# RUN apt-get update && apt-get install -y nano openssh-server vim dos2unix netcat-traditional
# RUN apt-get install -y default-mysql-client
# NOUVEAU (OK) : uniquement le client MySQL + nettoyage du cache APT
RUN apt-get update \
    && apt-get install -y --no-install-recommends default-mysql-client \
    && rm -rf /var/lib/apt/lists/*

# Extensions PHP requises par l'application
RUN docker-php-ext-install mysqli pdo pdo_mysql \
    && docker-php-ext-enable pdo_mysql mysqli

# Activation du module Apache mod_rewrite (routage URL)
RUN a2enmod rewrite

# Copie du code source et de la configuration corrigée
COPY ./modules/ /var/www/modules/
COPY ./files/ /var/www/files/
COPY ./web/ /var/www/html/
COPY ./config_afpabike_dev.ini /var/www/files/config_afpabike_dev.ini

# ANCIEN (PAS OK) : le dump SQL dans le conteneur Apache ne s'exécute jamais,
# et grant_bdd.sh plantait car MySQL n'était pas encore prêt (et c'est inutile).
# COPY ./Crebas_AfpaBike_v1-1_with_values.sql /docker-entrypoint-initdb.d/Crebas_AfpaBike_v1-1_with_values.sql
# COPY ./grant_bdd.sql /var/www/files/grant_bdd.sql
# COPY ./grant_bdd.sh /var/www/files/grant_bdd.sh
# RUN chmod +x /var/www/files/grant_bdd.sh
# RUN dos2unix /var/www/files/grant_bdd.sh
# CMD ["/var/www/files/grant_bdd.sh"]
```

---

### 3. `compose.yaml` (remplace `docker-compose.yml.old`)
> **Explication :**
> - **Réseau :** `webnet2: external: true` bloquait si le réseau n'existait pas → remplacé par `afpabike_net` (`driver: bridge`) géré par Compose.
> - **Volumes :** `./src:/var/www` écrasait tout `/var/www` avec un dossier inexistant → supprimé ; `./db-data` remplacé par le volume nommé `mysql_data` (évite les conflits de permissions).
> - **Healthcheck :** `depends_on: - db` n'attendait pas que MySQL soit prêt → ajout d'un `healthcheck` (`mysqladmin ping`) et `condition: service_healthy`.
> - **Sécurité :** Mots de passe sortis vers `.env`, port `3306` non exposé à l'extérieur, port web lié à `127.0.0.1:8080`.

```yaml
---
services:
  db:
    image: "${MYSQL_IMAGE:-mysql:8.0}"
    restart: unless-stopped
    environment:
      # ANCIEN (PAS OK) : mots de passe en dur dans le YAML
      # MYSQL_ROOT_PASSWORD: root
      # NOUVEAU (OK) : variables lues depuis le fichier .env
      MYSQL_ROOT_PASSWORD: "${DB_ROOT_PASSWORD:?Set DB_ROOT_PASSWORD in .env}"
      MYSQL_DATABASE: "${DB_NAME:?Set DB_NAME in .env}"
      MYSQL_USER: "${DB_USER:?Set DB_USER in .env}"
      MYSQL_PASSWORD: "${DB_PASSWORD:?Set DB_PASSWORD in .env}"
    volumes:
      # ANCIEN (PAS OK) : bind mount local source d'erreurs de permissions
      # - './db-data:/var/lib/mysql'
      # NOUVEAU (OK) : volume nommé géré par Docker
      - mysql_data:/var/lib/mysql
      # Injection du dump SQL au premier démarrage du conteneur MySQL
      - ./Crebas_AfpaBike_v1-1_with_values.sql:/docker-entrypoint-initdb.d/01-init.sql:ro
    # ANCIEN (PAS OK) : exposait MySQL sur toutes les interfaces (0.0.0.0:3306)
    # ports:
    #   - '3306:3306'
    networks:
      - afpabike_net
    # NOUVEAU (OK) : vérifie que MySQL accepte les connexions avant de lancer web
    healthcheck:
      test: ["CMD", "mysqladmin", "ping", "-h", "localhost", "-u", "root", "-p${DB_ROOT_PASSWORD}"]
      interval: 10s
      timeout: 5s
      retries: 10
      start_period: 30s
    logging:
      options:
        max-size: "10m"
        max-file: "3"

  web:
    build:
      context: .
      dockerfile: Dockerfile
    restart: unless-stopped
    # ANCIEN (PAS OK) : attendait juste le démarrage du conteneur, pas que MySQL soit prêt
    # depends_on:
    #   - db
    # NOUVEAU (OK) : attend que le healthcheck de db soit vert
    depends_on:
      db:
        condition: service_healthy
    ports:
      # ANCIEN (PAS OK) : exposé sur 0.0.0.0:1234
      # - '1234:80'
      # NOUVEAU (OK) : lié uniquement à 127.0.0.1:8080 (accès via tunnel SSH)
      - "${APP_BIND_ADDRESS:-127.0.0.1}:${APP_HTTP_PORT:-8080}:80"
    # ANCIEN (PAS OK) : ./src n'existe pas et écrasait /var/www/html, modules et files
    # volumes:
    #   - './src:/var/www'
    #   - '/var/www/files'
    #   - '/var/www/modules'
    #   - '/var/www/html'
    networks:
      - afpabike_net
    environment:
      APACHE_LOG_DIR: /var/log/apache2
    healthcheck:
      test: ["CMD-SHELL", "curl -fsS http://127.0.0.1/ >/dev/null || exit 1"]
      interval: 30s
      timeout: 5s
      retries: 5
      start_period: 20s
    logging:
      options:
        max-size: "10m"
        max-file: "3"

volumes:
  mysql_data:

networks:
  # ANCIEN (PAS OK) : bloquait si le réseau n'était pas créé manuellement avant
  # webnet2:
  #   external: true
  # NOUVEAU (OK) : réseau bridge créé et géré automatiquement par Compose
  afpabike_net:
    driver: bridge
```

---

### 4. `.env.example` (à copier en `.env` dans la VM)
```dotenv
COMPOSE_PROJECT_NAME=afpabike-lab
MYSQL_IMAGE=mysql:8.0

APP_BIND_ADDRESS=127.0.0.1
APP_HTTP_PORT=8080

DB_NAME=gestion_afpabike_db
DB_USER=afpabike
DB_PASSWORD=afpabike
DB_ROOT_PASSWORD=REMPLACE_PAR_UN_SECRET_ROOT
```

---

### 5. Bug applicatif PHP / SQL (`connection_service.php` + `Crebas_AfpaBike_v1-1_with_values.sql`)
> **Explication :** Lors du test de connexion sur la page web, deux bugs applicatifs bloquaient l'authentification :
> 1. Le formulaire HTML (`files/afpabike/HTML/connection.html`) envoie `login_utilisateur` et `mdp_utilisateur`, alors que `modules/afpabike/connection_service.php` lisait `username` et `new-password` (qui étaient `null`).
> 2. `connection_service.php` chiffre le mot de passe avec `crypterssl()` (AES-256-CBC), alors que le dump SQL contenait `'toto'` en clair pour `j.pagan`. Il faut donc stocker sa version chiffrée (`HCy2kX8byPExMnNa/A6GjQ==`).

#### Extrait corrigé dans `modules/afpabike/connection_service.php`
```php
		$this->resultat["connection_login"]= $this->oBdd->getSelectDatas($spathSQL, 
			array( 
				// ANCIEN (PAS OK) : le formulaire HTML envoie login_utilisateur et mdp_utilisateur
				// "login_utilisateur" => $this->VARS_HTML["username"], 
				// "mdp_utilisateur" => $this->crypterssl($this->VARS_HTML["new-password"])
				// NOUVEAU (OK) : correspond aux attributs name="" de files/afpabike/HTML/connection.html
				"login_utilisateur" => $this->VARS_HTML["login_utilisateur"] ?? "", 
				"mdp_utilisateur" => $this->crypterssl($this->VARS_HTML["mdp_utilisateur"] ?? "")
			)
		);
```

#### Extrait corrigé dans `Crebas_AfpaBike_v1-1_with_values.sql`
```sql
-- ANCIEN (PAS OK) : mot de passe 'toto' en clair et actif_utilisateur à 0
-- (1, 1, NULL, 1, 'Pagan', 'Jean-Jacques', 'j.pagan', 'toto', ..., 0),
-- NOUVEAU (OK) : mot de passe 'toto' chiffré via crypterssl() et compte actif
(1, 1, NULL, 1, 'Pagan', 'Jean-Jacques', 'j.pagan', 'HCy2kX8byPExMnNa/A6GjQ==', '0000-00-00', '0000-00-00', 'jean-jacques.pagan@montpellier.fr', '0605080709', '12 rue Jean Mermoz', 34500, '', '0000-00-00', '0000-00-00', 1),
```

> **Identifiants de connexion sur l'application web :**
> - **Identifiant :** `j.pagan`
> - **Mot de passe :** `toto`

---

## Étape 3 : Déploiement (`docker compose up`) et vérification

Dans la VM (`~/afpabike`) :

1. **Créer et protéger `.env` :**
   ```bash
   cp .env.example .env
   nano .env   # Remplace DB_ROOT_PASSWORD (ex: openssl rand -base64 24)
   chmod 600 .env
   ```

2. **Valider, builder et démarrer la stack :**
   ```bash
   docker compose config
   docker compose up -d --build
   ```

3. **Vérifier que les deux conteneurs sont `healthy` :**
   ```bash
   docker compose ps
   docker compose logs -f db
   docker compose logs -f web
   ```
   Test rapide en local dans la VM :
   ```bash
   curl -sS -o /dev/null -w "HTTP %{http_code}\n" http://127.0.0.1:8080/
   ```
   Tu dois obtenir `HTTP 200`.

---

## Étape 4 : Accès via tunnel SSH et nettoyage

### 1. Ouvrir le tunnel SSH depuis l'hôte
Dans **un autre terminal sur ta machine hôte** :
```bash
cd /home/ks/Documents/PROJETS/server-dev-php-mysql
vagrant ssh-config afpabike > /tmp/afpabike-ssh-config
ssh -F /tmp/afpabike-ssh-config -N -L 8080:127.0.0.1:8080 afpabike
```
Ouvre ensuite ton navigateur sur : **http://127.0.0.1:8080**

### 2. Arrêter et nettoyer
- Arrêter les conteneurs (conserve le volume `mysql_data`) :
  ```bash
  docker compose down
  ```
- Supprimer aussi la base de données (destructif : ré-exécutera le dump SQL au prochain `up`) :
  ```bash
  docker compose down --volumes
  ```
- Détruire la VM depuis l'hôte :
  ```bash
  vagrant destroy -f
  ```

---

## Deuxième temps : Améliorations possibles pour ce projet

Une fois la stack maîtrisée et fonctionnelle, voici les améliorations DevOps à proposer à l'équipe :

1. **Lire les identifiants BDD depuis les variables d'environnement en PHP**
   - Actuellement `web/configuration.php` lit `config_afpabike_dev.ini` avec un mot de passe en dur. L'idéal est d'utiliser `getenv('DB_PASSWORD')` pour n'avoir les secrets que dans `.env`.
2. **Ajouter un `.dockerignore`**
   - Exclure `.git`, `.vagrant`, `Vagrantfile`, `scripts/`, `note.md`, `.env` du contexte de build Docker pour accélérer `docker compose build` et éviter de copier des fichiers sensibles.
3. **Ajouter phpMyAdmin (avec un `profile: tools`)**
   - Comme dans `PROJET06.1`, ajouter un service `phpmyadmin` activable uniquement à la demande (`docker compose --profile tools up -d`).
4. **Sauvegardes automatisées de la base**
   - Mettre en place un script cron sur la VM qui exécute `docker compose exec -T db mysqldump ...` et exporte le dump hors de la VM.
5. **Reverse proxy HTTPS (Caddy ou Traefik)**
   - Indispensable avant toute mise en production réelle pour chiffrer le trafic HTTP.
