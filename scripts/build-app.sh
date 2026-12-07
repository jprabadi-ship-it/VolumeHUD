#!/bin/zsh
set -euo pipefail
# VolumeHUD.app を作る。
#   build-app.sh           /tmp/volumehud-stage/VolumeHUD.app に作る（release.sh が使う）
#   build-app.sh install   作ったものを /Applications に上書きで入れて起動する
# Developer ID Application 証明書があればそれで署名し、Hardened Runtime を付ける（公証に必要）。
# 無ければアドホック署名（手元で試すだけ）。
project_dir="${0:A:h:h}"
stage="/tmp/volumehud-stage"
app="$stage/VolumeHUD.app"
rm -rf "$stage" && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$project_dir/Resources/Info.plist" "$app/Contents/"
cp "$project_dir/Resources/AppIcon.icns" "$app/Contents/Resources/"
# -target を明示しないと既定が実際の OS より新しくなり、open が -10825 で失敗する
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  "$project_dir"/Sources/*.swift -o "$app/Contents/MacOS/VolumeHUD-arm64"
swiftc -O -swift-version 5 -target x86_64-apple-macos14.0 \
  "$project_dir"/Sources/*.swift -o "$app/Contents/MacOS/VolumeHUD-x86_64"
lipo -create "$app/Contents/MacOS/VolumeHUD-arm64" "$app/Contents/MacOS/VolumeHUD-x86_64" \
  -output "$app/Contents/MacOS/VolumeHUD"
rm "$app/Contents/MacOS/VolumeHUD-arm64" "$app/Contents/MacOS/VolumeHUD-x86_64"

identity=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
if [[ -n "$identity" ]]; then
  codesign --force --options runtime --timestamp --sign "$identity" "$app"
else
  echo "注意: Developer ID Application 証明書が無いので、アドホック署名にします" >&2
  codesign --force --sign - "$app"
fi

if [[ "${1:-}" == install ]]; then
  pkill -x VolumeHUD || true
  for _ in {1..50}; do pgrep -x VolumeHUD >/dev/null || break; sleep 0.1; done
  # /Applications は常に上書き。古い版の控えは作らない
  rm -rf /Applications/VolumeHUD.app
  ditto "$app" /Applications/VolumeHUD.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/VolumeHUD.app
  open -a /Applications/VolumeHUD.app
  echo "installed /Applications/VolumeHUD.app"
fi
echo "$app"
