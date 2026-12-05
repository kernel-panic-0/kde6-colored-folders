#!/bin/bash
# (c) 2024 - Plasma 6 port of kde-color-folder
#
# This file is published under the terms of the GPL-2.0 (see LICENSE)
#
# v. 1.0.0
#
# Colour manager for Color Folder. Lets the user maintain custom folder
# colours (a name + hex code each) alongside the eleven built-in presets.
# Presets are static entries in the service-menu .desktop file and can be
# neither edited nor deleted from here.
#
# usage:
#   open the interactive manager:   colorfolder-manager.sh
#   command line:
#     add a custom colour:          colorfolder-manager.sh add "Teal" "#008080"
#     edit by hex:                  colorfolder-manager.sh edit "#008080" "Sea" "#009999"
#     remove by hex:                colorfolder-manager.sh remove "#008080"
#     list custom colours:          colorfolder-manager.sh list
#     rebuild icons + service menu: colorfolder-manager.sh regen
#
# Files this script owns:
#   ~/.config/color-folder/custom-colors.conf     one "name<TAB>#hex" per line
#   ~/.local/share/icons/hicolor/scalable/actions/
#     colorfolder-<hex>.svg                       generated tinted folder icon
#
# For headless testing, COLORFOLDER_SERVICE_DIR overrides the detected
# service-menu directory.

DEBUG=0  # set to 1 in order to print debug messages to the log file
LOGFILE=~/.local/share/color_folder.log

log() {
    if [ "$DEBUG" != 0 ]; then
        echo "$(date) color folder manager: $1" >> "$LOGFILE"
    fi
}

CONFIG_DIR="$HOME/.config/color-folder"
CONFIG_FILE="$CONFIG_DIR/custom-colors.conf"
ICON_DIR="$HOME/.local/share/icons/hicolor/scalable/actions"

# The eleven built-in presets, in menu order. Keep in sync with
# colorfolder-breeze.desktop; they are never written to by this script.
PRESETS=(Red Orange Yellow Green Blue Violet Magenta Brown Cyan Grey Black)

