---
name: cicd-setup
description: Met en place automatiquement une chaîne CI/CD complète sur GitHub, sans aucune intervention humaine - création ou réutilisation du dépôt, workflow GitHub Actions, protection de la branche par défaut avec 2 code reviews obligatoires et tests verts avant tout merge. Non destructif - ne supprime ni n'écrase rien, fonctionne aussi sur un projet déjà avancé, quelle que soit la stack (Node.js, Python, Java Maven/Gradle, PHP, Go, Rust, Ruby, .NET). À utiliser dès que l'utilisateur parle de CI/CD, CICD, pipeline, GitHub Actions, intégration continue, déploiement continu, protection de branche, code review obligatoire, "créer un dépôt avec les tests", ou veut initialiser un projet avec revue de code, même s'il ne dit pas explicitement "skill CI/CD".
---

# Skill : mise en place automatique d'un CI/CD sur GitHub

> Ce document est écrit pour être exécuté par **n'importe quel agent IA** capable de lancer des commandes shell
> (Claude, ChatGPT/Codex, Gemini, Copilot agent, Cursor, Aider, etc.).
> Il est autonome : tout ce qu'il faut savoir est ici. Ne pas improviser, suivre les étapes dans l'ordre.

## 1. Mission
Réaliser, **sans demander d'action à l'humain**, ces 5 choses :
1. Créer (ou réutiliser) un dépôt GitHub.
2. Y pousser un projet de départ avec des tests **seulement si le dépôt est vide**.
3. Ajouter un pipeline CI (GitHub Actions) qui lance les tests automatiquement, **sans écraser les workflows existants**.
4. Protéger la branche par défaut : aucun push direct, **2 approbations de code review + tests verts** obligatoires pour merger, **en conservant les réglages de protection déjà présents**.
5. Vérifier que tout est bien configuré, puis faire un rapport.

**Règle absolue : ne jamais supprimer ni écraser un fichier existant.** Le script n'ajoute que ce qui manque.

## 2. Paramètres
Si l'utilisateur n'en donne pas, utiliser les valeurs par défaut. **Ne pas poser de questions.**

| Paramètre | Défaut | Rôle |
|-----------|--------|------|
| `REPO_NAME` | `projet-cicd-<AAAAMMJJ>` | Nom du dépôt |
| `VISIBILITY` | `public` | `public` ou `private` (private = plan GitHub payant requis pour la protection) |
| `LANG` | `node` | `node` ou `python` (utilisé si le projet est vide / non détectable) |
| `REVIEWERS` | vide | Logins GitHub des relecteurs, séparés par des virgules |

Un 5ᵉ argument optionnel, `PROJECT_DIR`, permet de désigner explicitement le dossier local du projet à publier.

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
bash scripts/setup.sh "<REPO_NAME>" "<VISIBILITY>" "<LANG>" "<REVIEWERS>" ["<PROJECT_DIR>"]
```
Exemples :
```bash
bash scripts/setup.sh mon-projet public node alice,bob
bash scripts/setup.sh test_cicd public node "" ../test_cicd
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
4. **Si le projet est vide** seulement : ajoute `src/` et `tests/` (une fonction `add` et son test).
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
- si une Pull Request a été créée (branche déjà protégée) : son URL, à merger après review
- le rappel : *un auteur ne peut pas approuver sa propre PR, les 2 reviews doivent venir de 2 autres comptes*

## 8. Règles et gestion d'erreurs
- Ne jamais écrire de token ou de secret dans un fichier, un commit ou le remote git.
- Ne jamais supprimer ni écraser un fichier existant ; ne jamais forcer un push.
- Ne jamais pousser directement sur la branche par défaut après l'activation de la protection ; en cas de refus, passer par une branche + PR.
- Erreur 403/404 sur la protection : le dépôt est probablement privé sans plan payant. Expliquer et proposer de recréer en `public`.
- Le dépôt existe déjà : ne pas le supprimer, continuer avec les étapes restantes.
- Si une étape échoue, afficher l'erreur exacte, corriger, relancer. Ne pas inventer de succès.
