#!/bin/bash
# Puts Liftosaur's code at the pinned commit outside the repo, ready for the bench to import.
set -euo pipefail

COMMIT=c33d2ed705c2e05028ed93c8ee550c92420f08ae
ROOT="${NEXTSET_BENCH:-$HOME/.cache/nextset-bench}"
DIR="$ROOT/liftosaur-${COMMIT:0:7}"

if [[ -d "$DIR/node_modules" && -f "$DIR/localdomain.js" && -f "$DIR/src/generated/liftoscriptGrammar.ts" &&
      "$(git -C "$DIR" rev-parse HEAD)" == "$COMMIT" ]]; then
  echo "Liftosaur is ready in $DIR"
  exit 0
fi
if [[ -e "$DIR" ]]; then
  echo "$DIR is incomplete or at another commit: delete it and run this again" >&2
  exit 1
fi

mkdir -p "$ROOT"
git clone --filter=blob:none --no-checkout https://github.com/astashov/liftosaur "$DIR"
# Everything but the large folders the server and the phone code do not need.
git -C "$DIR" sparse-checkout set --no-cone '/*' '!/images/' '/ios/LiftosaurWatch/' '/ios/Shared/' \
  '/ios/Liftosaur/LiftosaurWatchImpl.swift' '!/android/' '!/docs/' '!/blog/' '!/scripts/screenshots/'
git -C "$DIR" checkout --quiet "$COMMIT"
(
  cd "$DIR"
  bun install --ignore-scripts
  cp localdomain.default.js localdomain.js
  bun scripts/build-markdown.js
)
echo "Liftosaur is ready in $DIR"
