#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
hotkey=false
for opt in "$@"; do
    case "$opt" in
        --hotkey) hotkey=true ;;
        *) echo "Usage: ./install.sh [--hotkey]" >&2; exit 2 ;;
    esac
done
bin="$HOME/.local/bin"
app="${XDG_DATA_HOME:-$HOME/.local/share}/noctalia-overview"
entry="$bin/noctalia-overview"
if [[ -e $entry || -L $entry ]]; then
    if [[ ! -L $entry ]] || [[ $(readlink "$entry") != "$app/current/launch" && $(readlink -f "$entry") != "$PWD/launch" ]]; then
        echo "Existing command: $entry" >&2
        exit 1
    fi
fi
if [[ -f build.sh ]]; then
    ./build.sh --test
fi
mkdir -p "$bin" "$app"
release=$(mktemp -d "$app/release.XXXXXXXX")
chmod 755 "$release"
mkdir "$release/build"
install -m755 launch sunshine-hook "$release/"
install -m755 build/noctalia-overview "$release/build/"
if [[ -d build/lib ]]; then cp -a build/lib "$release/build/"; fi
"$release/launch" --test
ln -s "$release" "$release.next"
mv -Tf "$release.next" "$app/current"
ln -sfnT "$app/current/launch" "$entry"
echo "Installed $entry"
if $hotkey; then
    config="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
    file="$config/config/binds.lua"
    if [[ ! -f $file || -L $file ]] || ! grep -Fq 'require("config.binds")' "$config/hyprland.lua"; then
        echo "Add the binding manually to your active Lua configuration (see README.md)." >&2
        exit 1
    fi
    binding='hl.bind("SUPER + O", hl.dsp.exec_cmd("~/.local/bin/noctalia-overview"))'
    if grep -Fxq "$binding" "$file"; then exit 0; fi
    if grep -riEq --include='*.lua' '(mainMod|super)[^,]*\+[[:space:]]*(o|code:32)["'\'']' "$config"; then
        echo "Possible Super+O conflict. No binding added." >&2
        exit 1
    fi
    temp=$(mktemp "$file.XXXXXX")
    trap 'rm -f "$temp"' EXIT
    cp -p "$file" "$temp"
    printf '\n%s\n' "$binding" >> "$temp"
    luac -p "$temp"
    cp -p "$file" "$temp.bak"
    mv -T "$temp" "$file"
    echo "Super+O configured. Backup: $temp.bak"
fi
