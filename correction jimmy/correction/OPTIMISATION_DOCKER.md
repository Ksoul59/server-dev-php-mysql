# Proposition d'optimisation Docker

Les fichiers `Dockerfile` et `docker-compose.yml` d'origine sont conservés sans
modification. La proposition se trouve dans :

- `Dockerfile.optimized` ;
- `Dockerfile.optimized.dockerignore` ;
- `docker-compose.optimized.yml` ;
- `config_afpabike_docker.ini`.

## Corrections et gains

| Correction | Pourquoi | Gain attendu |
|---|---|---|
| Retrait de `nano`, `vim`, SSH, netcat, `dos2unix` et du client MySQL | Ces outils ne participent pas à l'exécution de PHP/Apache | Image plus petite, build plus rapide, moins de paquets à maintenir et moins de vulnérabilités potentielles |
| Installation des extensions PHP en une commande avec `-j$(nproc)` | L'ancienne commande `docker-php-ext-enable` était inutile après `docker-php-ext-install` | Moins de couches et compilation parallèle |
| Contexte de build filtré | La base locale, le dump et les fichiers Compose n'ont pas à être envoyés au builder web | Transfert du contexte plus rapide et meilleure isolation des données |
| `COPY --link --chown` et ordre des copies | BuildKit peut mieux conserver les couches inchangées et aucun `RUN chown` n'est requis | Rebuilds plus rapides et moins de couches |
| Hôte de base `db` au lieu de `172.18.0.2` | Compose fournit un DNS interne ; une adresse de conteneur peut changer | Connexion fiable après recréation des conteneurs |
| `healthcheck` MySQL avec `condition: service_healthy` | L'ordre de démarrage seul ne garantit pas que MySQL accepte déjà les connexions | Suppression du `sleep 10` fragile et démarrage déterministe |
| Initialisation native de l'image MySQL | `MYSQL_DATABASE` et `MYSQL_USER` créent la base, l'utilisateur et ses droits au premier démarrage | Suppression du script GRANT, du mot de passe root utilisé par le conteneur web et du client MySQL web |
| Suppression des volumes anonymes du service web | Ils masquaient le contenu de l'image et pouvaient conserver une version obsolète du code | Déploiement reproductible et suppression de volumes inutiles |
| Volume nommé pour MySQL | Docker gère le stockage et ses permissions | Meilleure portabilité et souvent de meilleures performances hors Linux natif |
| Suppression du port hôte `3306` | Seul le service web a besoin d'accéder à MySQL | Surface réseau réduite et absence de conflit avec un MySQL local |
| Réseau Compose automatique et retrait de `container_name` | Un réseau externe ne devrait pas être précréé, et les noms fixes empêchent plusieurs projets identiques de coexister | Démarrage sans préparation manuelle et meilleure isolation |
| Limites `cpus`/`mem_limit` au niveau du service | `deploy` vise d'abord le mode Swarm et son comportement dépend des versions/outils | Limites explicites pour une utilisation locale avec Docker Compose |

## Détail des lignes supprimées, modifiées et ajoutées

Les numéros ci-dessous correspondent aux versions actuelles des fichiers. Les
fichiers d'origine ne sont pas modifiés : une ligne dite « supprimée » signifie
qu'elle n'a pas été reprise dans la variante optimisée.

### 1. Retrait des outils inutiles de l'image web

- **Supprimées :** `Dockerfile`, lignes 3 à 4 : installation de `nano`,
  `openssh-server`, `vim`, `dos2unix` et `netcat-traditional`.
- **Supprimée :** `Dockerfile`, ligne 9 : installation de
  `default-mysql-client`.
- **Supprimées :** `Dockerfile`, lignes 35 à 38 : copie, permission et
  conversion du script `grant_bdd.sh`.
- **Ajoutées :** `Dockerfile.optimized`, lignes 9 à 12 : commentaire
  expliquant la suppression de ces paquets.

### 2. Regroupement de l'installation PHP et Apache

- **Modifiées :** `Dockerfile`, lignes 7 à 8 : les deux commandes
  d'installation et d'activation des extensions sont remplacées.
- **Déplacée et regroupée :** `Dockerfile`, ligne 12 : activation de
  `rewrite`.
- **Ajoutées :** `Dockerfile.optimized`, lignes 13 à 14 : une commande unique
  installe `mysqli` et `pdo_mysql` en parallèle, puis active `rewrite`.

### 3. Filtrage du contexte de build

- **Fichier ajouté :** `Dockerfile.optimized.dockerignore`, lignes 1 à 12.
- **Ajoutée :** ligne 5, exclusion globale avec `**`.
- **Ajoutées :** lignes 6 à 12, réinclusion des seuls dossiers et fichiers
  nécessaires au build web.
