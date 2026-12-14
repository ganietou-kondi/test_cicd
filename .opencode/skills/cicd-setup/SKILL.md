---
name: cicd-setup
description: Met en place automatiquement une chaîne CI/CD complète sur GitHub, sans aucune intervention humaine - création ou réutilisation du dépôt, workflow GitHub Actions, protection de la branche par défaut avec 2 code reviews obligatoires et tests verts avant tout merge, puis CD (livraison continue avec release + archive, déploiement continu staging puis production). Non destructif - ne supprime ni n'écrase rien, fonctionne aussi sur un projet déjà avancé, quelle que soit la stack (Node.js, Python, Java Maven/Gradle, PHP, Go, Rust, Ruby, .NET). À utiliser dès que l'utilisateur parle de CI/CD, CICD, pipeline, GitHub Actions, intégration continue, déploiement continu, livraison continue, CD, delivery, deployment, release, protection de branche, code review obligatoire, "créer un dépôt avec les tests", ou veut initialiser un projet avec revue de code, même s'il ne dit pas explicitement "skill CI/CD".
---

# Skill : mise en place automatique d'un CI/CD sur GitHub

> Ce document est écrit pour être exécuté par **n'importe quel agent IA** capable de lancer des commandes shell
> (Claude, ChatGPT/Codex, Gemini, Copilot agent, Cursor, Aider, etc.).
> Il est autonome : tout ce qu'il faut savoir est ici. Ne pas improviser, suivre les étapes dans l'ordre.

## 1. Mission
Réaliser, **sans demander d'action à l'humain**, ces 6 choses :
1. Créer (ou réutiliser) un dépôt GitHub.
2. Y pousser un projet de départ avec des tests **seulement si le dépôt est vide**.
3. Ajouter un pipeline CI (GitHub Actions) qui lance les tests automatiquement, **sans écraser les workflows existants**.
4. Protéger la branche par défaut : aucun push direct, **2 approbations de code review + tests verts** obligatoires pour merger, **en conservant les réglages de protection déjà présents**.
5. **CD** : ajouter un pipeline de livraison et de déploiement (tests -> archive + release -> staging -> production), avec un `Dockerfile` **généré automatiquement** s'il manque, qui se déclenche à chaque merge sur la branche par défaut.
6. **Lancer et suivre** la CI puis le CD, attendre leur résultat et faire un rapport.

**Aucune manipulation manuelle.** Le lancement du skill suffit : le script pousse le projet, ce push déclenche tout seul la CI puis le CD, et le script attend leur fin avant de répondre. Les seules exceptions, inévitables, sont l'authentification GitHub (une fois) et, en mode `delivery`, l'approbation de la production par le propriétaire.

**Règle absolue : ne jamais supprimer ni écraser un fichier existant.** Le script n'ajoute que ce qui manque.

## 2. Paramètres
Si l'utilisateur n'en donne pas, utiliser les valeurs par défaut. **Ne pas poser de questions.**

| Paramètre | Défaut | Rôle |
|-----------|--------|------|
| `REPO_NAME` | `projet-cicd-<AAAAMMJJ>` | Nom du dépôt |
| `VISIBILITY` | `public` | `public` ou `private` (private = plan GitHub payant requis pour la protection) |
| `LANG` | `node` | `node` ou `python` (utilisé si le projet est vide / non détectable) |
| `REVIEWERS` | vide | Logins GitHub des relecteurs, séparés par des virgules |
| `DEPLOY_MODE` | `deployment` | `deployment` : la production est déployée automatiquement après merge. `delivery` : la production attend l'approbation du propriétaire. `none` : pas de CD |

Un 5ᵉ argument optionnel, `PROJECT_DIR`, permet de désigner explicitement le dossier local du projet à publier.
Le 6ᵉ argument est `DEPLOY_MODE`.

## 3. Authentification (une des deux options suffit)
- **Option A** : GitHub CLI connecté (`gh auth status` doit réussir). Le script récupère alors le jeton en mémoire avec `gh auth token` (jamais écrit sur disque).
- **Option B** : variable d'environnement `GITHUB_TOKEN` (Personal Access Token avec les droits `repo`). Le script l'utilise via `curl`, `gh` n'est alors pas nécessaire.