# ── Locate the service-menu directory (same resolution as install.sh) ────────
resolve_service_dir() {
    local config_tool="" paths p arr

    if [ -n "$COLORFOLDER_SERVICE_DIR" ]; then
        echo "$COLORFOLDER_SERVICE_DIR"
        return 0
    fi

    if command -v kf6-config &>/dev/null; then
        config_tool="kf6-config"
    elif command -v kf5-config &>/dev/null; then
        config_tool="kf5-config"
    fi

    if [ -n "$config_tool" ]; then
        paths=$("$config_tool" --path services 2>/dev/null || true)
        IFS=":" read -ra arr <<< "$paths"
        for p in "${arr[@]}"; do
            if [ -n "$p" ] && [[ "$p" != /usr/* ]]; then
                echo "$p"
                return 0
            fi
        done
    fi

    echo "$HOME/.local/share/kio/servicemenus"
}

SERVICE_DIR=$(resolve_service_dir)
DESKTOP_FILE="$SERVICE_DIR/colorfolder.desktop"

# Directory of this script: in an installed system both scripts live together,
# so the absolute path of colorfolder.sh follows from ours.
SCRIPT_DIR=$(dirname "$(realpath "$0")")
APPLY_SCRIPT="$SCRIPT_DIR/colorfolder.sh"

# ── Normalise a colour value to "#rrggbb" (lowercase) ────────────────────────
# Accepts what kdialog --getcolor prints plus a couple of forgiving forms.
normalise_hex() {
    local hex r g b
    hex=$(echo "$1" | tr -d ' ' | tr 'A-F' 'a-f')
    if [[ "$hex" =~ ^#[0-9a-f]{6}$ ]]; then
        echo "$hex"
    elif [[ "$hex" =~ ^[0-9a-f]{6}$ ]]; then
        echo "#$hex"
    elif [[ "$hex" =~ ^[0-9]{1,3},[0-9]{1,3},[0-9]{1,3}$ ]]; then
        IFS=, read -r r g b <<< "$hex"
        printf '#%02x%02x%02x' "$r" "$g" "$b"
    else
        return 1
    fi
}

# Icon/identifier stem for a hex: "colorfolder-008080"
hex_stem() {
    echo "colorfolder-${1#\#}"
}

clean_name() {
    echo "$1" | tr -d '\t\n' | sed 's/^ *//; s/ *$//'
}

# ── Custom colour config access ──────────────────────────────────────────────
# Each line: name<TAB>#hex

load_customs() {
    [ -f "$CONFIG_FILE" ] || return 0
    while IFS=$'\t' read -r name hex; do
        [ -n "$name" ] && [ -n "$hex" ] && printf '%s\t%s\n' "$name" "$hex"
    done < "$CONFIG_FILE"
}

add_custom() {
    mkdir -p "$CONFIG_DIR"
    printf '%s\t%s\n' "$1" "$2" >> "$CONFIG_FILE"
}

# Update the line whose hex matches $1 with a new name ($2) and hex ($3).
update_custom() {
    local tmp
    tmp=$(mktemp)
    load_customs | awk -F'\t' -v old="$1" -v name="$2" -v hex="$3" \
        'BEGIN { OFS="\t" } { print ($2 == old ? name : $1), ($2 == old ? hex : $2) }' > "$tmp"
    mv "$tmp" "$CONFIG_FILE"
}

remove_custom() {
    local tmp
    tmp=$(mktemp)
    load_customs | awk -F'\t' -v hex="$1" '$2 != hex' > "$tmp"
    mv "$tmp" "$CONFIG_FILE"
}

name_for_hex() {
    load_customs | awk -F'\t' -v hex="$1" '$2 == hex { print $1; exit }'
}

# True if a custom colour with this hex already exists.
hex_in_use() {
    load_customs | awk -F'\t' -v hex="$1" '$2 == hex { found=1 } END { exit !found }'
}

# ── Icon generation ──────────────────────────────────────────────────────────
# A flat folder shape (tab top-left) tinted with the custom colour. Scalable
# SVG in the user's hicolor tree, so one file serves every icon size.

write_icon() {
    local hex="$1" stem
    stem=$(hex_stem "$hex")
    mkdir -p "$ICON_DIR"
    cat > "$ICON_DIR/$stem.svg" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16">
  <path fill="$hex" d="M2 2h4.6l1.4 2H14a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1H2a1 1 0 0 1-1-1V3a1 1 0 0 1 1-1z"/>
</svg>
EOF
    chmod 644 "$ICON_DIR/$stem.svg"
}

# Remove a colour's icon. Hexes are unique, so no other entry can share it.
remove_icon() {
    local hex="$1" stem
    stem=$(hex_stem "$hex")
    rm -f "$ICON_DIR/$stem.svg"
}

refresh_caches() {
    # Pick up new/removed icons and service-menu entries.
    touch "$HOME/.local/share/icons/hicolor" 2>/dev/null || true
    if command -v kbuildsycoca6 &>/dev/null; then
        kbuildsycoca6 --noincremental 2>/dev/null || kbuildsycoca6 2>/dev/null || true
    elif command -v kbuildsycoca5 &>/dev/null; then
        kbuildsycoca5 2>/dev/null || true
    fi
}

# ── Service-menu regeneration ────────────────────────────────────────────────
# Rewrites only the generated custom section of the installed .desktop file.
# The preset actions above it are static and never modified.

regen_desktop() {
    if [ ! -f "$DESKTOP_FILE" ]; then
        echo "Error: $DESKTOP_FILE not found. Install Color Folder first." >&2
        return 1
    fi

    local tmp name hex stem
    tmp=$(mktemp)

    # 1. Drop previously generated [Desktop Action Custom-*] blocks and strip
    #    their entries from the Actions list (also tidy stray semicolons).
    #    Note: action identifiers may only contain alphanumerics and '-'.
    awk '
        /^\[Desktop Action Custom-/ { skip=1; next }
        /^\[/                       { skip=0 }
        !skip
    ' "$DESKTOP_FILE" \
    | sed -E '/^Actions=/ { s/;?Custom-[0-9a-f]{6}//g; s/;;+/;/g; s/;+$// }' > "$tmp"

    # 2. Append the current custom colours to the Actions list…
    while IFS=$'\t' read -r name hex; do
        sed -i "/^Actions=/ s/\$/;Custom-${hex#\#}/" "$tmp"
    done < <(load_customs)

    # 3. … and their action blocks.
    while IFS=$'\t' read -r name hex; do
        stem=$(hex_stem "$hex")
        {
            printf '\n[Desktop Action Custom-%s]\n' "${hex#\#}"
            printf 'Name=%s\n' "$name"
            printf 'Icon=%s\n' "$stem"
            printf 'Exec=for f in %%F; do %s %s "$f/.directory"; done\n' "$APPLY_SCRIPT" "$stem"
        } >> "$tmp"
    done < <(load_customs)

    mv "$tmp" "$DESKTOP_FILE"
    log "regenerated $DESKTOP_FILE"
    refresh_caches
}

# Keep icons in sync with the config (used after add/edit/remove).
sync_state() {
    local hex
    while IFS=$'\t' read -r name hex; do
        write_icon "$hex"
    done < <(load_customs)
    regen_desktop
}

# ── kdialog front end ────────────────────────────────────────────────────────

prompt_name() {
    local name
    name=$(kdialog --title "Color Folder" --inputbox "Name for this colour:" "$1") || return 1
    name=$(clean_name "$name")
    if [ -z "$name" ]; then
        kdialog --title "Color Folder" --error "The colour name must not be empty."
        return 1
    fi
    echo "$name"
}

prompt_hex() {
    local hex
    hex=$(kdialog --title "Color Folder" --getcolor "$1") || return 1
    hex=$(normalise_hex "$hex") || {
        kdialog --title "Color Folder" --error "That does not look like a valid colour."
        return 1
    }
    echo "$hex"
}

manage_existing() {
    local name="$1" hex="$2" choice new_name new_hex
    [ -n "$name" ] || return 0

    choice=$(kdialog --title "Color Folder" --menu \
        "$name ($hex)" \
        edit   "Edit…" \
        delete "Delete" \
        back   "Back") || return 0

    case "$choice" in
        edit)
            new_name=$(prompt_name "$name") || return 0
            new_hex=$(prompt_hex "$hex")    || return 0
            if [ "$new_hex" != "$hex" ] && hex_in_use "$new_hex"; then
                kdialog --title "Color Folder" --error \
                    "A custom colour with $new_hex already exists."
                return 0
            fi
            update_custom "$hex" "$new_name" "$new_hex"
            write_icon "$new_hex"
            remove_icon "$hex"
            sync_state
            ;;
        delete)
            if kdialog --title "Color Folder" --yesno \
                "Delete the custom colour \"$name\" ($hex)? Folders already coloured with it keep their icon."; then
                remove_custom "$hex"
                remove_icon "$hex"
                sync_state
            fi
            ;;
    esac
}

run_gui() {
    if ! command -v kdialog &>/dev/null; then
        echo "Error: kdialog is required for the colour manager but was not found." >&2
        exit 1
    fi
    if [ ! -f "$DESKTOP_FILE" ]; then
        kdialog --title "Color Folder" --error \
            "$DESKTOP_FILE not found. Install Color Folder first."
        exit 1
    fi

    while true; do
        # Build the colour list: presets first (locked), then customs.
        local -a args=( add "Add a new custom colour…" )
        local p name hex
        for p in "${PRESETS[@]}"; do
            args+=( "preset:$p" "$p (built-in)" )
        done
        while IFS=$'\t' read -r name hex; do
            args+=( "custom:$hex" "$name ($hex)" )
        done < <(load_customs)
        args+=( quit "Close" )

        local choice
        choice=$(kdialog --title "Color Folder — Manage Colours" \
            --menu "Built-in presets cannot be changed. Pick a colour to manage it, or add your own:" \
            "${args[@]}") || exit 0

        case "$choice" in
            add)
                local new_name new_hex
                new_name=$(prompt_name "My colour") || continue
                new_hex=$(prompt_hex "#ff8800")     || continue
                if hex_in_use "$new_hex"; then
                    kdialog --title "Color Folder" --error \
                        "A custom colour with $new_hex already exists."
                    continue
                fi
                add_custom "$new_name" "$new_hex"
                write_icon "$new_hex"
                sync_state
                ;;
            preset:*)
                kdialog --title "Color Folder" --msgbox \
                    "\"${choice#preset:}\" is a built-in preset and cannot be edited or deleted."
                ;;
            custom:*)
                hex="${choice#custom:}"
                manage_existing "$(name_for_hex "$hex")" "$hex"
                ;;
            quit)
                exit 0
                ;;
        esac
    done
}

