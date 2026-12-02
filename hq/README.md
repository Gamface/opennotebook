# OpenNotebookLM for Mission Control (HQ)

This repo is [OpenNotebookLM](https://github.com/tom1030507/OpenNotebookLM) (MIT, by tom1030507),
imported unchanged at commit `f4e05dd` on `main`, plus this `hq/` folder: how it runs on
GAMFace16 next to Mission Control. Upstream's README covers the app itself.

## Install (WSL on GAMFace16)

```bash
git clone https://github.com/Gamface/opennotebook ~/opennotebook
cd ~/opennotebook
bash hq/setup.sh
```

The setup:

1. writes `.env` with a fresh secret, your Ollama model (`OLLAMA_MODEL`, default `qwen3:14b`)
   and **one** vault folder (`NOTEBOOK_VAULT_FOLDER`, default `HQ`) mounted **read-only**;
2. starts it with `hq/docker-compose.hq.yml` layered over upstream's compose file: the API on
   `127.0.0.1:8010` and the web app on <http://127.0.0.1:3011>, on this PC only, using your
   existing Ollama (port 11435) rather than a bundled one, with no demo account;
3. creates your account (it asks for a password) and a personal API key for HQ, and writes
   `ONLM_URL`, `ONLM_WEB_URL`, `ONLM_API_KEY` and `ONLM_VAULT_PROJECT` into HQ's `.env`;
4. makes the **Vault: HQ** project watching that folder (re-read every minute);
5. **asks a real question through your model.** OpenNotebookLM still returns source excerpts
   when its model connection fails, and labels those answers `model_used: "fallback"`. The setup
   stops with an error if it gets one, so a broken model never hides behind a healthy-looking
   install. HQ checks for it too: every Jarvis answer that came back as excerpts only says so,
   and HQ's health watch posts a notice.

Then restart HQ's harness (`docker compose up -d harness` in `mission-control`) so Jarvis gets
the notebook tools.

## What HQ uses it for

- **Book research packs**: per chapter, a table of claims with the supporting excerpt, where it
  is in the source, its kind (source, scripture, commentary, your own application) and your
  review status. The writer drafts from the pack, and each draft keeps the exact pack it used.
- **Watch this for me** (`notebook.watch_video`): a YouTube link is imported into the "HQ ideas"
  project and answered as three separate questions (what the creator claims, what HQ already
  supports, one small test to run on GAMFace16), with links to the cited moments. If the
  transcript can't be imported, Jarvis says so and takes a pasted transcript instead.
- **Ask your vault** (`notebook.ask_vault`): answers from the watched folder, citing notes with
  their dates and status, and flagging a newer draft that proposes changing a decision.

Every cited passage opens from HQ at the exact span (HQ fetches the source and highlights it),
and video citations open YouTube at the timestamp.

## Widening the vault later

Start with one folder and check how edits, renames and deletions show up in answers. To widen
it, set `WATCHED_FOLDER_HOST_PATH` in `.env` to the whole vault (still read-only) and run
`docker compose -f docker-compose.yml -f hq/docker-compose.hq.yml up -d backend`.

## Updating from upstream

`main` is the unchanged import. To take a newer upstream version, import it the same way in a
new commit on a branch, review the diff, then merge. `hq/` doesn't touch upstream files, so it
carries over.