Vérifier (la commande doit afficher `auth OK`) :
```bash
git --version
if gh auth status >/dev/null 2>&1 || [ -n "${GITHUB_TOKEN:-}" ]; then echo "auth OK"; else echo "auth KO"; fi
```
Contrôler aussi le compte attendu :
```bash
if [ -n "${GITHUB_TOKEN:-}" ]; then
  curl -sS -H "Authorization: Bearer $GITHUB_TOKEN" https://api.github.com/user | grep -m1 '"login"'
else
  gh api /user --jq .login
fi
```
Si aucune des deux options n'est disponible : dire en une phrase à l'humain de lancer `gh auth login` ou de définir `GITHUB_TOKEN`, puis reprendre. C'est la seule intervention humaine tolérée.

## 4. Exécution
Le script fourni fait tout le travail de façon déterministe. Le lancer depuis la racine du skill :
```bash
bash scripts/setup.sh "<REPO_NAME>" "<VISIBILITY>" "<LANG>" "<REVIEWERS>" ["<PROJECT_DIR>"] ["<DEPLOY_MODE>"]
```
Exemples :
```bash
bash scripts/setup.sh mon-projet public node alice,bob
bash scripts/setup.sh test_cicd public node "" ../test_cicd
bash scripts/setup.sh mon-projet public node alice,bob "" delivery   # production avec approbation manuelle
bash scripts/setup.sh mon-projet public node "" "" none             # CI + protection seulement
```

Le script accepte trois situations :
- le dossier `./<REPO_NAME>` existe déjà (git ou non) : il est utilisé et publié sans être écrasé ;
- le répertoire courant est un dépôt git nommé `<REPO_NAME>` : il est utilisé ;
- aucun dossier local : le dépôt distant est créé puis cloné.

Si l'agent ne peut pas lancer le script (pas de shell), il doit exécuter à la main les mêmes actions, décrites en section 5.

## 5. Ce que le script fait (référence pour exécution manuelle)
1. Crée le dépôt `OWNER/REPO` **s'il n'existe pas** (sinon continue dessus). `auto_init` n'est activé que s'il n'y a aucun projet local à publier, pour éviter un historique divergent.
2. Utilise le dossier local existant (`./REPO`, répertoire courant, ou `PROJECT_DIR`) ou clone le dépôt, puis se place sur la branche par défaut.
3. Détecte la stack réelle du projet : `package.json` → node, `pyproject.toml`/`requirements.txt`/`setup.py` → python, `pom.xml` → maven, `build.gradle(.kts)` → gradle, `composer.json` → php, `go.mod` → go, `Cargo.toml` → rust, `Gemfile` → ruby, `*.sln`/`*.csproj` → dotnet. Sinon stack générique.
4. **Si le projet est vide** seulement : ajoute `src/` et `tests/` (une fonction `add` et son test) ainsi qu'un point d'entrée déployable : serveur HTTP minimal `src/index.js` avec route `/health` et script `start` (Node), ou `src/main.py` (Python).
5. **Node** : conserve `package.json` tel quel et ajoute un script `test` s'il manque (jest, vitest, mocha ou `node --test` selon les dépendances). **Python** : ne modifie pas `requirements.txt`.
6. Ajoute `.github/workflows/ci.yml` (ou `ci-setup.yml` si `ci.yml` existe déjà) : déclenché sur `pull_request` et sur `push` vers la branche par défaut, un job nommé **`test`** qui installe les dépendances et lance les tests. Si un job `test` existe déjà, aucun workflow n'est ajouté.
7. Crée `.github/pull_request_template.md`, `.github/CODEOWNERS` et un `.gitignore` **seulement s'ils manquent**.
8. Commit puis push :
   - réconciliation non destructive avec `origin/<branche>` (`merge --allow-unrelated-histories`) si les historiques diffèrent ;
   - push direct sur la branche par défaut si elle n'est pas protégée ;
   - **sinon** branche `ci/setup-...` + **Pull Request** automatique (jamais de contournement de la protection, jamais de force-push).
9. Invite les `REVIEWERS` comme collaborateurs (permission `push`).
10. Active/renforce la protection de la branche par défaut via `PUT /repos/{owner}/{repo}/branches/{branche}/protection` :
    - si aucune protection n'existe :
      ```json
      {
        "required_status_checks": { "strict": true, "contexts": ["test"] },
        "enforce_admins": true,
        "required_pull_request_reviews": {
          "required_approving_review_count": 2,
          "dismiss_stale_reviews": true
        },
        "restrictions": null,
        "allow_force_pushes": false,
        "allow_deletions": false
      }
      ```
    - si une protection existe : lecture (`GET`), fusion (reviews = max(existant, 2), contextes **ou** checks = union avec `test`, restrictions, bypass de review, required_deployments et options booléennes conservés), puis `PUT`. Rien n'est perdu, y compris les `checks` au format objet.

