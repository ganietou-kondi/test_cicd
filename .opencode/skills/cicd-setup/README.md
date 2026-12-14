# Skill `cicd-setup`

Skill qui met en place **automatiquement** une chaîne CI/CD complète sur GitHub, sans aucune intervention humaine, et **sans jamais rien supprimer ni écraser**.
Il est conçu pour fonctionner avec **n'importe quel agent IA** capable d'exécuter des commandes shell.

## Ce que fait le skill

| Étape | Action |
|-------|--------|
| 1 | Création du dépôt GitHub (ou réutilisation s'il existe déjà) |
| 2 | Code de départ avec tests **uniquement si le projet est vide** (Node.js par défaut, Python en option) |
| 3 | Pipeline GitHub Actions : tests à chaque pull request et push sur la branche par défaut, **ajouté sans toucher aux workflows existants** |
| 4 | Protection de la branche par défaut : **2 code reviews obligatoires + tests verts**, **fusionnée** avec la protection existante |
| 5 | **CD** : `Dockerfile` généré automatiquement si absent, livraison (archive + release GitHub) et déploiement (image publiée, staging puis production) à chaque merge |
| 6 | Lancement et **suivi automatique** de la CI puis du CD, vérification de la configuration et rapport final |

**Aucune manipulation manuelle** : tu lances le skill, il pousse le projet, la CI puis le CD démarrent d'eux-mêmes et le script attend leur résultat. Seules exceptions : l'authentification GitHub (une fois) et, en mode `delivery`, l'approbation de la production.

## Comportement sur un projet déjà avancé

Le script est **non destructif** et relançable :

- Aucun fichier existant n'est supprimé ni remplacé.
- `package.json` : tout son contenu est conservé ; un script `test` est ajouté seulement s'il n'en existe pas (mise en forme normalisée).
- `.github/workflows/ci.yml` existant : jamais touché. Le workflow est ajouté sous `ci-setup.yml`, sauf si un job `test` existe déjà.
- Code de démarrage (`src/`, `tests/`) : ajouté **seulement** si le dépôt ne contient aucun code.
- `CODEOWNERS` / template de PR / `.gitignore` : créés seulement s'ils manquent.
- Remote `origin` existant pointant ailleurs : le script s'arrête au lieu de le réécrire.
- Historiques local/distant divergents : fusion `--allow-unrelated-histories`, sans force-push ; en cas de conflit, arrêt sans perte.
- Protection existante : ses réglages sont conservés et renforcés (reviews = max(existant, 2), contextes **ou** checks = union avec `test`, restrictions, bypass de review, `required_deployments` et options booléennes conservées).
- Si la branche par défaut est déjà protégée : le script pousse sur une branche `ci/setup-...` et ouvre une **Pull Request** au lieu de forcer.
- Workflow CD : ajouté sous `cd.yml` (ou `cd-setup.yml`), jamais à la place d'un workflow existant ; rien n'est ajouté si un workflow nommé `CD` existe.

## Structure

```
cicd-setup/
├── SKILL.md          # Instructions autonomes pour l'agent IA
├── README.md         # Ce fichier
└── scripts/
    └── setup.sh      # Script qui exécute toute la mise en place
```

## Prérequis

- `git` installé
- Une authentification GitHub, **au choix** :
  - GitHub CLI : `gh auth login` (le script dérive le jeton en mémoire avec `gh auth token`)
  - ou un token : `export GITHUB_TOKEN=ghp_xxx` (droits `repo` et `workflow`)
- Dépôt **public** de préférence (la protection de branche sur dépôt privé demande GitHub Pro/Team)
- `python3` ou `node` recommandé : sert à fusionner et vérifier la protection en JSON, sans perdre ses réglages

## Utilisation avec n'importe quel agent IA

### Cas 1 : l'agent gère les skills (Claude, etc.)
Installer `cicd-setup.skill` puis demander : *« Lance le skill CI/CD pour créer le dépôt mon-projet »*.

### Cas 2 : l'agent ne gère pas les skills (ChatGPT, Gemini, Copilot, Cursor, Aider...)
Donner à l'agent le dossier `cicd-setup/` (ou au minimum `SKILL.md` + `scripts/setup.sh`) avec ce prompt :

```text
Lis le fichier SKILL.md du dossier cicd-setup et exécute-le intégralement
pour créer le dépôt "mon-projet". Suis les étapes dans l'ordre, ne me pose
aucune question, lance scripts/setup.sh, fais la vérification obligatoire
et donne-moi le rapport final.
```

### Cas 3 : sans agent, à la main
```bash
bash scripts/setup.sh <nom_du_depot> [public|private] [node|python] [reviewer1,reviewer2] [dossier_projet] [deployment|delivery|none]
# exemple
bash scripts/setup.sh mon-projet public node alice,bob
# publier un projet local existant
bash scripts/setup.sh test_cicd public node "" ../test_cicd
```

### Installation dans OpenCode
```bash
mkdir -p ~/.config/opencode/skills
cp -a cicd-setup ~/.config/opencode/skills/cicd-setup
```
Le skill est alors découvert sous l'ID `cicd-setup` (global). Pour un seul projet : `.opencode/skills/cicd-setup/`.

## Partie CD : livraison et déploiement continus

Le skill ne s'arrête pas à la CI : il ajoute aussi le **CD** (workflow `.github/workflows/cd.yml`).

| Notion | Ce que ça veut dire ici |
|---|---|
| **CI** (intégration continue) | À chaque PR : les tests tournent, le merge est bloqué s'ils échouent |
| **Continuous Delivery** (livraison continue) | À chaque merge : un livrable prêt à l'emploi est produit automatiquement (archive + release GitHub). La mise en production peut rester soumise à approbation |
| **Continuous Deployment** (déploiement continu) | À chaque merge validé : déploiement automatique jusqu'à la production, sans clic humain |

### Chaîne du workflow `CD`
```
merge sur main -> verify (tests) -> package (archive + release) -> deploy-staging -> deploy-production
```
1. **`verify`** : relance les tests sur le commit mergé.
2. **`package`** : crée l'archive `<repo>-vAAAA.MM.JJ-<n>.tar.gz`, la garde comme artefact du run et publie une **release GitHub** (tag + notes générées). C'est la partie *delivery*.
3. **`deploy-staging`** puis **`deploy-production`** : déploiement dans les environnements GitHub du même nom. C'est la partie *deployment*.

### Que déploie-t-on ? (le Dockerfile est généré pour toi)
Si le projet n'a pas de `Dockerfile`, le script en **génère un automatiquement** (avec un `.dockerignore`), selon la stack détectée :

| Stack | Dockerfile généré |
|---|---|
| Node.js | `node:20-alpine`, `npm ci` / `npm install`, démarrage par `npm start` |
| Python | `python:3.12-slim`, `pip install -r requirements.txt` si présent |
| Java Maven | build multi-étapes (`mvn package`) puis image JRE 21 |
| Java Gradle | build multi-étapes (`gradle build`) puis image JRE 21 |
| Go | build multi-étapes puis image `alpine` |
| autre (PHP, Ruby, Rust, .NET...) | image générique contenant le projet (à remplacer par un Dockerfile adapté) |

Un `Dockerfile` existant n'est **jamais** modifié. Pour un projet **vide**, le skill crée aussi un petit serveur (Node, route `/health`) ou un `main.py` (Python), afin que l'image soit réellement déployable.

À chaque déploiement, le workflow :

| Élément | Effet |
|---|---|
| le `Dockerfile` | image construite et publiée sur GitHub Container Registry : `ghcr.io/<owner>/<repo>:<sha>` et `:staging` / `:production`, sans aucun secret à créer |
| `.github/deploy.sh` (optionnel) | script exécuté avec `DEPLOY_ENV` (staging ou production) et `DEPLOY_REF` : **point d'extension** pour pousser vers un serveur ou un cloud |

Les identifiants d'un serveur ou d'un cloud (clé SSH, token...) ne peuvent pas être inventés : ils se déclarent dans *Settings > Environments > Secrets*, jamais dans le code.

### Choisir le mode (6ᵉ argument)
| Mode | Comportement |
|---|---|
| `deployment` (défaut) | staging puis production automatiques. Le garde-fou humain est en amont : 2 reviews + tests verts avant le merge |
| `delivery` | staging automatique, mais **la production attend l'approbation du propriétaire** (relecteur obligatoire sur l'environnement `production`) |
| `none` | pas de CD, seulement la CI et la protection de branche |

