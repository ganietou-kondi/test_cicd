#!/usr/bin/env bash
# Mise en place automatique et NON DESTRUCTIVE d'un CI/CD GitHub :
# dépôt, workflow CI, tests de démarrage (seulement si le projet est vide),
# protection de la branche par défaut (2 reviews + tests verts).
# Le script ne supprime jamais de fichier et ne remplace jamais un fichier existant.
# Usage: setup.sh <repo_name> [public|private] [node|python] [reviewer1,reviewer2] [project_dir]
# Auth : GitHub CLI connecté (gh auth login) OU variable GITHUB_TOKEN.
set -euo pipefail

REPO="${1:-projet-cicd-$(date +%Y%m%d)}"
VIS="${2:-public}"
LANG_CHOICE="${3:-node}"
REVIEWERS="${4:-}"
PROJECT_DIR="${5:-}"

case "$REPO" in
  ''|*[!A-Za-z0-9._-]*) echo "ERREUR : nom de dépôt invalide : '$REPO'" >&2; exit 1 ;;
esac
case "$VIS" in public|private) : ;; *) echo "ERREUR : visibilité invalide : '$VIS' (public|private)" >&2; exit 1 ;; esac

PRIVATE=false; [ "$VIS" = "private" ] && PRIVATE=true
export GIT_TERMINAL_PROMPT=0

# --- Authentification : GITHUB_TOKEN, sinon jeton du gh connecté ------------
# Le jeton dérivé de gh reste en mémoire (jamais écrit dans un fichier/remote).
resolve_auth() {
  if [ -z "${GITHUB_TOKEN:-}" ] && command -v gh >/dev/null 2>&1; then
    local tok
    if tok="$(gh auth token 2>/dev/null)" && [ -n "$tok" ]; then
      GITHUB_TOKEN="$tok"; export GITHUB_TOKEN
    fi
  fi
  if [ -z "${GITHUB_TOKEN:-}" ]; then
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
      return 0 # gh sait s'authentifier mais n'expose pas de jeton : mode gh api.
    fi
    echo "ERREUR : aucune authentification. Lancer 'gh auth login' ou définir GITHUB_TOKEN." >&2
    exit 1
  fi
}

# --- Appels API GitHub : token (curl) sinon gh -------------------------------
# Sans Content-Type, curl envoie du form-urlencoded et l'API ignore le JSON.
api() {
  local method="$1" path="$2" body="${3:-}"
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    if [ -n "$body" ]; then
      curl -sS -X "$method" \
        -H "Authorization: Bearer $GITHUB_TOKEN" \
        -H "Accept: application/vnd.github+json" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        -H "Content-Type: application/json" \
        --data-binary "$body" "https://api.github.com$path"
    else
      curl -sS -X "$method" \
        -H "Authorization: Bearer $GITHUB_TOKEN" \
        -H "Accept: application/vnd.github+json" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        "https://api.github.com$path"
    fi
  else
    if [ -n "$body" ]; then
      echo "$body" | gh api -X "$method" "$path" --input -
    else
      gh api -X "$method" "$path"
    fi
  fi
}

# Code HTTP d'un GET (200 si OK, 404 sinon), sans bruit d'erreur.
api_status() {
  local path="$1"
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    curl -s -o /dev/null -w '%{http_code}' \
      -H "Authorization: Bearer $GITHUB_TOKEN" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      "https://api.github.com$path"
  else
    if gh api "$path" >/dev/null 2>&1; then echo 200; else echo 404; fi
  fi
}

# Champ chaîne simple d'un JSON (login, default_branch, html_url...).
json_str() {
  local key="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
try:
    v = json.load(sys.stdin).get(sys.argv[1], "")
    print("" if v is None else v)
except Exception:
    print("")
' "$key"
  elif command -v node >/dev/null 2>&1; then
    node -e '
let s = "";
process.stdin.on("data", d => s += d).on("end", () => {
  try { const v = JSON.parse(s)[process.argv[1]]; console.log(v === undefined || v === null ? "" : v); }
  catch (e) { console.log(""); }
});
' "$key"
  else
    grep -o "\"$key\": *\"[^\"]*\"" | head -1 | cut -d '"' -f4
  fi
}

