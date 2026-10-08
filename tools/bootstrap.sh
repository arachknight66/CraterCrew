#!/usr/bin/env bash
# Portable Linux x86-64 development toolchain; does not change system packages.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
VERSION=4.7.2
RELEASE="${VERSION}-stable"
BASE="https://github.com/godotengine/godot-builds/releases/download/${RELEASE}"
MODE=${1:-all}
case "$MODE" in all|--editor-only|--templates-only) ;; *) echo "Usage: $0 [--editor-only|--templates-only]" >&2; exit 2;; esac
for command_name in curl python3; do
  command -v "$command_name" >/dev/null || { echo "Required command: $command_name" >&2; exit 1; }
done
if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
  echo "This bootstrap script runs on Linux x86-64. On other systems use Godot ${VERSION} and its matching export templates." >&2
  exit 1
fi
mkdir -p "$ROOT/.tools/export_templates"
if [[ ! -s "$ROOT/.tools/SHA512-SUMS.txt" ]]; then
  curl --fail --location --silent --show-error --retry 3 "$BASE/SHA512-SUMS.txt" -o "$ROOT/.tools/SHA512-SUMS.txt"
fi

verify() {
  python3 - "$ROOT/.tools/SHA512-SUMS.txt" "$1" "$2" <<'PY'
import hashlib, pathlib, sys
sums, archive, release_name = sys.argv[1:]
archive = pathlib.Path(archive)
expected = {line.split()[1].lstrip('*'): line.split()[0] for line in pathlib.Path(sums).read_text().splitlines()}[release_name]
if not archive.is_file():
    sys.exit(1)
digest = hashlib.sha512()
with archive.open('rb') as stream:
    for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b''):
        digest.update(chunk)
sys.exit(0 if digest.hexdigest() == expected else 1)
PY
}

download_verified() {
  local release_name=$1 destination=$2
  if ! verify "$destination" "$release_name"; then
    echo "Downloading $release_name"
    # Incomplete downloads stay in .partial and can be resumed on another run.
    curl --fail --location --retry 4 --continue-at - "$BASE/$release_name" -o "$destination.partial"
    if ! verify "$destination.partial" "$release_name"; then
      echo "SHA-512 verification failed for $release_name. Remove $destination.partial before retrying." >&2
      exit 1
    fi
    mv "$destination.partial" "$destination"
  fi
  echo "Verified official SHA-512: $release_name"
}

if [[ "$MODE" != --templates-only ]]; then
  download_verified "Godot_v${RELEASE}_linux.x86_64.zip" "$ROOT/.tools/godot.zip"
  python3 - "$ROOT" "$RELEASE" <<'PY'
import pathlib, shutil, sys, zipfile
root, release = pathlib.Path(sys.argv[1]), sys.argv[2]
with zipfile.ZipFile(root / '.tools/godot.zip') as archive:
    with archive.open('Godot_v' + release + '_linux.x86_64') as source, (root / '.tools/godot.tmp').open('wb') as target:
        shutil.copyfileobj(source, target)
(root / '.tools/godot.tmp').chmod(0o755)
(root / '.tools/godot.tmp').replace(root / '.tools/godot')
PY
fi

if [[ "$MODE" != --editor-only ]]; then
  download_verified "Godot_v${RELEASE}_export_templates.tpz" "$ROOT/.tools/templates.tpz"
  python3 - "$ROOT" <<'PY'
import pathlib, shutil, sys, zipfile
root = pathlib.Path(sys.argv[1])
names = ('linux_release.x86_64', 'linux_debug.x86_64', 'windows_release_x86_64.exe', 'windows_debug_x86_64.exe')
with zipfile.ZipFile(root / '.tools/templates.tpz') as archive:
    for name in names:
        target = root / '.tools/export_templates' / name
        with archive.open('templates/' + name) as source, target.open('wb') as destination:
            shutil.copyfileobj(source, destination)
        target.chmod(0o755)
PY
fi
echo "Godot ${VERSION} toolchain ready in $ROOT/.tools"