# ── Entry point ──────────────────────────────────────────────────────────────

# Mutating commands and the GUI need an installed service menu to regenerate.
require_installed() {
    if [ ! -f "$DESKTOP_FILE" ]; then
        echo "Error: $DESKTOP_FILE not found. Install Color Folder first." >&2
        exit 1
    fi
}

usage() {
    cat <<'EOF'
Color Folder — colour manager

usage:
  colorfolder-manager.sh                     open the interactive manager
  colorfolder-manager.sh add NAME HEX        add a custom colour
  colorfolder-manager.sh edit HEX NAME HEX   rename/recolor (matched by hex)
  colorfolder-manager.sh remove HEX          remove a custom colour
  colorfolder-manager.sh list                list custom colours
  colorfolder-manager.sh regen               rebuild icons and service menu

HEX is a colour like "#008080" (with or without '#', or r,g,b).
EOF
}

case "${1:-}" in
    ""|gui)
        run_gui
        ;;
    add)
        # add <name> <hex>
        require_installed
        hex=$(normalise_hex "$3") || { echo "Invalid hex colour: $3" >&2; exit 1; }
        name=$(clean_name "$2")
        [ -n "$name" ] || { echo "Colour name must not be empty." >&2; exit 1; }
        if hex_in_use "$hex"; then
            echo "Error: a custom colour with $hex already exists ($(name_for_hex "$hex"))." >&2
            exit 1
        fi
        add_custom "$name" "$hex"
        write_icon "$hex"
        sync_state || exit 1
        echo "Added custom colour: $name $hex"
        ;;
    edit)
        # edit <old-hex> <new-name> <new-hex>
        require_installed
        old_hex=$(normalise_hex "$2") || { echo "Invalid hex colour: $2" >&2; exit 1; }
        new_hex=$(normalise_hex "$4") || { echo "Invalid hex colour: $4" >&2; exit 1; }
        name=$(clean_name "$3")
        [ -n "$name" ] || { echo "Colour name must not be empty." >&2; exit 1; }
        if [ "$new_hex" != "$old_hex" ] && hex_in_use "$new_hex"; then
            echo "Error: a custom colour with $new_hex already exists ($(name_for_hex "$new_hex"))." >&2
            exit 1
        fi
        update_custom "$old_hex" "$name" "$new_hex"
        write_icon "$new_hex"
        [ "$new_hex" != "$old_hex" ] && remove_icon "$old_hex"
        sync_state || exit 1
        echo "Updated custom colour: $name $new_hex"
        ;;
    remove)
        # remove <hex>
        require_installed
        hex=$(normalise_hex "$2") || { echo "Invalid hex colour: $2" >&2; exit 1; }
        remove_custom "$hex"
        remove_icon "$hex"
        sync_state || exit 1
        echo "Removed custom colour: $hex"
        ;;
    list)
        load_customs
        ;;
    regen)
        require_installed
        sync_state || exit 1
        echo "Service menu and icons regenerated."
        ;;
    --help|-h)
        usage
        ;;
    *)
        echo "Unknown option: $1 (try --help)" >&2
        exit 1
        ;;
esac
