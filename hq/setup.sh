#!/bin/bash
# Installs OpenNotebookLM on GAMFace16 for Mission Control (HQ), and proves the model works.
# Run in WSL from this repo:   bash hq/setup.sh
# Safe to run again: it keeps your settings, account and key.
#
#   1. writes this repo's .env (secret, your Ollama model, the one vault folder it may read)
#   2. starts it: API on 127.0.0.1:8010, web app on http://127.0.0.1:3011 (this PC only)
#   3. makes your account (asks for a password) and a personal API key for HQ, and writes
#      ONLM_URL, ONLM_WEB_URL, ONLM_API_KEY and ONLM_VAULT_PROJECT into HQ's .env
#   4. creates the "Vault: <folder>" project watching that folder (read-only)
#   5. asks a REAL question through your Ollama and fails loudly if the answer is the
#      excerpts-only fallback (model_used: "fallback") instead of the model's own words
#
# Settings (environment, all optional):
#   HQ_ENV                 HQ's .env      (default ~/sandcastle/gamface-hq/mission-control/.env)
#   VAULT_DIR              your vault     (default: VAULT_DIR from HQ's .env)
#   NOTEBOOK_VAULT_FOLDER  the one folder to start with (default HQ)
#   OLLAMA_MODEL           default qwen3:14b;  ONLM_USER  default hq
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HQ_ENV="${HQ_ENV:-$HOME/sandcastle/gamface-hq/mission-control/.env}"
API="http://127.0.0.1:8010"
MODEL="${OLLAMA_MODEL:-qwen3:14b}"
FOLDER="${NOTEBOOK_VAULT_FOLDER:-HQ}"
ONLM_USER="${ONLM_USER:-hq}"
say() { printf '\n== %s\n' "$*"; }
die() { printf '\n!! %s\n' "$*" >&2; exit 1; }
compose() { docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml" -f "$ROOT/hq/docker-compose.hq.yml" "$@"; }
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1], {'d': d}) or '')" "$1"; }
# Sets KEY=value in an env file, replacing an existing line
setenv() {
  local file="$1" key="$2" value="$3"
  touch "$file"
  if grep -q "^${key}=" "$file"; then sed -i "s|^${key}=.*|${key}=${value}|" "$file"; else printf '%s=%s\n' "$key" "$value" >> "$file"; fi
}
getenv() { grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2- | sed 's/^"//; s/"$//'; }

command -v docker >/dev/null || die "Docker isn't available in WSL (start Docker Desktop)"
command -v python3 >/dev/null || die "Needs python3"
[ -f "$HQ_ENV" ] || die "Can't find HQ's .env at $HQ_ENV (set HQ_ENV=/path/to/mission-control/.env)"
VAULT="${VAULT_DIR:-$(getenv "$HQ_ENV" VAULT_DIR)}"
[ -n "$VAULT" ] && [ -d "$VAULT/$FOLDER" ] || die "Can't find the vault folder $VAULT/$FOLDER (set VAULT_DIR and NOTEBOOK_VAULT_FOLDER; is the NAS mounted?)"

say "1. Settings ($ROOT/.env)"
ENVF="$ROOT/.env"
[ -n "$(getenv "$ENVF" JWT_SECRET_KEY)" ] || setenv "$ENVF" JWT_SECRET_KEY "$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
setenv "$ENVF" OLLAMA_MODEL "$MODEL"
# Only this one folder is mounted (read-only); widen it later by pointing this at the vault
setenv "$ENVF" WATCHED_FOLDER_HOST_PATH "\"$VAULT/$FOLDER\""
chmod 600 "$ENVF"
echo "Model $MODEL; watching $VAULT/$FOLDER (read-only)"

say "2. Ollama"
curl -sf "http://127.0.0.1:11435/api/tags" >/dev/null || die "Ollama isn't answering on 127.0.0.1:11435"
curl -s "http://127.0.0.1:11435/api/tags" | python3 -c "import json,sys; n={m['name'] for m in json.load(sys.stdin).get('models',[])}; sys.exit(0 if '$MODEL' in n or '$MODEL:latest' in n else 1)" \
  || die "Ollama doesn't have $MODEL: run  ollama pull $MODEL  (or set OLLAMA_MODEL)"
echo "Ollama has $MODEL"

say "3. Starting OpenNotebookLM (the first build downloads its ML packages: several GB, a while)"
compose up -d --build
for _ in $(seq 1 120); do curl -sf "$API/readyz" >/dev/null && break; sleep 5; done
curl -sf "$API/readyz" >/dev/null || die "The API isn't ready after 10 minutes: compose logs backend"
echo "API ready on $API; web app on http://127.0.0.1:3011"

