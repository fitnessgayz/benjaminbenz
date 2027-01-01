#!/bin/sh
# Packs the private try-it version: sh try-it/build.sh /path/to/gruntr-try-it.mcpb
set -eu
out=${1:?Give the path of the .mcpb file to write}
cd "$(dirname "$0")/.."
work=$(mktemp -d)
node_modules/.bin/esbuild try-it/index.ts --bundle --platform=node --format=esm --target=node20 --outfile="$work/server.mjs" --log-level=warning \
  --banner:js="import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);"
cp try-it/manifest.json "$work/"
cp member-plugin/assets/gruntr-mark.png "$work/icon.png"
rm -f "$out"
(cd "$work" && zip -qr - .) > "$out"
