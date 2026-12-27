#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
GODOT=${GODOT:-"$ROOT/.tools/godot"}
TARGET=${1:-all}
case "$TARGET" in all|linux|windows) ;; *) echo "Usage: $0 [all|linux|windows]" >&2; exit 2;; esac
if [[ ! -x "$GODOT" ]]; then
  echo "Godot is missing. Run tools/bootstrap.sh first, or set GODOT to the Godot 4.7.2 executable." >&2
  exit 1
fi
if [[ $("$GODOT" --version) != 4.7.2.stable* ]]; then
  echo "This project is pinned to Godot 4.7.2 stable and matching templates." >&2
  exit 1
fi
mkdir -p "$ROOT/.tools" "$ROOT/dist"
"$GODOT" --headless --path "$ROOT" --editor --import 2>&1 | tee "$ROOT/.tools/export-import.log"
if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' "$ROOT/.tools/export-import.log"; then
  echo "Import failed; fix the script errors before exporting." >&2
  exit 1
fi

export_target() {
  local platform=$1 preset=$2 executable=$3 template=$4
  if [[ ! -f "$ROOT/.tools/export_templates/$template" ]]; then
    echo "Missing $template. Run tools/bootstrap.sh --templates-only first." >&2
    exit 1
  fi
  mkdir -p "$ROOT/dist/$platform/licenses"
  "$GODOT" --headless --path "$ROOT" --export-release "$preset" "$ROOT/dist/$platform/$executable" 2>&1 | tee "$ROOT/.tools/export-$platform.log"
  if grep -Eq 'SCRIPT ERROR|Parse Error|Export failed|export_project:.*Error' "$ROOT/.tools/export-$platform.log"; then
    echo "$platform export failed; see .tools/export-$platform.log" >&2
    exit 1
  fi
  cp "$ROOT/README.md" "$ROOT/dist/$platform/README.md"
  cp "$ROOT/docs/HOW-TO-PLAY.txt" "$ROOT/dist/$platform/HOW-TO-PLAY.txt"
  cp "$ROOT/docs/LICENSE-GODOT.txt" "$ROOT/dist/$platform/licenses/GODOT.txt"
  cp "$ROOT/docs/GODOT-COPYRIGHT.txt" "$ROOT/dist/$platform/licenses/GODOT-THIRD-PARTY.txt"
  cp "$ROOT/assets/fonts/LICENSE.txt" "$ROOT/dist/$platform/licenses/OPEN-SANS.txt"
  cp "$ROOT/assets/LICENSE.txt" "$ROOT/dist/$platform/licenses/ORIGINAL-ASSETS.txt"
  [[ ! -f "$ROOT/LICENSE" ]] || cp "$ROOT/LICENSE" "$ROOT/dist/$platform/licenses/CRATER-CREW.txt"
  python3 - "$ROOT" "$platform" <<'PY'
import pathlib, sys, zipfile
root, platform = pathlib.Path(sys.argv[1]), sys.argv[2]
directory = root / 'dist' / platform
with zipfile.ZipFile(root / 'dist' / ('CraterCrew-' + platform + '-x86_64.zip'), 'w', zipfile.ZIP_DEFLATED) as archive:
    for file in sorted(directory.rglob('*')):
        if file.is_file():
            archive.write(file, pathlib.Path('CraterCrew-' + platform) / file.relative_to(directory))
PY
}
if [[ "$TARGET" != windows ]]; then
  export_target linux "Linux" CraterCrew.x86_64 linux_release.x86_64
fi
if [[ "$TARGET" != linux ]]; then
  export_target windows "Windows" CraterCrew.exe windows_release_x86_64.exe
fi
python3 - "$ROOT/dist" <<'PY'
import hashlib, pathlib, sys
root = pathlib.Path(sys.argv[1])
lines = [hashlib.sha256(file.read_bytes()).hexdigest() + '  ' + file.name for file in sorted(root.glob('CraterCrew-*.zip'))]
(root / 'SHA256SUMS.txt').write_text('\n'.join(lines) + '\n')
PY
echo "Portable builds and checksums are in $ROOT/dist"
