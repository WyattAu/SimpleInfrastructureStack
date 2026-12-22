#!/usr/bin/env bash
# push-verified: git push, then prove the remote HEAD equals local HEAD.
# A push that "succeeded" but did not land is an incident class of its own
# (see maison-730, 2026-12-22). Usage:
#   push-verified.sh [remote] [branch]
set -euo pipefail
remote=${1:-origin}
branch=${2:-$(git branch --show-current)}
local_sha=$(git rev-parse "$branch")
# auto repo lease: the estate push gate requires a live lease per session
repo=${PWD##*/}
repo-lease acquire "$repo" 240 > /dev/null 2>&1 || true
git push "$remote" "$branch"
remote_sha=$(git ls-remote "$remote" "refs/heads/$branch" | cut -f1)
if [ "$remote_sha" != "$local_sha" ]; then
  echo "PUSH VERIFY FAILED: local $local_sha remote ${remote_sha:-<none>}" >&2
  exit 1
fi
echo "push verified: $branch @ ${local_sha:0:12}"