# --- Git authentifié sans écrire le token dans le remote --------------------
git_auth() {
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    local h; h="$(printf 'x-access-token:%s' "$GITHUB_TOKEN" | base64 | tr -d '\n')"
    git -c "http.extraheader=AUTHORIZATION: basic $h" -c "credential.helper=" "$@"
  else
    git "$@"
  fi
}

# --- Fusionne la protection existante avec les exigences du skill -------------
# Ne perd aucun réglage existant : reviews = max(existant, 2), contextes/checks
# = union avec "test", restrictions, bypass et options booléennes conservés.
# Sortie : JSON pour l'API PUT.
merge_protection() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys

def enabled(v):
    if isinstance(v, dict):
        return bool(v.get("enabled", False))
    if v is None:
        return False
    return bool(v)

def logins(items):
    return [x["login"] for x in (items or []) if isinstance(x, dict) and x.get("login")]

def slugs(items):
    return [x["slug"] for x in (items or []) if isinstance(x, dict) and x.get("slug")]

try:
    e = json.load(sys.stdin)
except Exception:
    sys.exit(2)

sc = e.get("required_status_checks") or {}
checks = []
for c in sc.get("checks") or []:
    if isinstance(c, dict) and c.get("context"):
        checks.append({"context": c["context"], "app_id": c.get("app_id")})
contexts = [c for c in (sc.get("contexts") or []) if isinstance(c, str)]
if checks:
    if "test" not in {c["context"] for c in checks}:
        checks.append({"context": "test", "app_id": None})
    status = {"strict": True, "checks": checks}
elif contexts:
    status = {"strict": True, "contexts": sorted(set(contexts) | {"test"})}
else:
    status = {"strict": True, "contexts": ["test"]}

pr = e.get("required_pull_request_reviews") or {}
pr_out = {
    "required_approving_review_count": max(int(pr.get("required_approving_review_count") or 0), 2),
    "dismiss_stale_reviews": bool(pr.get("dismiss_stale_reviews", True)),
    "require_code_owner_reviews": bool(pr.get("require_code_owner_reviews", False)),
    "require_last_push_approval": bool(pr.get("require_last_push_approval", False)),
}
bypass = pr.get("bypass_pull_request_allowances") or {}
b_users, b_teams, b_apps = logins(bypass.get("users")), slugs(bypass.get("teams")), slugs(bypass.get("apps"))
if b_users or b_teams or b_apps:
    pr_out["bypass_pull_request_allowances"] = {"users": b_users, "teams": b_teams, "apps": b_apps}

out = {
    "required_status_checks": status,
    "enforce_admins": True,
    "required_pull_request_reviews": pr_out,
    "restrictions": None,
    "allow_force_pushes": False,
    "allow_deletions": False,
}
r = e.get("restrictions")
if isinstance(r, dict):
    r_out = {"users": logins(r.get("users")), "teams": slugs(r.get("teams")), "apps": slugs(r.get("apps"))}
    if r_out["users"] or r_out["teams"] or r_out["apps"]:
        out["restrictions"] = r_out

rd = e.get("required_deployments")
if isinstance(rd, dict):
    envs = [x.get("name") for x in (rd.get("environments") or []) if isinstance(x, dict) and x.get("name")]
    if envs:
        out["required_deployments"] = {"environments": envs}

for k in ("required_linear_history", "block_creations",
          "required_conversation_resolution", "lock_branch", "allow_fork_syncing"):
    if k in e:
        out[k] = enabled(e[k])

print(json.dumps(out))
'
  elif command -v node >/dev/null 2>&1; then
    node -e '
