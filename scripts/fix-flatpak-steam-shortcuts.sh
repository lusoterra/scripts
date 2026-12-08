#!/bin/sh

STEAM_APP="$HOME/.var/app/com.valvesoftware.Steam"

mkdir -p "$HOME/.local/share/applications/Steam" && \
    cp -r "$STEAM_APP/Desktop/"* \
        "$HOME/.local/share/applications/Steam/"

# Game icons live inside the sandbox; mirror them into the host theme so the
# shortcuts show the right icon instead of the generic fallback.
if [ -d "$STEAM_APP/.local/share/icons" ]; then
    mkdir -p "$HOME/.local/share/icons" && \
        cp -r "$STEAM_APP/.local/share/icons/"* \
            "$HOME/.local/share/icons/"
fi

for file in "$HOME/.local/share/applications/Steam/"*.desktop; do
    if [ -f "$file" ] && grep -q "Exec=steam steam://rungameid/" "$file"; then
        echo "Fixing: $file"
        sed -i 's|Exec=steam steam://rungameid/|Exec=/usr/bin/flatpak run com.valvesoftware.Steam steam://rungameid/|g' "$file"
        chmod +x "$file"
    fi
done

if [ -d "$HOME/.local/share/icons/hicolor" ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t "$HOME/.local/share/icons/hicolor" 2>/dev/null
fi

command -v kbuildsycoca6 >/dev/null 2>&1 && kbuildsycoca6