```bash
bash scripts/setup.sh mon-projet public node alice,bob "" delivery
```

### Retour arrière (rollback)
Onglet *Actions* > workflow **CD** > *Run workflow*, puis renseigner `ref` avec un tag de release ou un SHA. Cette version est redéployée, sans créer de nouvelle release.

### Vérifier le CD
```bash
gh workflow list --repo <owner>/<repo>                              # CI et CD
gh api repos/<owner>/<repo>/environments --jq '.environments[].name'  # staging, production
gh run list --workflow CD --repo <owner>/<repo> --limit 3
gh release list --repo <owner>/<repo>
```
Quand le script pousse directement (dépôt neuf), la CI et le CD **démarrent aussitôt** et le script affiche leur résultat :
```
>> Suivi des workflows CI puis CD sur 3381b61 (attente max 900s)
   OK      CI
   OK      CD
```
Si la branche était déjà protégée, le CD démarre au merge de la PR de mise en place. En mode `delivery`, le job `deploy-production` reste « en attente de revue » (affiché `ATTENTE`) : c'est normal. Le script sort en **erreur** si un workflow échoue. Délai d'attente réglable : `WAIT_TIMEOUT=1800 bash scripts/setup.sh ...` (secondes).

## Règles de protection appliquées sur la branche par défaut

