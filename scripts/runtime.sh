#!/bin/bash
# Build only on the release machine. Users install the small plugin instead.
set -euo pipefail
cd "$(dirname "$0")/.."
export COPYFILE_DISABLE=1
[[ $(uname -sm) == 'Darwin arm64' ]]
version=$(node -p 'require("./package.json").version')
mkdir -p output/release
tmp=$(mktemp -d "$PWD/output/runtime.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
node=node-v24.23.0-darwin-arm64
archive=${DEX_NODE_ARCHIVE:-"$tmp/$node.tar.gz"}
if [[ -z ${DEX_NODE_ARCHIVE:-} ]]; then
  curl -q -fsSL --proto '=https' "https://nodejs.org/dist/v24.23.0/$node.tar.gz" -o "$archive"
fi
[[ $(shasum -a 256 < "$archive" | cut -d' ' -f1) == fceeebf57c1f4f18aa6aa92114e60e3a55fa8a31210fffac52a2886b24a957c6 ]]
tar -xzf "$archive" -C "$tmp" "$node/bin/node" "$node/LICENSE"
./dex build
python3 -m PyInstaller --clean --log-level=WARN --onedir --noupx --workpath "$tmp/work" --specpath "$tmp" --distpath "$tmp/dist" dex
dest="$tmp/dist/dex"
mkdir -p "$dest/"{bridge,node_modules,licenses}
cp -R .build/Dex.app "$dest/"
cp package.json browser.mjs LICENSE NOTICE.md bridge/dex-mcp "$tmp/$node/bin/node" "$dest/"
cp bridge/{tool,mcp}.mjs "$dest/bridge/"
[[ "$(node -p 'require("./node_modules/playwright-core/package.json").version')" == "$(node -p 'require("./package.json").dependencies["playwright-core"]')" ]]
cp -R node_modules/playwright-core "$dest/node_modules/"
cp "$tmp/$node/LICENSE" "$dest/licenses/node.txt"
cp node_modules/playwright-core/{LICENSE,NOTICE} "$dest/licenses/"
cp "$(python3 -c 'import sysconfig;print(sysconfig.get_path("stdlib"))')/LICENSE.txt" "$dest/licenses/python.txt"
python3 -c 'import importlib.metadata as m; print(m.distribution("pyinstaller").read_text("licenses/COPYING.txt"))' > "$dest/licenses/pyinstaller.txt"
cp /opt/homebrew/opt/openssl@3/LICENSE.txt "$dest/licenses/openssl.txt"
cp /opt/homebrew/opt/expat/COPYING "$dest/licenses/expat.txt"
cp /opt/homebrew/opt/mpdecimal/COPYRIGHT.txt "$dest/licenses/mpdecimal.txt"
cp /opt/homebrew/opt/xz/COPYING* "$dest/licenses/"
if LC_ALL=C grep -aFrq "$HOME/" "$dest"; then
  echo "Build contains a local home directory. Use Homebrew Python in a venv." >&2
  exit 1
fi
codesign --verify --strict "$dest/Dex.app"
[[ $("$dest/dex" --version) == "$version" ]]
"$dest/dex" status
"$dest/dex" check examples/cache.json
asset="output/release/dex-runtime-$version-macos-arm64.tar.gz"
tar -czf "$tmp/runtime.tar.gz" --exclude='.DS_Store' -C "$dest" .
mv "$tmp/runtime.tar.gz" "$asset"
echo "$version $(shasum -a 256 < "$asset" | cut -d' ' -f1)" > plugins/dex-computer-use/runtime.lock