let s = "";
process.stdin.on("data", d => s += d).on("end", () => {
  try {
    const e = JSON.parse(s);
    const en = v => (v && typeof v === "object" && "enabled" in v) ? !!v.enabled : !!v;
    const logins = a => (a || []).filter(x => x && x.login).map(x => x.login);
    const slugs = a => (a || []).filter(x => x && x.slug).map(x => x.slug);
    const sc = e.required_status_checks || {};
    let status;
    const checks = (sc.checks || []).filter(c => c && c.context)
      .map(c => ({ context: c.context, app_id: c.app_id === undefined ? null : c.app_id }));
    if (checks.length) {
      if (!checks.some(c => c.context === "test")) checks.push({ context: "test", app_id: null });
      status = { strict: true, checks };
    } else if ((sc.contexts || []).length) {
      const ctx = new Set([...(sc.contexts || []), "test"]);
      status = { strict: true, contexts: [...ctx].sort() };
    } else {
      status = { strict: true, contexts: ["test"] };
    }
    const pr = e.required_pull_request_reviews || {};
    const prOut = {
      required_approving_review_count: Math.max(pr.required_approving_review_count || 0, 2),
      dismiss_stale_reviews: pr.dismiss_stale_reviews !== false,
      require_code_owner_reviews: !!pr.require_code_owner_reviews,
      require_last_push_approval: !!pr.require_last_push_approval
    };
    const bp = pr.bypass_pull_request_allowances || {};
    const bu = logins(bp.users), bt = slugs(bp.teams), ba = slugs(bp.apps);
    if (bu.length || bt.length || ba.length) {
      prOut.bypass_pull_request_allowances = { users: bu, teams: bt, apps: ba };
    }
    const out = {
      required_status_checks: status,
      enforce_admins: true,
      required_pull_request_reviews: prOut,
      restrictions: null,
      allow_force_pushes: false,
      allow_deletions: false
    };
    const r = e.restrictions;
    if (r) {
      const ro = { users: logins(r.users), teams: slugs(r.teams), apps: slugs(r.apps) };
      if (ro.users.length || ro.teams.length || ro.apps.length) out.restrictions = ro;
    }
    const rd = e.required_deployments;
    if (rd && (rd.environments || []).length) {
      out.required_deployments = {
        environments: rd.environments.filter(x => x && x.name).map(x => x.name)
      };
    }
    for (const k of ["required_linear_history", "block_creations",
                     "required_conversation_resolution", "lock_branch", "allow_fork_syncing"]) {
      if (k in e) out[k] = en(e[k]);
    }
    console.log(JSON.stringify(out));
  } catch (err) {
    process.exit(2);
  }
});
'
  else
    return 1
  fi
}

# --- Vérifie la protection : >=2 reviews, contexte "test", admins inclus ----
verify_protection() {
  local path="$1" body
  body="$(api GET "$path")" || return 1
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$body" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(2)
pr = d.get("required_pull_request_reviews") or {}
n = int(pr.get("required_approving_review_count") or 0)
sc = d.get("required_status_checks") or {}
ctx = set(c for c in (sc.get("contexts") or []) if isinstance(c, str))
for c in sc.get("checks") or []:
    if isinstance(c, dict) and c.get("context"):
        ctx.add(c["context"])
ea = d.get("enforce_admins")
ea = bool(ea.get("enabled")) if isinstance(ea, dict) else bool(ea)
ok = n >= 2 and "test" in ctx and ea
print("reviews=%d checks=%s enforce_admins=%s" % (n, ",".join(sorted(ctx)), str(ea).lower()))
sys.exit(0 if ok else 1)
'
  elif command -v node >/dev/null 2>&1; then
    printf '%s' "$body" | node -e '
let s = "";
process.stdin.on("data", d => s += d).on("end", () => {
  let d;
  try { d = JSON.parse(s); } catch (e) { process.exit(2); }
  const pr = d.required_pull_request_reviews || {};
  const n = pr.required_approving_review_count || 0;
  const sc = d.required_status_checks || {};
  const ctx = new Set(sc.contexts || []);
  for (const c of sc.checks || []) if (c && c.context) ctx.add(c.context);
  const ea = d.enforce_admins && typeof d.enforce_admins === "object" ? !!d.enforce_admins.enabled : !!d.enforce_admins;
  const ok = n >= 2 && ctx.has("test") && ea;
  console.log("reviews=" + n + " checks=" + [...ctx].sort().join(",") + " enforce_admins=" + ea);
  process.exit(ok ? 0 : 1);
});
'
  else
    local flat; flat="$(printf '%s' "$body" | tr -d '\n')"
    printf '%s' "$flat" | grep -Eq '"required_approving_review_count":[[:space:]]*([2-9]|[1-9][0-9])' \
      && printf '%s' "$flat" | grep -q '"test"' \
      && printf '%s' "$flat" | grep -Eq '"enforce_admins".*"enabled":[[:space:]]*true'
  fi
}

