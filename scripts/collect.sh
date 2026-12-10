#!/usr/bin/env bash
# Run on YOUR machine: downloads every encrypted artifact of a run and decrypts it.
# Usage: bash scripts/collect.sh <run_id> [private_key.pem] [out_dir]
# Default key: the one setup.sh created in ~/.mobile-agent-testers/
set -euo pipefail
export PYTHONUTF8=1   # Python on Windows writes cp1252 otherwise: titles in Arabic or Turkish would stop it
RUN=$1
# python3 is only a Microsoft Store placeholder on many Windows PCs: fall back to python
PY=python3; "$PY" -c "" 2>/dev/null || PY=python
REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner)
PRIV=${2:-$HOME/.mobile-agent-testers/${REPO//\//_}.pem}; OUT=${3:-runs/$1}
# a clean start: what an earlier try left there makes gh refuse to extract ("file exists")
rm -rf "$OUT/enc"; mkdir -p "$OUT/enc"
# only the testers' results, one folder each (not the app, which is large, nor the build log)
# A re-run job uploads a second artifact with the same name: keep only the newest per name,
# downloaded by id (gh run download -n would extract both into one folder and stop)
seen=" "
while read -r id art; do
  case "$seen" in *" $art "*) continue ;; esac
  seen="$seen$art "
  mkdir -p "$OUT/enc/$art"
  gh api "repos/$REPO/actions/artifacts/$id/zip" > "$OUT/enc/$art.zip"
  "$PY" -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$OUT/enc/$art.zip" "$OUT/enc/$art"
  rm -f "$OUT/enc/$art.zip"
done < <(gh api "repos/$REPO/actions/runs/$RUN/artifacts" --paginate -q '.artifacts | sort_by(.created_at) | reverse | .[] | select(.expired | not) | select(.name | startswith("results-")) | "\(.id) \(.name)"')
for key in "$OUT"/enc/*/*.key.bin; do
  [ -f "$key" ] || { echo "No results to decrypt in run $RUN (expired after 14 days, or the run is still going)"; exit 1; }
  name=$(basename "$key" .key.bin); dir=$(dirname "$key")
  pass=$(openssl pkeyutl -decrypt -inkey "$PRIV" -pkeyopt rsa_padding_mode:oaep -in "$key")
  mkdir -p "$OUT/$name"
  tgz="$dir/$name.tgz"
  openssl enc -d -aes-256-cbc -pbkdf2 -in "$dir/$name.tgz.enc" -pass "pass:$pass" -out "$tgz"
  # The archive was built by jobs that ran untrusted code (the app's own build and the agent that
  # reads the app): refuse a member that escapes the output directory, and refuse symlinks.
  LIST=$(tar tzf "$tgz") || { rm -f "$tgz"; echo "::error::cannot read $name: not a tar archive"; exit 1; }
  if printf '%s\n' "$LIST" | grep -E '(^|/)\.\.(/|$)|^/' >/dev/null; then
    rm -f "$tgz"; echo "::error::refusing $name: an archive member escapes the output directory"; exit 1
  fi
  LISTV=$(tar tvzf "$tgz")
  if printf '%s\n' "$LISTV" | grep -E '^l' >/dev/null; then
    rm -f "$tgz"; echo "::error::refusing $name: the archive contains a symlink"; exit 1
  fi
  tar xzf "$tgz" -C "$OUT/$name"
  rm -f "$tgz"
  # no agent-output.json: no agent ran (map=robot, the map maker with no model)
  [ -f "$OUT/$name/results/agent-output.json" ] && "$PY" -c "" 2>/dev/null && "$PY" "$(dirname "$0")/agent_status.py" "$OUT/$name/results/agent-output.json" "$OUT/$name/results/agent-errors.txt" "$name" || true
done
echo "Decrypted into $OUT"
if "$PY" -c "" 2>/dev/null; then   # Windows without Python: the results are there, only the summary is skipped
  "$PY" "$(dirname "$0")/summarize.py" "$OUT" > "$OUT/SUMMARY.md" && echo "Summary: $OUT/SUMMARY.md"
  # opt-in: a short version to your Slack or Discord webhook, from this machine only
  [ -n "${SUMMARY_WEBHOOK_URL:-}" ] && "$PY" "$(dirname "$0")/notify.py" "$OUT" || true
fi
echo "How did it go? Tell us what it found, or where it got in the way: https://github.com/pierridotite/mobile-agent-testers/issues/new?template=usage-feedback.yml"
