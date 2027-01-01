#!/bin/zsh
# ./build.sh          编译并装到本机「应用程序」。用自己的开发者签名，系统权限不会每次重来。
# ./build.sh dmg      打发布包 dist/G49SE.dmg。通用签名（不含个人信息），Apple 芯片与 Intel 通用。
set -euo pipefail
cd "${0:A:h}"
mode=${1:-install}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
app="$work/G49SE.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

bins=()
archs=($(uname -m)); [[ $mode == dmg ]] && archs=(arm64 x86_64)
for a in $archs; do
  t="$a-apple-macosx14.0"
  swift build -c release --product G49SE --triple $t
  # 两种芯片的产物在同一个目录，编完立刻取走，否则会被下一次盖掉。
  cp "$(swift build -c release --triple $t --show-bin-path)/G49SE" "$work/G49SE-$a"
  bins+=("$work/G49SE-$a")
done
lipo -create $bins -output "$app/Contents/MacOS/G49SE"
strip -S "$app/Contents/MacOS/G49SE"

cp packaging/Info.plist "$app/Contents/"
swift packaging/icon.swift "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"

if [[ $mode == dmg ]]; then
  codesign --force --sign - "$app"
  codesign --verify --strict "$app"
  mkdir -p "$work/dmg" dist
  ditto "$app" "$work/dmg/G49SE.app"
  ln -s /Applications "$work/dmg/应用程序"
  hdiutil create -quiet -ov -volname G49SE -srcfolder "$work/dmg" -format UDZO dist/G49SE.dmg
  (cd dist && shasum -a 256 G49SE.dmg > SHA256SUMS)
  echo "已打包 dist/G49SE.dmg"
else
  id=$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/{print $2; exit}')
  [[ -n "$id" ]] || echo "没有开发者签名，改用通用签名：以后每次重装都要重新给权限"
  codesign --force --options runtime --sign "${id:--}" "$app"
  codesign --verify --strict "$app"
  pkill -x G49SE || true
  rm -rf /Applications/G49SE.app
  ditto "$app" /Applications/G49SE.app
  echo "已装到 /Applications/G49SE.app"
fi
