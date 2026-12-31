#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
cleanup() {
  for name in CropGeometry CropModel CropPlan CropInteraction CropMotion PreviewZoom CropController CropBatch platform; do
    rm -f "$tmp/$name.ts" "$tmp/out/$name.js"
  done
  if [ -d "$tmp/out" ]; then rmdir "$tmp/out"; fi
  rmdir "$tmp"
}
trap cleanup EXIT
for name in CropGeometry CropModel CropPlan CropInteraction CropMotion; do
  cp "crop/src/main/ets/core/$name.ets" "$tmp/$name.ts"
done
cp entry/src/main/ets/pages/PreviewZoom.ets "$tmp/PreviewZoom.ts"
# Keep the production batch/controller code. Replace only the platform imports
# with an in-memory file provider, decoder and export worker.
cp tests/platform.ts "$tmp/platform.ts"
for name in CropBatch CropController; do
  sed -e "s|'@kit.CoreFileKit'|'./platform'|" -e "s|'./io/CropFiles'|'./platform'|" \
      -e "s|'./io/ExportTask'|'./platform'|" -e "s|'./core/|'./|g" \
      "crop/src/main/ets/$name.ets" > "$tmp/$name.ts"
done
tsc --strict --lib es2020,dom --typeRoots "$tmp/types" --target es2020 --module commonjs --outDir "$tmp/out" "$tmp"/*.ts
node tests/geometry.cjs "$tmp/out/CropGeometry.js"
node tests/editor.cjs "$tmp/out"
node tests/motion.cjs "$tmp/out"
node tests/preview.cjs "$tmp/out"
node tests/regression.cjs "$tmp/out"