- **Aucune ligne supprimée :** il n'existait pas de `.dockerignore` dans la
  version d'origine.

### 4. Optimisation des copies et du cache BuildKit

- **Modifiées :** `Dockerfile`, lignes 20 à 24 : les `COPY` simples sont
  remplacés par des copies avec cache et propriétaire explicite.
- **Ajoutée :** `Dockerfile.optimized`, ligne 1 : activation de la syntaxe
  Dockerfile BuildKit.
- **Ajoutées :** `Dockerfile.optimized`, lignes 16 à 21 : explication de
  `--link`, `--chown` et de l'ordre des couches.
- **Ajoutées :** `Dockerfile.optimized`, lignes 22 à 24 et 29 à 30 : copies
  avec `--link --chown=33:33`.

#### Proposition 1 — conserver plusieurs `COPY`

C'est la proposition actuellement implémentée dans `Dockerfile.optimized` :

```dockerfile
COPY --link --chown=33:33 ./files/ /var/www/files/
COPY --link --chown=33:33 ./modules/ /var/www/modules/
COPY --link --chown=33:33 ./web/ /var/www/html/
COPY --link --chown=33:33 \
    ./config_afpabike_docker.ini /var/www/files/config_afpabike_dev.ini
```

Chaque répertoire produit une couche indépendante. Si seul un fichier du dossier
`web` change, BuildKit peut réutiliser les couches de `files` et `modules`. Cette
solution donne donc un cache plus fin et des rebuilds plus rapides lorsque les
sources changent souvent. Elle permet aussi de conserver l'organisation actuelle
du projet et de renommer `web` en `html` uniquement dans l'image.

En contrepartie, le Dockerfile contient quatre instructions `COPY` et l'image
possède plusieurs couches de sources. Avec `COPY --link`, ce nombre de couches
n'est généralement pas pénalisant.

#### Proposition 2 — créer un répertoire de regroupement

Il est possible de préparer un seul répertoire dont l'arborescence correspond
exactement à la destination `/var/www` :

```text
docker-root/
├── files/
│   ├── afpabike/
│   └── config_afpabike_dev.ini   # DB_HOST = db
├── modules/
└── html/                         # contenu actuel de web/
```

Le Dockerfile ne contient alors qu'une copie pour l'application :

```dockerfile
COPY --link --chown=33:33 ./docker-root/ /var/www/
```

Le dossier actuel `web` doit devenir `docker-root/html`, car Apache sert
`/var/www/html`. La configuration Docker doit également être placée directement
dans `docker-root/files/config_afpabike_dev.ini`. Si elle reste à la racine du
projet, une deuxième instruction `COPY` restera nécessaire.

Cette solution rend le Dockerfile plus court, ne crée qu'une couche applicative
et permet de voir immédiatement la structure finale de l'image. En revanche,
toute modification dans `files`, `modules` ou `html` invalide l'ensemble de la
couche. Le rebuild peut donc recopier toute l'application alors qu'un seul
répertoire a changé. Il faut aussi réorganiser les sources ou maintenir une copie
supplémentaire de ces sources, avec un risque de désynchronisation.

| Critère | Proposition 1 : copies séparées | Proposition 2 : répertoire regroupé |
|---|---|---|
| Nombre de `COPY` applicatifs | 4, configuration comprise | 1 |
| Cache de build | Fin, par répertoire | Global pour toute l'application |
| Rebuild après une petite modification | Copie seulement la couche concernée | Recopie toute la couche applicative |
| Organisation du dépôt | Inchangée | À réorganiser ou à dupliquer |
| Lisibilité du Dockerfile | Plusieurs destinations explicites | Une seule copie très lisible |
| Risque de désynchronisation | Aucun | Présent si `docker-root` duplique les sources |

La proposition 1 est préférable pendant le développement pour profiter du
cache. La proposition 2 est intéressante si `docker-root` devient l'organisation
principale du projet, et non une copie maintenue manuellement.

### 5. Remplacement de l'adresse IP MySQL par le DNS Compose

- **Remplacée :** `config_afpabike_dev.ini`, ligne 8 :
  `DB_HOST = 172.18.0.2`.
- **Ajoutées :** `config_afpabike_docker.ini`, lignes 8 à 10 : explication et
  valeur stable `DB_HOST = db`.
- **Modifiée :** `Dockerfile`, ligne 24 : la configuration d'origine n'est plus
  copiée dans la variante.
- **Ajoutées :** `Dockerfile.optimized`, lignes 26 à 30 : copie de la nouvelle
  configuration Docker vers le chemin attendu par PHP.

### 6. Attente de la disponibilité réelle de MySQL

- **Modifiées :** `docker-compose.yml`, lignes 15 à 16 : le `depends_on`
  simple est remplacé par une condition de santé.
