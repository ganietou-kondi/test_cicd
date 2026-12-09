# test_cicd

[![CI](https://github.com/ganietou-kondi/test_cicd/actions/workflows/ci.yml/badge.svg)](https://github.com/ganietou-kondi/test_cicd/actions/workflows/ci.yml)

Petit projet Node.js utilisé pour démontrer la mise en place automatique d'une
chaîne CI/CD avec GitHub Actions via le skill [`cicd-setup`](../cicd-setup).

## Fonctionnalités

- Opérations arithmétiques de base : addition, soustraction, multiplication, division.
- Tests automatisés avec le lanceur de tests natif de Node.js (`node:test`).
- Pipeline GitHub Actions qui exécute les tests à chaque pull request et à chaque
  push sur la branche par défaut.
- Protection de la branche `main` : pull request obligatoire, 2 approbations et
  check `test` vert avant tout merge.

## Prérequis

- Node.js 20 ou supérieur (le workflow CI utilise Node.js 20).

## Installation

```bash
npm install
```

Ce projet n'a aucune dépendance externe : la commande crée simplement le
`package-lock.json` si nécessaire.

## Utilisation

```bash
node src/index.js
# ou
npm start
```

Exemple de sortie :

```text
2 + 3 = 5
10 - 4 = 6
6 * 7 = 42
8 / 2 = 4
```

## Tests

```bash
npm test
```

Les tests se trouvent dans `tests/` et utilisent `node:test` :

- `add`, `subtract`, `multiply`, `divide` ;
- le cas d'erreur de la division par zéro ;
- le formatage du résultat.

## Structure

```text
test_cicd/
├── .github/
│   └── workflows/
│       └── ci.yml
├── src/
│   ├── calculator.js
│   └── index.js
├── tests/
│   └── calculator.test.js
├── .gitignore
├── package.json
└── README.md
```

## CI/CD

Le workflow `.github/workflows/ci.yml` est généré par le skill `cicd-setup`.
Il s'exécute sur `pull_request` et sur `push` vers `main`, installe les
dépendances puis lance `npm test`.

Consulter les exécutions :

```bash
gh run list --repo ganietou-kondi/test_cicd --limit 5
```

## Licence

MIT
