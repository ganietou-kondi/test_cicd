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
| 5 | Vérification automatique de la configuration et rapport final |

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
bash scripts/setup.sh <nom_du_depot> [public|private] [node|python] [reviewer1,reviewer2] [dossier_projet]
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
- Stacks détectées automatiquement pour le workflow généré : **Node.js, Python, Java (Maven/Gradle), PHP, Go, Rust, Ruby, .NET**. Sur une stack non reconnue, la protection est quand même mise en place et un check `test` trivial est ajouté s'il n'existe aucun job `test`.
- Si la branche par défaut est déjà protégée, la Pull Request de mise en place doit elle-même être reviewée et mergée : le script ne contourne jamais la protection.
- Le script ne contient aucun secret et n'écrit jamais le token dans le remote git.
- Le script est relançable : si le dépôt existe déjà, il continue sans rien supprimer. Si une PR de mise en place est déjà ouverte et non mergée, une nouvelle PR peut être créée à la relance.