- **Supprimées :** `Dockerfile`, lignes 40 à 44 : ancien contournement avec
  attente fixe et exécution commentée de `grant_bdd.sh`.
- **Ajoutées :** `docker-compose.optimized.yml`, lignes 12 à 17 :
  `depends_on` avec `condition: service_healthy`.
- **Ajoutées :** `docker-compose.optimized.yml`, lignes 53 à 60 : commande
  `mysqladmin ping`, intervalle, délai et nombre de tentatives.

### 7. Initialisation native de MySQL

- **Supprimée :** `Dockerfile`, ligne 9 : le conteneur web n'installe plus le
  client MySQL.
- **Supprimées :** `Dockerfile`, lignes 25 à 38 : le dump et les scripts de
  droits ne sont plus copiés dans l'image web.
- **Conservées et commentées :** `docker-compose.yml`, lignes 38 à 45,
  remplacées par `docker-compose.optimized.yml`, lignes 38 à 51.
- **Modifiée :** le montage du dump devient en lecture seule et prend un nom
  ordonné, `10-schema.sql`, ligne 51 du Compose optimisé.

### 8. Suppression des volumes anonymes du service web

- **Supprimées :** `docker-compose.yml`, lignes 10 à 14 : bind mount de
  `./src` et volumes anonymes de `files`, `modules` et `html`.
- **Aucun remplacement fonctionnel :** le code est directement fourni par les
  `COPY` du `Dockerfile.optimized`, lignes 22 à 24.
- **Ajoutées :** `docker-compose.optimized.yml`, lignes 32 à 33 : commentaire
  expliquant pourquoi ces volumes ne sont pas recréés.

### 9. Passage à un volume MySQL nommé

- **Modifiée :** `docker-compose.yml`, ligne 44 : le bind mount
  `./db-data:/var/lib/mysql` est remplacé.
- **Ajoutée :** `docker-compose.optimized.yml`, ligne 50 : montage du volume
  nommé `db-data`.
- **Ajoutées :** `docker-compose.optimized.yml`, lignes 76 à 79 : déclaration
  et explication du volume nommé.

### 10. Suppression de l'exposition publique de MySQL

- **Supprimées :** `docker-compose.yml`, lignes 46 à 47 : publication du port
  hôte `3306`.
- **Aucun remplacement nécessaire :** `web` utilise directement `db:3306` sur
  le réseau Compose.
- **Ajoutées :** `docker-compose.optimized.yml`, lignes 73 à 74 : commentaire
  expliquant l'absence de port publié.

### 11. Réseau automatique et noms de conteneurs

- **Supprimées :** `docker-compose.yml`, lignes 7 et 37 :
  `container_name: web` et `container_name: db`.
- **Supprimées :** `docker-compose.yml`, lignes 17 à 18 et 48 à 49 :
  rattachement manuel des services à `webnet2`.
- **Supprimées :** `docker-compose.yml`, lignes 64 à 68 : déclaration du
  réseau externe.
- **Aucune ligne ajoutée :** Compose crée automatiquement un réseau privé et
  fournit les noms DNS des services.

### 12. Limites de ressources compatibles avec Docker Compose

- **Supprimées :** `docker-compose.yml`, lignes 26 à 33 pour `web` et lignes
  55 à 62 pour `db` : blocs `deploy.resources`.
- **Ajoutées :** `docker-compose.optimized.yml`, lignes 22 à 24 pour `web` et
  lignes 64 à 65 pour `db` : `cpus` et `mem_limit` au niveau du service.

### Emplacement du nom et du tag de l'image web

Le Compose optimisé ne fixe pas actuellement le nom de l'image. Pour le faire,
ajouter après la ligne 5 de `docker-compose.optimized.yml` :

```yaml
    image: afpabike-web:1.0
```

Cette ligne est **optionnelle et non ajoutée** à la proposition actuelle :
`afpabike-web` est le nom et `1.0` est le tag.

## Validation et lancement

Valider la configuration sans lancer de conteneur :

```bash
docker compose -f docker-compose.optimized.yml config --quiet
```

Lancer la variante sous un nom de projet distinct :

```bash
docker compose -p afpabike-optimized \
  -f docker-compose.optimized.yml up --build -d
```

L'application est ensuite disponible sur `http://localhost:1234`.

Le dump SQL placé dans `/docker-entrypoint-initdb.d` n'est joué que lorsque le
volume MySQL est vide. Pour cette raison, la variante utilise un nouveau volume
nommé et ne touche pas au dossier `./db-data` de la version d'origine.

Pour un usage en production, les mots de passe applicatifs devraient aussi être
externalisés dans des secrets. Cela demanderait une petite adaptation de
l'application PHP, qui lit actuellement ces valeurs depuis un fichier INI.