## 5 bis. Partie CD : livraison et déploiement continus
Sauf `DEPLOY_MODE=none`, le script ajoute le workflow `.github/workflows/cd.yml` (ou `cd-setup.yml` s'il existe déjà un `cd.yml` ; rien n'est ajouté si un workflow nommé `CD` existe). Il ne remplace jamais un workflow existant.

**Définitions utilisées dans ce skill**
- **Continuous Delivery (livraison continue)** : chaque merge produit automatiquement un livrable prêt à être mis en production (archive + release GitHub). La mise en production peut rester soumise à une approbation humaine.
- **Continuous Deployment (déploiement continu)** : chaque merge validé (tests verts + 2 reviews) est déployé automatiquement, jusqu'à la production, sans clic humain.

**Chaîne du workflow `CD`** (déclenché sur `push` vers la branche par défaut, donc après merge d'une PR) :
1. `verify` : relance les mêmes tests que la CI sur le commit mergé.
2. `package` (**delivery**) : construit l'archive `dist/<repo>-vAAAA.MM.JJ-<n>.tar.gz` (`git archive`), la publie comme artefact du run, puis crée une **release GitHub** (tag `vAAAA.MM.JJ-<n>`, notes générées).
3. `build` : construit l'image Docker (si un `Dockerfile` existe) et la publie une seule fois sur GHCR avec le tag du commit.
4. `deploy-staging` (**deployment**) : déploie dans l'environnement GitHub `staging`, automatiquement.
5. `deploy-production` (**deployment**) : déploie dans l'environnement `production`, après `staging`.

**Dockerfile généré automatiquement.** Si aucun `Dockerfile` n'existe à la racine, le script en crée un (avec un `.dockerignore`) adapté à la stack détectée : Node.js, Python, PHP/Laravel, Java Maven, Java Gradle, Go ; une image générique pour les autres stacks (Ruby, Rust, .NET...). Un `Dockerfile` existant n'est **jamais** modifié. Le Dockerfile généré est volontairement générique : pour une application avec une configuration particulière, il peut demander un ajustement ultérieur, et cela se verra dans le run du CD.

**Que fait concrètement l'étape de déploiement** (détection à l'exécution) :
- le `Dockerfile` (existant ou généré) -> l'image est construite et publiée sur GitHub Container Registry (`ghcr.io/<owner>/<repo>`, tag `<sha>`, puis re-taguée `staging` ou `production`), avec le `GITHUB_TOKEN` du workflow, sans aucun secret à créer ;
- **n'importe quelle image Docker** peut être déployée : en lançant le workflow CD à la main (`workflow_dispatch`), le champ `image` (ex. `ghcr.io/owner/app:tag` ou `docker.io/nginx:latest`) remplace la construction depuis le `Dockerfile` ;
- en plus, si `.github/deploy.sh` existe -> il est exécuté avec `DEPLOY_ENV` (`staging` ou `production`), `DEPLOY_REF` et `IMAGE` (l'image à déployer) : c'est le **point d'extension** pour pousser vers un serveur ou un cloud (leurs identifiants se déclarent dans les secrets de l'environnement GitHub, ils ne peuvent pas être inventés par le skill) ;
- si aucune cible n'est possible (`DEPLOY_MODE=none`), pas de CD.

**Modes**
- `deployment` (défaut) : environnements `staging` et `production` créés sans règle manuelle. Le garde-fou humain est déjà en amont (2 reviews + tests verts avant le merge).
- `delivery` : l'environnement `production` est créé avec le propriétaire comme **relecteur obligatoire** : le job `deploy-production` attend son approbation.
- `none` : aucun workflow CD ni environnement.

**Retour arrière (rollback)** : lancer le workflow `CD` à la main (`workflow_dispatch`) en renseignant `ref` avec un tag de release ou un SHA ; ce run redéploie cette version sans créer de nouvelle release.

**Ordre important** : le script crée les environnements via `PUT /repos/{owner}/{repo}/environments/{staging|production}` **avant** le premier push, pour que les règles (approbation en mode `delivery`) soient en place quand le premier run du CD démarre.

**Suivi automatique** : après le push et la protection, le script interroge l'API Actions pour le commit poussé, attend la fin de la CI puis du CD (15 min max, réglable avec `WAIT_TIMEOUT` en secondes), affiche `OK` / `ECHEC` / `ATTENTE` pour chaque workflow, et **sort en erreur si un workflow échoue**. Un job `deploy-production` en attente d'approbation (mode `delivery`) compte comme terminé pour l'attente. Sur un dépôt privé en plan gratuit, les environnements sont indisponibles : le script le signale, le workflow CD reste actif mais sans règle d'approbation.

