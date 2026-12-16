# =============================================================================
# Dockerfile — Serveur Web PHP 8.2 + Apache pour AfpaBike
# =============================================================================
# Rôle DevOps : Construire une image légère, propre et reproductible pour
# héberger l'application PHP, sans outils inutiles (ex: openssh-server) et
# sans logique d'initialisation BDD qui appartient au conteneur MySQL.

FROM php:8.2-apache

# -----------------------------------------------------------------------------
# 1. Installation des paquets système strictement nécessaires
# -----------------------------------------------------------------------------
# - default-mysql-client : permet de tester la connexion à MySQL depuis le
#   conteneur web si besoin (debug).
# - On nettoie /var/lib/apt/lists/* à la fin pour réduire la taille de l'image.
# - Suppression de openssh-server, vim, nano, dos2unix, netcat-traditional
#   (inutiles en production/conteneur : on édite sur l'hôte/VM, pas dans le conteneur).
RUN apt-get update \
    && apt-get install -y --no-install-recommends default-mysql-client \
    && rm -rf /var/lib/apt/lists/*

# -----------------------------------------------------------------------------
# 2. Installation et activation des extensions PHP pour MySQL
# -----------------------------------------------------------------------------
# L'application utilise PDO et mysqli pour communiquer avec la base de données.
RUN docker-php-ext-install mysqli pdo pdo_mysql \
    && docker-php-ext-enable pdo_mysql mysqli

# -----------------------------------------------------------------------------
# 3. Activation du module Apache mod_rewrite
# -----------------------------------------------------------------------------
# Nécessaire pour la réécriture d'URL (routage de l'application).
RUN a2enmod rewrite

# -----------------------------------------------------------------------------
# 4. Copie du code source et de la configuration dans le conteneur
# -----------------------------------------------------------------------------
# /var/www/html/    -> Racine web servie par Apache (DocumentRoot)
# /var/www/modules/ -> Classes métier PHP (hors DocumentRoot pour la sécurité)
# /var/www/files/   -> Templates HTML, SQL et fichier .ini de configuration
COPY ./modules/ /var/www/modules/
COPY ./files/ /var/www/files/
COPY ./web/ /var/www/html/

# On écrase files/config_afpabike_dev.ini (qui contenait C:/wamp64/) par la
# version adaptée à Docker (PATH_HOME=/var/www/ et DB_HOST=db).
COPY ./config_afpabike_dev.ini /var/www/files/config_afpabike_dev.ini

# NOTE DEVOPS (Conflits résolus) :
# - Le COPY vers /docker-entrypoint-initdb.d/ a été supprimé : ce dossier
#   n'est exécuté que par l'image officielle MySQL, pas par php:8.2-apache !
# - Les scripts grant_bdd.sql / grant_bdd.sh ont été supprimés : l'image
#   mysql:8.0 crée automatiquement l'utilisateur MYSQL_USER et lui donne tous
#   les droits sur MYSQL_DATABASE au premier démarrage.
