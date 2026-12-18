#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
layer=${LAYER_PREFIX:-/usr}
qt=$(pkg-config --variable=libexecdir Qt6Core)
mkdir -p build
stage=$(mktemp -d build/stage.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
plugin=lib/qt6/plugins/wayland-shell-integration
mkdir -p "$stage/$plugin"
cp -L "$layer/lib/libLayerShellQtInterface.so.6" "$stage/lib/"
cp -L "$layer/$plugin/liblayer-shell.so" "$stage/$plugin/"
for proto in foreign export; do
    wayland-scanner client-header "$proto.xml" "$stage/$proto.h"
    wayland-scanner private-code "$proto.xml" "$stage/$proto.c"
    gcc -fPIC -c "$stage/$proto.c" -o "$stage/$proto.o"
done
"$qt/rcc" ui.qrc -o "$stage/ui.cpp"
cat capture.inc main.cpp > "$stage/meta.h"
"$qt/moc" $(pkg-config --cflags-only-I Qt6Quick) "$stage/meta.h" -i -o "$stage/main.moc"
compile() {
    g++ -std=c++23 -Wall -fPIC -I"$stage" -isystem "$layer/include" main.cpp "$stage/ui.cpp" \
        "$stage"/{foreign,export}.o -L"$layer/lib" -Wl,-rpath,'$ORIGIN/lib' \
        -lLayerShellQtInterface $(pkg-config --cflags --libs Qt6Quick Qt6Network wayland-client) "$@"
}
compile -O2 -o "$stage/noctalia-overview"
"$stage/noctalia-overview" --test
if [[ ${1:-} == --test ]]; then
    compile -O0 -DOVERVIEW_UI_TEST $(pkg-config --cflags --libs Qt6Test) -o "$stage/gestures"
    QT_QPA_PLATFORMTHEME=basic QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software timeout 25 "$stage/gestures" --demo
fi
mkdir -p "build/$plugin"
mv -f "$stage/lib/libLayerShellQtInterface.so.6" build/lib/
mv -f "$stage/$plugin/liblayer-shell.so" "build/$plugin/"
mv -f "$stage/noctalia-overview" build/
