#!/bin/bash
set -eu
cd "$(dirname "$0")"
layer=${LAYER_PREFIX:-/usr}
mkdir -p build/lib/qt6/plugins/wayland-shell-integration
cp -L "$layer/lib/libLayerShellQtInterface.so.6" build/lib/
cp "$layer/lib/qt6/plugins/wayland-shell-integration/liblayer-shell.so" build/lib/qt6/plugins/wayland-shell-integration/
for proto in foreign export; do
    wayland-scanner client-header "$proto.xml" "build/$proto.h"
    wayland-scanner private-code "$proto.xml" "build/$proto.c"
    gcc -fPIC -c "build/$proto.c" -o "build/$proto.o"
done
cp Overview.qml CanvasPrototype.qml build/
cat capture.inc main.cpp > build/meta.h
"$(pkg-config --variable=libexecdir Qt6Core)/moc" $(pkg-config --cflags-only-I Qt6Quick) build/meta.h -i -o build/main.moc
g++ -std=c++23 -O2 -Wall -fPIC -Ibuild -I"$layer/include" main.cpp build/{foreign,export}.o -L"$layer/lib" -Wl,-rpath,'$ORIGIN/lib' -lLayerShellQtInterface $(pkg-config --cflags --libs Qt6Quick Qt6Network wayland-client) -o build/noctalia-overview
