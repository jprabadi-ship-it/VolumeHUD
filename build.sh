#!/bin/zsh
# 前からの呼び方を残すための入口。中身は scripts/build-app.sh
#   ./build.sh          確認用に作る（/tmp/volumehud-stage/VolumeHUD.app）
#   ./build.sh install  /Applications に上書きで入れて起動
exec "${0:A:h}/scripts/build-app.sh" "$@"