- Merge uniquement via pull request (pas de push direct)
- 2 approbations minimum
- Approbations annulées si le code change après la review
- Le job CI `test` doit être vert et la branche à jour
- Règle valable aussi pour les administrateurs
- Force-push et suppression de la branche interdits
- Les autres réglages déjà présents (historique linéaire, restrictions, etc.) sont conservés

## Vérifier que ça marche

```bash
gh api repos/<owner>/<repo>/branches/<branche_par_defaut>/protection
```
Attendus : `required_approving_review_count` = 2 (ou plus), check `test` présent (dans `contexts` ou `checks[].context`), `enforce_admins.enabled` = true.
(Le script parse le JSON, fait déjà cette vérification et s'arrête en erreur si la protection n'est pas appliquée.)

Vérifier l'exécution réelle du pipeline :
```bash
gh run list --repo <owner>/<repo> --limit 5
gh run watch <run-id> --repo <owner>/<repo> --exit-status
```

Test de bout en bout : créer une branche, ouvrir une PR, constater que le workflow se lance et que le merge reste bloqué sans 2 approbations, puis fermer la PR de test.

## Limites à connaître

- Un auteur ne peut pas approuver sa propre PR : les 2 reviews doivent venir de 2 autres comptes GitHub (paramètre `reviewers`, invités comme collaborateurs).
- CD : les environnements GitHub (et l'approbation manuelle du mode `delivery`) ne sont pas disponibles sur un dépôt **privé en plan gratuit** ; le workflow CD fonctionne mais sans règle d'approbation. Le déploiement automatique publie l'image sur GHCR. Le déploiement vers **votre** serveur ou cloud demande en plus un `.github/deploy.sh` et des identifiants (secrets de l'environnement) que le skill ne peut pas créer à votre place. Le `Dockerfile` généré est générique : une application à la configuration particulière peut demander un ajustement, et le suivi du CD le signalera par un `ECHEC`.
- Le push de `.github/workflows` exige le droit `workflow` sur le jeton : `gh auth refresh -h github.com -s workflow` (le script affiche cette commande si besoin).
- Stacks détectées automatiquement pour le workflow généré : **Node.js, Python, Java (Maven/Gradle), PHP, Go, Rust, Ruby, .NET**. Sur une stack non reconnue, la protection est quand même mise en place et un check `test` trivial est ajouté s'il n'existe aucun job `test`.
- Si la branche par défaut est déjà protégée, la Pull Request de mise en place doit elle-même être reviewée et mergée : le script ne contourne jamais la protection.
- Le script ne contient aucun secret et n'écrit jamais le token dans le remote git.
- Le script est relançable : si le dépôt existe déjà, il continue sans rien supprimer. Si une PR de mise en place est déjà ouverte et non mergée, une nouvelle PR peut être créée à la relance.