## 6. Vérification obligatoire (ne pas déclarer "terminé" avant)
```bash
gh api repos/OWNER/REPO/branches/BRANCHE_DEFAUT/protection
# ou : curl -sS -H "Authorization: Bearer $GITHUB_TOKEN" https://api.github.com/repos/OWNER/REPO/branches/BRANCHE_DEFAUT/protection
```
Contrôler dans la réponse :
- `required_approving_review_count` ≥ **2**
- `required_status_checks.contexts` (ou les `checks[].context`) contient **`test`** (ainsi que les contextes préexistants)
- `enforce_admins.enabled` = **true**

Le script fait cette vérification en parsant le JSON (et non avec un `grep` fragile) et sort en erreur si elle échoue.

Vérifier aussi que le pipeline s'exécute réellement :
```bash
gh run list --repo OWNER/REPO --limit 5
gh run watch <run-id> --repo OWNER/REPO --exit-status
```
Test de bout en bout recommandé : créer une branche `test/ci-check`, y pousser un commit, ouvrir une PR, constater que le workflow `CI` démarre et que le merge est bloqué sans 2 approbations. Fermer ensuite la PR de test sans la merger.

**Vérification de la partie CD** (sauf `DEPLOY_MODE=none`) :
```bash
gh workflow list --repo OWNER/REPO                         # doit lister CI et CD
gh api repos/OWNER/REPO/environments --jq '.environments[].name'   # staging et production
```
Quand le script pousse directement sur la branche par défaut (dépôt neuf ou non protégé), la CI et le CD **démarrent tout de suite** et le script les suit lui-même. Si la branche était déjà protégée (Pull Request de mise en place), le CD démarre au merge de cette PR. Contrôles : `gh run list --workflow CD --repo OWNER/REPO --limit 3`, `gh release list --repo OWNER/REPO`, et l'image `ghcr.io/OWNER/REPO` dans l'onglet Packages. En mode `delivery`, le job `deploy-production` reste en attente d'approbation : c'est le comportement attendu.

## 6 bis. Installation du skill dans OpenCode
Copier le dossier dans le répertoire global des skills, en conservant l'ID `cicd-setup` :
```bash
mkdir -p ~/.config/opencode/skills
cp -a cicd-setup ~/.config/opencode/skills/cicd-setup
```
Le fichier doit être `~/.config/opencode/skills/cicd-setup/SKILL.md` avec `scripts/setup.sh` à côté. OpenCode le découvre automatiquement (rechargement à chaud) ; il peut aussi être installé dans `.opencode/skills/` pour un projet.

## 7. Rapport final (court)
Fournir à l'humain :
- l'URL du dépôt
- la liste de ce qui est protégé
- ce qui a été ajouté et ce qui a été conservé (aucun fichier supprimé)
- le résultat de la vérification
- le mode CD appliqué (`deployment`, `delivery` ou `none`), les environnements créés si le `Dockerfile` a été généré ou était déjà présent, l'état de la CI et du CD (résultat du suivi) et l'image publiée
- si une Pull Request a été créée (branche déjà protégée) : son URL, à merger après review
- le rappel : *un auteur ne peut pas approuver sa propre PR, les 2 reviews doivent venir de 2 autres comptes*

## 8. Règles et gestion d'erreurs
- Ne jamais écrire de token ou de secret dans un fichier, un commit ou le remote git.
- Ne jamais supprimer ni écraser un fichier existant ; ne jamais forcer un push.
- Ne jamais pousser directement sur la branche par défaut après l'activation de la protection ; en cas de refus, passer par une branche + PR.
- Erreur 403/404 sur la protection : le dépôt est probablement privé sans plan payant. Expliquer et proposer de recréer en `public`.
- Le dépôt existe déjà : ne pas le supprimer, continuer avec les étapes restantes.
- CD : ne jamais écrire de secret de déploiement (clé SSH, token cloud) dans un fichier ou un workflow ; ils se déclarent dans Settings > Environments > Secrets. Ne pas inventer de succès de déploiement : reporter fidèlement le résultat du suivi (`OK`, `ECHEC`, `ATTENTE`).
- Si le push est refusé à cause du droit `workflow` manquant sur le jeton, lancer `gh auth refresh -h github.com -s workflow` (ou utiliser un token avec les scopes `repo` + `workflow`), puis relancer le script : il est relançable sans rien casser.
- Si le suivi signale un échec de la CI ou du CD, afficher l'erreur (`gh run view <run-id> --log-failed`), corriger la cause, puis relancer.
- Si une étape échoue, afficher l'erreur exacte, corriger, relancer. Ne pas inventer de succès.
