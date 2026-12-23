#!/bin/bash
# Copy only the isolated fixture product, never the real resident app or its settings.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 && $1 == /* && -d $1 && ! -L $1 ]] || { echo 'Pass an existing absolute delivery directory.' >&2; exit 2; }
dest=$1
app=Myosotis-Preview.app
sourceApp="$PWD/target/macos/$app"
for name in "$app" '快速验收.md' '合成图表.png' 'Exports'; do
    [[ ! -e "$dest/$name" && ! -L "$dest/$name" ]] || { echo "Refusing to overwrite $name" >&2; exit 1; }
done
codesign --verify --strict "$sourceApp"
[[ $(plutil -extract CFBundleIdentifier raw "$sourceApp/Contents/Info.plist") == io.github.nekoium.Myosotis.Synthetic ]]
ditto "$sourceApp" "$dest/$app"
cp -n macos/acceptance/快速验收.md "$dest/快速验收.md"
"$dest/$app/Contents/MacOS/Myosotis-Preview" --fixture "$dest/合成图表.png"
bash macos/check-hidden.sh --verify-installed "$dest/$app"