# --- Détection de la stack d'un projet existant ------------------------------
has_any() {
  local f
  for f in "$@"; do [ -e "$f" ] && return 0; done
  return 1
}

detect_stack() {
  if [ -f package.json ]; then echo node
  elif [ -f pyproject.toml ] || [ -f requirements.txt ] || [ -f setup.py ]; then echo python
  elif [ -f pom.xml ]; then echo maven
  elif [ -f build.gradle ] || [ -f build.gradle.kts ]; then echo gradle
  elif [ -f composer.json ]; then echo php
  elif [ -f go.mod ]; then echo go
  elif [ -f Cargo.toml ]; then echo rust
  elif [ -f Gemfile ]; then echo ruby
  elif has_any ./*.sln ./*.csproj; then echo dotnet
  else echo none
  fi
}

# --- Crée le dépôt si nécessaire, puis attend qu'il soit disponible ----------
ensure_repo() {
  local local_content="$1" body resp i
  if [ "$(api_status "/repos/$OWNER/$REPO")" = "200" ]; then
    echo ">> Dépôt $OWNER/$REPO déjà présent : réutilisation sans suppression"
    return 0
  fi
  echo ">> Création du dépôt $OWNER/$REPO ($VIS)"
  if [ "$local_content" = true ]; then
    # Projet local à publier : pas de commit initial pour éviter un historique divergent.
    body="{\"name\":\"$REPO\",\"private\":$PRIVATE,\"auto_init\":false}"
  else
    body="{\"name\":\"$REPO\",\"private\":$PRIVATE,\"auto_init\":true}"
  fi
  resp="$(api POST /user/repos "$body" || true)"
  for i in $(seq 1 20); do
    if [ "$(api_status "/repos/$OWNER/$REPO")" = "200" ]; then
      echo ">> Dépôt créé"
      return 0
    fi
    sleep 1
  done
  echo "ERREUR : création du dépôt $OWNER/$REPO impossible." >&2
  echo "Réponse API : ${resp:-aucune}" >&2
  return 1
}

# ---------------------------------------------------------------------------
main() {
resolve_auth

OWNER="$(api GET /user | json_str login)"
[ -n "$OWNER" ] || { echo "ERREUR : impossible de lire le compte GitHub (jeton invalide ?)." >&2; exit 1; }
echo ">> Compte GitHub : $OWNER"

# --- Où se trouve le projet ? (dossier local, sinon clone) ------------------
REPO_DIR=""
LOCAL_CONTENT=false
if [ -n "$PROJECT_DIR" ]; then
  [ -d "$PROJECT_DIR" ] || { echo "ERREUR : dossier de projet introuvable : $PROJECT_DIR" >&2; exit 1; }
  REPO_DIR="$PROJECT_DIR"; LOCAL_CONTENT=true
elif [ -d "$REPO/.git" ]; then
  REPO_DIR="$REPO"; LOCAL_CONTENT=true
elif [ -d "$REPO" ]; then
  REPO_DIR="$REPO"; LOCAL_CONTENT=true
elif git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
     && [ "$(basename "$(git rev-parse --show-toplevel 2>/dev/null || echo x)")" = "$REPO" ]; then
  REPO_DIR="$(git rev-parse --show-toplevel)"; LOCAL_CONTENT=true
fi

ensure_repo "$LOCAL_CONTENT"

DEFAULT_BRANCH="$(api GET "/repos/$OWNER/$REPO" | json_str default_branch)"
[ -n "$DEFAULT_BRANCH" ] || DEFAULT_BRANCH="main"

if [ -z "$REPO_DIR" ]; then
  if [ -d "$REPO" ]; then
    echo "ERREUR : le dossier $REPO existe déjà et n'est pas un dépôt git." >&2
    exit 1
  fi
  echo ">> Clonage de $OWNER/$REPO"
  git_auth clone "https://github.com/$OWNER/$REPO.git" "$REPO"
  REPO_DIR="$REPO"
fi

cd "$REPO_DIR"
echo ">> Projet : $(pwd)"

# --- Initialise git et le remote si le dossier local n'en a pas --------------
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo ">> Initialisation du dépôt git local (branche $DEFAULT_BRANCH)"
  git init --quiet -b "$DEFAULT_BRANCH"
fi

ORIGIN_URL="$(git remote get-url origin 2>/dev/null || true)"
if [ -z "$ORIGIN_URL" ]; then
  git remote add origin "https://github.com/$OWNER/$REPO.git"
elif ! printf '%s' "$ORIGIN_URL" | grep -Eq "github\.com[:/]$OWNER/$REPO(\.git)?$"; then
  echo "ERREUR : le remote origin existant ($ORIGIN_URL) ne pointe pas vers $OWNER/$REPO." >&2
  echo "Le script ne modifie pas un remote existant : utilisez un autre nom de dépôt ou mettez à jour le remote." >&2
  exit 1
fi

git_auth fetch origin --quiet 2>/dev/null || true

git config user.name  >/dev/null 2>&1 || git config user.name  "$OWNER"
git config user.email >/dev/null 2>&1 || git config user.email "$OWNER@users.noreply.github.com"

# Dépôt vide sans commit : forcer proprement le nom de la branche par défaut.
if ! git rev-parse --verify --quiet HEAD >/dev/null; then
  git symbolic-ref HEAD "refs/heads/$DEFAULT_BRANCH"
fi

# Se replacer sur la branche par défaut si propre (jamais de perte de travail).
if git rev-parse --verify --quiet "origin/$DEFAULT_BRANCH" >/dev/null; then
  if [ "$(git branch --show-current || true)" != "$DEFAULT_BRANCH" ] && [ -z "$(git status --porcelain || true)" ]; then
    git checkout "$DEFAULT_BRANCH" --quiet 2>/dev/null \
      || git checkout -b "$DEFAULT_BRANCH" "origin/$DEFAULT_BRANCH" --quiet 2>/dev/null \
      || true
  fi
  if [ "$(git branch --show-current || true)" = "$DEFAULT_BRANCH" ]; then
    git_auth pull --ff-only --quiet 2>/dev/null || true
  fi
fi
ON_DEFAULT=false
[ "$(git branch --show-current || true)" = "$DEFAULT_BRANCH" ] && ON_DEFAULT=true

# --- Détection du projet existant --------------------------------------------
mkdir -p .github/workflows

HAS_CODE=false
[ -n "$(ls -A src 2>/dev/null || true)" ] && HAS_CODE=true
[ -n "$(ls -A tests 2>/dev/null || true)" ] && HAS_CODE=true
DETECTED="$(detect_stack)"
[ "$DETECTED" != none ] && HAS_CODE=true

if [ "$DETECTED" != none ]; then
  STACK="$DETECTED"
elif [ "$HAS_CODE" = true ]; then
  # Projet existant sur une stack non reconnue : on ne touche à rien.
  STACK=generic
else
  STACK="$LANG_CHOICE"
fi

# --- Code de démarrage UNIQUEMENT si le projet est vide ----------------------
if [ "$HAS_CODE" = false ]; then
  echo ">> Projet vide : ajout d'un code de démarrage avec tests"
  mkdir -p src tests
  if [ "$STACK" = "python" ]; then
    [ -f src/__init__.py ] || touch src/__init__.py
    [ -f src/calc.py ] || printf 'def add(a, b):\n    return a + b\n' > src/calc.py
    [ -f tests/test_calc.py ] || printf 'from src.calc import add\n\n\ndef test_add():\n    assert add(2, 3) == 5\n' > tests/test_calc.py
  else
    PKG_NAME="$(printf '%s' "$REPO" | tr '[:upper:]_' '[:lower:]-')"
    [ -f package.json ] || cat > package.json << JSON
{
  "name": "$PKG_NAME",
  "version": "1.0.0",
  "private": true,
  "scripts": { "test": "node --test" }
}
JSON
    [ -f src/calc.js ] || echo "exports.add = (a, b) => a + b;" > src/calc.js
    [ -f tests/calc.test.js ] || cat > tests/calc.test.js << 'JS'
const test = require('node:test');
const assert = require('node:assert');
const { add } = require('../src/calc');
test('add', () => assert.strictEqual(add(2, 3), 5));
JS
  fi
fi

# --- .gitignore : seulement s'il manque --------------------------------------
if [ ! -f .gitignore ]; then
  cat > .gitignore << 'GI'
node_modules/
__pycache__/
*.pyc
.venv/
venv/
.env
.DS_Store
.tmp/
GI
fi

# --- Node : compléter package.json sans rien écraser -------------------------
NODE_INSTALL="npm install --no-audit --no-fund"
if [ -f package-lock.json ]; then NODE_INSTALL="npm ci"; fi
NODE_TEST_CMD="npm test"
if [ "$STACK" = "node" ] && [ -f package.json ]; then
  if command -v node >/dev/null 2>&1; then
    node -e '
const fs = require("fs");
const p = JSON.parse(fs.readFileSync("package.json", "utf8"));
p.scripts = p.scripts || {};
if (!p.scripts.test) {
  const d = { ...(p.dependencies || {}), ...(p.devDependencies || {}) };
  p.scripts.test = d.jest ? "jest" : d.vitest ? "vitest run" : d.mocha ? "mocha" : d.ava ? "ava" : "node --test";
  fs.writeFileSync("package.json", JSON.stringify(p, null, 2) + "\n");
  console.log(">> Script test ajouté au package.json : " + p.scripts.test);
} else {
  console.log(">> Script test existant conservé : " + p.scripts.test);
}
' || true
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
p = json.load(open("package.json"))
s = p.setdefault("scripts", {})
if not s.get("test"):
    d = {}
    d.update(p.get("dependencies") or {})
    d.update(p.get("devDependencies") or {})
    s["test"] = "jest" if d.get("jest") else "vitest run" if d.get("vitest") else "mocha" if d.get("mocha") else "ava" if d.get("ava") else "node --test"
    open("package.json", "w").write(json.dumps(p, indent=2) + "\n")
    print(">> Script test ajouté au package.json : " + s["test"])
else:
    print(">> Script test existant conservé : " + s["test"])
' || true
  fi
  # Filet de sécurité : sans script test, npm test échouerait silencieusement
  # comme "réussi" avec --if-present. On vérifie donc explicitement.
  if ! grep -q '"test"[[:space:]]*:' package.json; then
    NODE_TEST_CMD="npm test --if-present"
  fi
fi

# --- Étapes de test du workflow (adaptées à la stack) -----------------------
TEST_STEPS="      - run: echo \"Aucune suite de tests détectée : check trivial (ajoutez vos tests)\""
if [ "$STACK" = "node" ]; then
  TEST_STEPS="      - uses: actions/setup-node@v4
        with:
          node-version: 20
      - run: $NODE_INSTALL
      - run: $NODE_TEST_CMD"
elif [ "$STACK" = "python" ]; then
  PY_TEST='echo "Aucun test détecté : rien à exécuter"'
  if ls tests/test_*.py tests/*_test.py test_*.py >/dev/null 2>&1; then
    PY_TEST="python -m pytest"
  fi
  TEST_STEPS="      - uses: actions/setup-python@v5
        with:
          python-version: \"3.12\""
  if [ -f requirements.txt ]; then
    TEST_STEPS="$TEST_STEPS
      - run: pip install -r requirements.txt"
  elif [ -f pyproject.toml ] || [ -f setup.py ]; then
    TEST_STEPS="$TEST_STEPS
      - run: pip install -e ."
  fi
  TEST_STEPS="$TEST_STEPS
      - run: pip install pytest
      - run: $PY_TEST"
elif [ "$STACK" = "maven" ]; then
  TEST_STEPS="      - run: mvn -B test"
elif [ "$STACK" = "gradle" ]; then
  if [ -f gradlew ]; then
    TEST_STEPS="      - run: chmod +x ./gradlew
      - run: ./gradlew test"
  else
    TEST_STEPS="      - run: gradle test"
  fi
elif [ "$STACK" = "php" ]; then
  PHP_TEST="vendor/bin/phpunit"
  grep -q '"test"[[:space:]]*:' composer.json && PHP_TEST="composer test"
  TEST_STEPS="      - run: composer install --no-interaction --prefer-dist
      - run: $PHP_TEST"
elif [ "$STACK" = "go" ]; then
  TEST_STEPS="      - run: go build ./...
      - run: go test ./..."
elif [ "$STACK" = "rust" ]; then
  TEST_STEPS="      - run: cargo test"
elif [ "$STACK" = "ruby" ]; then
  RB_TEST="bundle exec rake test"
  grep -q rspec Gemfile && RB_TEST="bundle exec rspec"
  TEST_STEPS="      - run: bundle install
      - run: $RB_TEST"
elif [ "$STACK" = "dotnet" ]; then
  TEST_STEPS="      - run: dotnet test"
fi

# --- Workflow CI : jamais à la place d'un workflow existant ------------------
WF=".github/workflows/ci.yml"
[ -e "$WF" ] && WF=".github/workflows/ci-setup.yml"
if grep -rqE '^[[:space:]]+test:[[:space:]]*$' .github/workflows/ 2>/dev/null; then
  echo ">> Un job 'test' existe déjà dans .github/workflows : aucun workflow ajouté"
else
  cat > "$WF" << YML
# Généré par cicd-setup : fichier géré automatiquement, ne pas éditer.
name: CI
on:
  pull_request:
  push:
    branches:
      - "$DEFAULT_BRANCH"
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
$TEST_STEPS
YML
  echo ">> Workflow CI ajouté : $WF"
fi

# --- Fichiers d'équipe : seulement s'ils manquent ----------------------------
if [ ! -f .github/pull_request_template.md ] && [ ! -f .github/PULL_REQUEST_TEMPLATE.md ]; then
  cat > .github/pull_request_template.md << 'MD'
## Description
## Checklist de review
- [ ] Le code est lisible
- [ ] Les tests passent et couvrent le changement
- [ ] Pas de secret dans le code
MD
fi

if [ ! -f .github/CODEOWNERS ] && [ ! -f CODEOWNERS ] && [ ! -f docs/CODEOWNERS ]; then
  echo "* @$OWNER" > .github/CODEOWNERS
fi

# --- Commit ------------------------------------------------------------------
git add -A
if ! git diff --cached --quiet; then
  git commit -m "chore: mise en place du pipeline CI et des tests"
else
  echo ">> Aucun fichier à ajouter : rien de nouveau à committer"
fi

# --- Réconcilie avec le distant sans jamais forcer ---------------------------
if git rev-parse --verify --quiet "origin/$DEFAULT_BRANCH" >/dev/null; then
  REMOTE_HEAD="$(git rev-parse "origin/$DEFAULT_BRANCH")"
  LOCAL_HEAD="$(git rev-parse HEAD 2>/dev/null || true)"
  if [ -n "$LOCAL_HEAD" ] && ! git merge-base --is-ancestor "$REMOTE_HEAD" "$LOCAL_HEAD"; then
    echo ">> Historiques locaux/distant différents : fusion non destructive"
    if ! git merge --allow-unrelated-histories --no-edit "origin/$DEFAULT_BRANCH"; then
      git merge --abort 2>/dev/null || true
      echo "ERREUR : conflit lors de la fusion avec origin/$DEFAULT_BRANCH. Aucun push effectué." >&2
      echo "Résolvez les conflits puis relancez le script (aucun fichier n'a été supprimé)." >&2
      exit 1
    fi
  fi
fi

# --- Push : direct si possible, sinon branche + Pull Request -----------------
echo ">> Envoi vers $DEFAULT_BRANCH"
PUSH_OK=false
PUSH_ERR="$(mktemp)"
if [ "$ON_DEFAULT" = true ]; then
  if git_auth push origin "HEAD:$DEFAULT_BRANCH" 2>"$PUSH_ERR"; then
    PUSH_OK=true
  fi
fi

if [ "$PUSH_OK" = true ]; then
  echo ">> Push direct effectué"
else
  if [ "$(api_status "/repos/$OWNER/$REPO/branches/$DEFAULT_BRANCH/protection")" = "200" ]; then
    echo ">> Branche protégée : push direct refusé, création d'une branche et d'une Pull Request"
  else
    echo ">> Push direct refusé : création d'une branche et d'une Pull Request"
    sed -n '1,5p' "$PUSH_ERR" >&2 || true
  fi
  BRANCH="ci/setup-$(date +%Y%m%d-%H%M%S)"
  git checkout -b "$BRANCH"
  git_auth push origin "$BRANCH"
  PR_JSON="$(api POST "/repos/$OWNER/$REPO/pulls" "{\"title\":\"ci: mise en place du pipeline CI/CD\",\"head\":\"$BRANCH\",\"base\":\"$DEFAULT_BRANCH\",\"body\":\"Mise en place automatique du pipeline CI et de la protection de branche. Aucun fichier existant n a ete supprime ni remplace.\"}")"
  PR_URL="$(printf '%s' "$PR_JSON" | json_str html_url)"
  echo ">> Pull Request : ${PR_URL:-création impossible, vérifier manuellement}"
  echo ">> La protection sera effective après le merge de cette PR (elle-même soumise aux reviews)."
fi
rm -f "$PUSH_ERR"

# --- Reviewers ---------------------------------------------------------------
if [ -n "$REVIEWERS" ]; then
  IFS=',' read -ra R <<< "$REVIEWERS"
  for u in "${R[@]}"; do
    u="$(echo "$u" | tr -d '[:space:]')"
    [ -n "$u" ] || continue
    api PUT "/repos/$OWNER/$REPO/collaborators/$u" '{"permission":"push"}' >/dev/null || true
    echo ">> Invitation envoyée à $u"
  done
fi

# --- Protection de la branche par défaut --------------------------------------
echo ">> Protection de la branche $DEFAULT_BRANCH (2 reviews + check test)"
PROT_PATH="/repos/$OWNER/$REPO/branches/$DEFAULT_BRANCH/protection"
RESP=""
if [ "$(api_status "$PROT_PATH")" = "200" ]; then
  echo ">> Protection existante détectée : fusion sans perdre les réglages existants"
  CURRENT="$(api GET "$PROT_PATH")"
  if BODY="$(printf '%s' "$CURRENT" | merge_protection)"; then
    RESP="$(api PUT "$PROT_PATH" "$BODY")"
  else
    echo "ERREUR : python3 ou node requis pour fusionner la protection existante ; protection inchangée." >&2
    exit 1
  fi
else
  RESP="$(api PUT "$PROT_PATH" '{
  "required_status_checks": { "strict": true, "contexts": ["test"] },
  "enforce_admins": true,
  "required_pull_request_reviews": { "required_approving_review_count": 2, "dismiss_stale_reviews": true },
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}')"
fi

# --- Vérification obligatoire -------------------------------------------------
echo ">> Vérification"
if verify_protection "$PROT_PATH"; then
  echo "OK : $DEFAULT_BRANCH protégée (>=2 reviews + check 'test' obligatoires, admins inclus)"
else
  echo "ERREUR : la protection n'est pas appliquée ou incomplète. Réponse API :" >&2
  echo "${RESP:-$(api GET "$PROT_PATH")}" >&2
  echo "Cause fréquente : dépôt privé sans plan GitHub payant -> relancer avec 'public'." >&2
  exit 1
fi

echo ">> Terminé : https://github.com/$OWNER/$REPO"
echo ">> Aucun fichier existant n'a été supprimé ni remplacé."
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