say "4. Your account and HQ's API key"
KEY="$(getenv "$HQ_ENV" ONLM_API_KEY)"
if [ -n "$KEY" ] && curl -sf -H "Authorization: Bearer $KEY" "$API/api/projects" >/dev/null; then
  echo "HQ's key already works"
else
  echo "Creating the account '$ONLM_USER' (skip the password prompts if it already exists: press Ctrl+C there and run again with the account in place)"
  compose exec backend python -m scripts.create_user --username "$ONLM_USER" --email "$ONLM_USER@hq.local" || echo "(the account may already exist; signing in)"
  read -rsp "Password for $ONLM_USER (to create HQ's key; not stored): " PW; echo
  TOKEN="$(curl -sf -X POST "$API/api/auth/token" --data-urlencode "username=$ONLM_USER" --data-urlencode "password=$PW" | json "d['access_token']")" || die "Couldn't sign in"
  unset PW
  KEY="$(curl -sf -X POST "$API/api/auth/api-keys" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"name":"Mission Control (HQ)"}' | json "d['api_key']")"
  [ -n "$KEY" ] || die "Couldn't create the API key"
  setenv "$HQ_ENV" ONLM_API_KEY "$KEY"
  echo "Key created and saved in HQ's .env (not shown)"
fi
setenv "$HQ_ENV" ONLM_URL "http://host.docker.internal:8010"
setenv "$HQ_ENV" ONLM_WEB_URL "http://127.0.0.1:3011"
AUTH=(-H "Authorization: Bearer $KEY" -H 'Content-Type: application/json')
project() {  # project NAME DESCRIPTION -> id (found by name, else created)
  local id
  id="$(curl -sf "${AUTH[@]}" "$API/api/projects?per_page=100" | NAME="$1" python3 -c "import json,os,sys; print(next((p['id'] for p in json.load(sys.stdin)['projects'] if p['name']==os.environ['NAME']), ''))")"
  [ -n "$id" ] || id="$(curl -sf "${AUTH[@]}" -X POST "$API/api/projects" -d "$(NAME="$1" DESC="$2" python3 -c "import json,os; print(json.dumps({'name': os.environ['NAME'], 'description': os.environ['DESC']}))")" | json "d['id']")"
  echo "$id"
}

say "5. The vault project"
VP="$(project "Vault: $FOLDER" "Your vault folder $FOLDER, read-only, re-read every minute. Used by Jarvis's notebook.ask_vault.")"
curl -sf "${AUTH[@]}" -X PUT "$API/api/projects/$VP/watched-folder" -d '{"path": "."}' >/dev/null || die "Couldn't set the watched folder"
setenv "$HQ_ENV" ONLM_VAULT_PROJECT "$VP"
echo "Project 'Vault: $FOLDER' watches the folder; notes are imported within a few minutes"

say "6. A real question through your model"
CP="$(project "HQ setup check" "Checks that answers come from the model, not the excerpts-only fallback.")"
DOC="$(curl -sf "${AUTH[@]}" -X POST "$API/api/projects/$CP/upload-text" -d '{"title": "Setup check", "text": "Mission Control setup check. The lighthouse keeper on Inis Mor paints the door blue every spring, and the code word for this check is SEAGLASS-42. The keeper says the colour keeps the storms honest."}' | json "d['doc_id']")"
for _ in $(seq 1 60); do
  ST="$(curl -sf "${AUTH[@]}" "$API/api/docs/$DOC/status" | json "d['status']")"
  [ "$ST" = ready ] && break; [ "$ST" = error ] && die "The check document failed to import"; sleep 5
done
OUT="$(curl -sf "${AUTH[@]}" -X POST "$API/api/query" -d "{\"query\": \"Why does the lighthouse keeper paint the door blue, and what is the code word? Answer in your own words.\", \"project_id\": \"$CP\", \"document_ids\": [\"$DOC\"], \"temperature\": 0.2}")" || die "The question failed: compose logs backend"
USED="$(echo "$OUT" | json "d.get('model_used')")"
ANSWER="$(echo "$OUT" | json "d.get('answer','')[:300]")"
echo "model_used: $USED"
echo "answer: $ANSWER"
if [ "$USED" = "fallback" ] || [ -z "$USED" ]; then
  die "The model did NOT answer: OpenNotebookLM returned excerpts only (model_used: fallback). Check that Ollama is reachable from Docker (host.docker.internal:11435) and that OLLAMA_MODEL is right, then run this again. HQ will flag fallback answers too."
fi
echo "$ANSWER" | grep -qi "SEAGLASS" || echo "(warning: the answer didn't repeat the code word; the model answered but read the source poorly)"

say "Done"
echo "Web app: http://127.0.0.1:3011 (sign in as $ONLM_USER)"
echo "Now restart HQ's harness so Jarvis gets the notebook tools:"
echo "  cd $(dirname "$HQ_ENV") && docker compose up -d harness"
