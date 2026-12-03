#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.json"
COMPAT_TOOLS_DIR="$HOME/.local/share/Steam/compatibilitytools.d"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

clean_path() {
    local p="$1"
    python3 - "$p" <<'PYEOF'
import os, sys
from urllib.parse import unquote, urlparse

s = sys.argv[1].strip()
if len(s) >= 2 and ((s[0] == "'" and s[-1] == "'") or (s[0] == '"' and s[-1] == '"')):
    s = s[1:-1]
elif not os.path.exists(s):
    for ch in (" ", "(", ")", "'", '"', "&", ";", "$", "[", "]"):
        s = s.replace("\\" + ch, ch)

if s.startswith("file://"):
    parsed = urlparse(s)
    if parsed.scheme == "file" and parsed.netloc in ("", "localhost"):
        s = unquote(parsed.path)

s = s.rstrip("/") or ("/" if s.startswith("/") else "")
if s.startswith("~"):
    s = os.path.expanduser(s)
print(s, end="")
PYEOF
}

prompt_yn_default_yes() {
    local prompt_text="$1"
    local reply=""
    while true; do
        if ! read -r -p "$prompt_text [Y/n]: " reply; then
            echo ""
            return 1
        fi
        reply="${reply,,}"
        if [[ -z "$reply" || "$reply" == "y" || "$reply" == "yes" ]]; then
            return 0
        elif [[ "$reply" == "n" || "$reply" == "no" ]]; then
            return 1
        else
            echo -e "${YELLOW}Please press [Enter] or type 'Y' for Yes, or type 'N' for No.${NC}"
        fi
    done
}

prompt_yn_default_no() {
    local prompt_text="$1"
    local reply=""
    while true; do
        if ! read -r -p "$prompt_text [y/N]: " reply; then
            echo ""
            return 1
        fi
        reply="${reply,,}"
        if [[ -z "$reply" || "$reply" == "n" || "$reply" == "no" ]]; then
            return 1
        elif [[ "$reply" == "y" || "$reply" == "yes" ]]; then
            return 0
        else
            echo -e "${YELLOW}Please type 'Y' for Yes, or press [Enter] / type 'N' for No.${NC}"
        fi
    done
}

is_ge_proton_dir() {
    local dir="$1"
    [[ -n "$dir" && -d "$dir" && -f "$dir/proton" ]] || return 1
    local bname ver_content=""
    bname="$(basename "$dir")"
    if [[ "${bname,,}" == *"ge-proton"* ]]; then
        return 0
    fi
    if [[ -f "$dir/version" ]]; then
        ver_content="$(tr -d '\r\n' < "$dir/version" 2>/dev/null || true)"
        [[ "${ver_content,,}" == *"ge-proton"* ]] && return 0
    fi
    return 1
}

shortest_proton_path() {
    local input_path="$1"
    python3 - "$input_path" <<'PYEOF'
import os, sys

target = sys.argv[1]
if not target:
    sys.exit(0)

target_real = os.path.realpath(target)
bname = os.path.basename(target)
candidates = [target]

search_bases = [
    os.path.expanduser("~/.steam/root/compatibilitytools.d"),
    os.path.expanduser("~/.steam/steam/compatibilitytools.d"),
    os.path.expanduser("~/.local/share/Steam/compatibilitytools.d"),
    os.path.expanduser("~/.var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d"),
    os.path.expanduser("~/.local/share/lutris/runners/proton"),
    "/usr/share/steam/compatibilitytools.d",
]

for base in search_bases:
    if os.path.isdir(base):
        cand = os.path.join(base, bname)
        if os.path.isdir(cand) and os.path.realpath(cand) == target_real:
            candidates.append(cand)
        try:
            for entry in os.listdir(base):
                full = os.path.join(base, entry)
                if os.path.isdir(full) and os.path.realpath(full) == target_real:
                    candidates.append(full)
        except OSError:
            pass

print(min(candidates, key=lambda p: (len(p), p)), end="")
PYEOF
}

find_ge_proton_builds() {
    local search_paths=(
        "$HOME/.steam/root/compatibilitytools.d"
        "$HOME/.steam/steam/compatibilitytools.d"
        "$HOME/.local/share/Steam/compatibilitytools.d"
        "$HOME/.var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d"
        "$HOME/.local/share/lutris/runners/proton"
        "/usr/share/steam/compatibilitytools.d"
    )
    local found_raw=()
    for sp in "${search_paths[@]}"; do
        if [[ -d "$sp" ]]; then
            while IFS= read -r dir; do
                is_ge_proton_dir "$dir" && found_raw+=("$dir")
            done < <(find -L "$sp" -maxdepth 1 -mindepth 1 -type d -iname "*GE-Proton*" 2>/dev/null || true)
        fi
    done

    [[ ${#found_raw[@]} -eq 0 ]] && return 0

    python3 - "${found_raw[@]}" <<'PYEOF'
import os, re, sys

def ver_key(path):
    name = os.path.basename(path)
    cleaned = re.sub(r'-(x86_64|aarch64|arm64)$', '', name, flags=re.IGNORECASE)
    return ([int(x) for x in re.findall(r'\d+', cleaned)], name.lower())

seen = {}
for p in sys.argv[1:]:
    real = os.path.realpath(p)
    if real not in seen or len(p) < len(seen[real]):
        seen[real] = p

for p in sorted(seen.values(), key=ver_key):
    print(p)
PYEOF
}

fetch_latest_ge_proton_info() {
    local api_url="https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest"
    local json_resp=""
    json_resp=$(curl -fsSL --connect-timeout 15 -H "Accept: application/vnd.github+json" "$api_url" 2>/dev/null || true)
    if [[ -z "$json_resp" ]]; then
        local effective_url="" tag="" arch="" tar_name="" tar_url=""
        effective_url=$(curl -fsSLI --connect-timeout 15 -o /dev/null -w '%{url_effective}' "https://github.com/GloriousEggroll/proton-ge-custom/releases/latest" 2>/dev/null || true)
        tag="${effective_url##*/}"
        if [[ -n "$tag" && "$tag" == GE-Proton* ]]; then
            arch="$(uname -m)"
            if [[ "$arch" == "aarch64" || "$arch" == "arm64" ]]; then
                tar_name="${tag}-aarch64.tar.gz"
            else
                tar_name="${tag}-x86_64.tar.gz"
            fi
            tar_url="https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${tag}/${tar_name}"
            if curl -fsSLI --connect-timeout 10 "$tar_url" >/dev/null 2>&1; then
                printf '%s|%s|%s\n' "$tag" "$tar_name" "$tar_url"
                return 0
            fi
            tar_name="${tag}.tar.gz"
            tar_url="https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${tag}/${tar_name}"
            if curl -fsSLI --connect-timeout 10 "$tar_url" >/dev/null 2>&1; then
                printf '%s|%s|%s\n' "$tag" "$tar_name" "$tar_url"
                return 0
            fi
        fi
        return 1
    fi

    printf '%s' "$json_resp" | python3 -c "
import sys, json, platform
try:
    data = json.load(sys.stdin)
    tag = data.get('tag_name', '').strip()
    assets = data.get('assets', [])
    arch = platform.machine().lower()
    arch_suffix = '-aarch64.tar.gz' if arch in ('aarch64', 'arm64') else '-x86_64.tar.gz'
    tar_url, tar_name = '', ''
    for a in assets:
        name, url = a.get('name', ''), a.get('browser_download_url', '')
        if name.endswith(arch_suffix) and not name.endswith('.sha512sum'):
            tar_url, tar_name = url, name
            break
    if not tar_url:
        for a in assets:
            name, url = a.get('name', ''), a.get('browser_download_url', '')
            if name.endswith('.tar.gz') and not name.endswith('.sha512sum'):
                tar_url, tar_name = url, name
                break
    if tag and tar_url and tar_name:
        print(f'{tag}|{tar_name}|{tar_url}')
        sys.exit(0)
except Exception:
    pass
sys.exit(1)
"
}

install_ge_proton_release() {
    local target_dir="${1:-$COMPAT_TOOLS_DIR}"
    local release_info=""
    release_info=$(fetch_latest_ge_proton_info || true)
    if [[ -z "$release_info" ]]; then
        echo -e "${RED}[ERROR] Could not fetch latest GE-Proton release metadata from GitHub.${NC}"
        return 1
    fi

    IFS='|' read -r rel_tag tar_name tar_url <<< "$release_info"
    local tar_stem="${tar_name%.tar.gz}"
    mkdir -p "$target_dir"

    local candidate=""
    for candidate in "$target_dir/$tar_stem" "$target_dir/$rel_tag"; do
        if is_ge_proton_dir "$candidate"; then
            PROTON_DIR="$(shortest_proton_path "$candidate")"
            echo -e "${GREEN}[OK] Using $rel_tag at: $PROTON_DIR${NC}"
            return 0
        fi
    done

    local tmp_dir="/tmp/project_bo4_ge_proton"
    mkdir -p "$tmp_dir"
    local archive_path="$tmp_dir/$tar_name"

    echo -e "${YELLOW}Downloading $rel_tag ($tar_name)...${NC}"
    if ! curl -fL --connect-timeout 15 --progress-bar "$tar_url" -o "${archive_path}.part"; then
        rm -f "${archive_path}.part"
        return 1
    fi
    mv "${archive_path}.part" "$archive_path"

    echo -e "${YELLOW}Extracting $tar_name into $target_dir ...${NC}"
    if ! tar -xzf "$archive_path" -C "$target_dir"; then
        rm -f "$archive_path"
        return 1
    fi
    rm -f "$archive_path"

    local installed_path=""
    for candidate in "$target_dir/$tar_stem" "$target_dir/$rel_tag"; do
        if is_ge_proton_dir "$candidate"; then
            installed_path="$candidate"
            break
        fi
    done
    if [[ -z "$installed_path" ]]; then
        installed_path=$(find -L "$target_dir" -maxdepth 1 -mindepth 1 -type d -iname "*${rel_tag}*" 2>/dev/null | sort -V | tail -n 1 || true)
    fi

    if ! is_ge_proton_dir "$installed_path"; then
        return 1
    fi

    PROTON_DIR="$(shortest_proton_path "$installed_path")"
    echo -e "${GREEN}[OK] Installed GE-Proton release: $PROTON_DIR${NC}"
    return 0
}

select_or_install_ge_proton() {
    mapfile -t local_ge < <(find_ge_proton_builds)
    if [[ ${#local_ge[@]} -gt 0 ]]; then
        local newest_local
        newest_local="$(shortest_proton_path "${local_ge[-1]}")"
        if prompt_yn_default_yes "Use detected local GE-Proton '$newest_local'?"; then
            PROTON_DIR="$newest_local"
            return 0
        fi
    fi
    if prompt_yn_default_yes "Download and install the latest standalone GE-Proton release now?"; then
        install_ge_proton_release "$COMPAT_TOOLS_DIR" && return 0
    fi
    return 1
}

echo -e "${BLUE}================================================================${NC}"
echo -e "${BLUE}   Project BO4 (Shield Client) - Prefix & Setup Repair Tool     ${NC}"
echo -e "${BLUE}================================================================${NC}\n"

# 1. Load configuration from config.json or prompt user
GAME_DIR=""
PREFIX_DIR=""
PROTON_DIR=""
UMU_BIN=""
INSTALL_TYPE="clean_or_bnet_copy"

if [[ -f "$CONFIG_FILE" ]]; then
    echo -e "${GREEN}[OK] Found config.json at: $CONFIG_FILE${NC}"
    read_cfg() {
        python3 - "$CONFIG_FILE" "$1" "$2" <<'PYEOF'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    print(json.load(f).get(sys.argv[2], sys.argv[3]))
PYEOF
    }
    GAME_DIR="$(read_cfg game_dir '')"
    PREFIX_DIR="$(read_cfg prefix_dir '')"
    PROTON_DIR="$(read_cfg proton_dir '')"
    UMU_BIN="$(read_cfg umu_bin '')"
    INSTALL_TYPE="$(read_cfg install_type 'clean_or_bnet_copy')"
else
    echo -e "${YELLOW}[INFO] No config.json found in $SCRIPT_DIR.${NC}"
    while true; do
        read -re -p "Drag & drop your 'Call of Duty Black Ops 4' folder: " RAW_GAME
        GAME_DIR="$(clean_path "$RAW_GAME")"
        if [[ -n "$GAME_DIR" && -d "$GAME_DIR" && -f "$GAME_DIR/BlackOps4.exe" ]]; then
            break
        fi
        echo -e "${RED}[ERROR] 'BlackOps4.exe' was not found in '$GAME_DIR'. Please check the directory path.${NC}"
    done
    while true; do
        read -re -p "Drag & drop your Wine/Proton prefix folder to inspect/repair: " RAW_PREFIX
        PREFIX_DIR="$(clean_path "$RAW_PREFIX")"
        if [[ -z "$PREFIX_DIR" ]]; then
            echo -e "${RED}[ERROR] Please provide a prefix folder path.${NC}"
        elif [[ "$PREFIX_DIR" == "$GAME_DIR" || -f "$PREFIX_DIR/BlackOps4.exe" ]]; then
            echo -e "${RED}[ERROR] The prefix folder cannot be your game installation folder!${NC}"
        else
            break
        fi
    done
    read -re -p "Drag & drop your GE-Proton folder (or press [Enter] to auto-detect): " RAW_PROTON
    PROTON_DIR="$(clean_path "$RAW_PROTON")"

    for umu_cand in \
        "$(command -v umu-run 2>/dev/null || true)" \
        "$HOME/.local/bin/umu-run" \
        "$HOME/.local/share/lutris/runtime/umu/umu-run" \
        "$HOME/.local/share/faugus-launcher/umu-run" \
        "/usr/bin/umu-run"
    do
        if [[ -n "$umu_cand" && -f "$umu_cand" && -x "$umu_cand" ]]; then
            UMU_BIN="$umu_cand"
            break
        fi
    done
fi

# Strictly require GE-Proton & normalize to shortest path
if ! is_ge_proton_dir "$PROTON_DIR"; then
    if [[ -n "$PROTON_DIR" ]]; then
        echo -e "${RED}[ERROR] '$PROTON_DIR' is missing or is NOT a GE-Proton build! GE-Proton is strictly required.${NC}"
    fi
    if ! select_or_install_ge_proton; then
        while ! is_ge_proton_dir "$PROTON_DIR"; do
            read -re -p "Drag & drop a valid GE-Proton folder here or enter the path: " RAW_PROTON
            PROTON_DIR="$(clean_path "$RAW_PROTON")"
            is_ge_proton_dir "$PROTON_DIR" || echo -e "${RED}[ERROR] '$PROTON_DIR' is not a valid GE-Proton installation (must be GE-Proton and contain 'proton').${NC}"
        done
    fi
fi
PROTON_DIR="$(shortest_proton_path "$PROTON_DIR")"

if [[ -n "$GAME_DIR" && -d "$GAME_DIR" && -n "$PREFIX_DIR" ]]; then
    python3 - "$CONFIG_FILE" "$GAME_DIR" "$PREFIX_DIR" "$PROTON_DIR" "$UMU_BIN" "$INSTALL_TYPE" "$SCRIPT_DIR" <<'PYEOF'
import json, os, sys
cfg_path, game_dir, prefix_dir, proton_dir, umu_bin, install_type, script_dir = sys.argv[1:8]
data = json.load(open(cfg_path, "r", encoding="utf-8")) if os.path.isfile(cfg_path) else {}
data.update({
    "game_dir": game_dir or data.get("game_dir", ""),
    "prefix_dir": prefix_dir or data.get("prefix_dir", ""),
    "proton_dir": proton_dir,
    "umu_bin": umu_bin,
    "install_type": install_type or data.get("install_type", "clean_or_bnet_copy"),
    "script_dir": script_dir,
})
with open(cfg_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=4)
PYEOF
fi

echo -e "\nTarget configuration:"
echo "  Game Directory : ${GAME_DIR:-<not set>}"
echo "  Prefix Path    : ${PREFIX_DIR:-<not set>}"
echo "  GE-Proton      : ${PROTON_DIR:-<not set>}"
echo "  umu-run        : ${UMU_BIN:-<fallback to wine>}"
echo ""

WINE_ROOT="$PREFIX_DIR"
[[ -d "$PREFIX_DIR/pfx" ]] && WINE_ROOT="$PREFIX_DIR/pfx"

resolve_proton_bin() {
    local bin_name="$1"
    if [[ -x "$PROTON_DIR/files/bin/$bin_name" ]]; then
        printf '%s' "$PROTON_DIR/files/bin/$bin_name"
    elif [[ -x "$PROTON_DIR/dist/bin/$bin_name" ]]; then
        printf '%s' "$PROTON_DIR/dist/bin/$bin_name"
    fi
}

run_in_prefix() {
    if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then
        WINEPREFIX="$PREFIX_DIR" PROTONPATH="$PROTON_DIR" "$UMU_BIN" "$@"
    else
        local wine_bin=""
        wine_bin="$(resolve_proton_bin wine || true)"
        if [[ -z "$wine_bin" ]]; then
            echo -e "${RED}[ERROR] Neither umu-run nor Proton wine binary found under '$PROTON_DIR'.${NC}" >&2
            return 1
        fi
        WINEPREFIX="$WINE_ROOT" "$wine_bin" "$@"
    fi
}

TMP_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/project-bo4-runtimes"
mkdir -p "$TMP_DIR"
REPAIR_LOG="$TMP_DIR/repair_setup.log"
: > "$REPAIR_LOG"

run_with_timer() {
    local label="$1"
    shift
    echo "=== $label ===" >> "$REPAIR_LOG"
    "$@" >>"$REPAIR_LOG" 2>&1 &
    local pid=$!
    local elapsed=0
    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  -> %s (please wait... %ds)" "$label" "$elapsed"
        sleep 1
        elapsed=$((elapsed + 1))
    done
    local rc=0
    wait "$pid" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        printf "\r  -> %s [done in %ds]                       \n" "$label" "$elapsed"
    else
        printf "\r  -> %s [exited with code %d after %ds]       \n" "$label" "$rc" "$elapsed"
    fi
    return "$rc"
}

download_if_missing() {
    local url="$1"
    local dest="$2"
    [[ -s "$dest" ]] && return 0
    rm -f "${dest}.part"
    curl -fL --connect-timeout 15 --progress-bar "$url" -o "${dest}.part"
    mv "${dest}.part" "$dest"
}

webview2_is_present() {
    local root="$PREFIX_DIR"
    [[ -d "$PREFIX_DIR/pfx" ]] && root="$PREFIX_DIR/pfx"
    if [[ -d "$root/drive_c" ]]; then
        local found=""
        found=$(find "$root/drive_c" -maxdepth 6 -iname "msedgewebview2.exe" -print -quit 2>/dev/null || true)
        [[ -n "$found" ]] && return 0
    fi
    return 1
}

trigger_full_reset() {
    local reason="$1"
    echo -e "\n${RED}================================================================${NC}"
    echo -e "${RED} CRITICAL: Prefix is completely corrupted or unusable!          ${NC}"
    echo -e "${RED} Reason: $reason${NC}"
    echo -e "${RED} Log   : $REPAIR_LOG${NC}"
    echo -e "${RED}================================================================${NC}"
    echo -e "${YELLOW}This prefix cannot be repaired in-place.${NC}"
    echo "To resolve this cleanly, the broken prefix directory must be wiped"
    echo "and rebuilt from scratch via Setup.sh (your game files will NOT be touched)."
    echo ""
    if prompt_yn_default_no "Do you approve deleting the broken prefix '$PREFIX_DIR' and launching Setup.sh?"; then
        if [[ -n "$PREFIX_DIR" && "$PREFIX_DIR" != "/" && "$PREFIX_DIR" != "$HOME" && "$PREFIX_DIR" != "$GAME_DIR" && ! -f "$PREFIX_DIR/BlackOps4.exe" && -d "$PREFIX_DIR" ]]; then
            echo -e "${YELLOW}Removing broken prefix: $PREFIX_DIR ...${NC}"
            rm -rf "$PREFIX_DIR"
        elif [[ -f "$PREFIX_DIR/BlackOps4.exe" || "$PREFIX_DIR" == "$GAME_DIR" ]]; then
            echo -e "${RED}[ABORTED] Refusing to delete '$PREFIX_DIR' because it appears to contain the game installation!${NC}"
            exit 1
        fi
        if [[ -f "$CONFIG_FILE" ]]; then
            echo -e "${YELLOW}Removing stale config.json...${NC}"
            rm -f "$CONFIG_FILE"
        fi
        echo -e "${GREEN}[OK] Cleanup complete. Launching Setup.sh now...${NC}\n"
        chmod +x "$SCRIPT_DIR/Setup.sh"
        exec "$SCRIPT_DIR/Setup.sh"
    else
        echo -e "${RED}Cleanup aborted by user. No files were deleted.${NC}"
        exit 1
    fi
}

# 2. Stop any hanging wineserver / game processes inside this prefix
echo -e "${YELLOW}[1/4] Stopping any hanging Wine/Proton processes in prefix...${NC}"
if [[ -n "$PREFIX_DIR" && -d "$PREFIX_DIR" ]]; then
    WS_BIN="$(resolve_proton_bin wineserver || true)"
    [[ -n "$WS_BIN" ]] && WINEPREFIX="$WINE_ROOT" "$WS_BIN" -k >/dev/null 2>&1 || true
    pkill -f "BlackOps4.exe|Launch Project BO4.exe" >/dev/null 2>&1 || true
    echo -e "  -> Done."
fi

# 3. Diagnose prefix health & structure
echo -e "\n${YELLOW}[2/4] Diagnosing Wine/Proton prefix health...${NC}"

[[ -z "$PREFIX_DIR" || ! -d "$PREFIX_DIR" ]] && trigger_full_reset "Prefix directory '$PREFIX_DIR' does not exist."

if [[ ! -f "$WINE_ROOT/system.reg" || ! -f "$WINE_ROOT/user.reg" || ! -d "$WINE_ROOT/drive_c/windows/system32" ]]; then
    trigger_full_reset "Missing core Wine registry or system32 files inside '$WINE_ROOT'."
fi

if [[ ! -s "$WINE_ROOT/system.reg" || ! -s "$WINE_ROOT/user.reg" ]]; then
    trigger_full_reset "Wine registry files (system.reg / user.reg) are empty or corrupted."
fi

echo "  -> Running live prefix responsiveness check..."
if ! run_with_timer "Testing wineboot & registry access" run_in_prefix wineboot -u; then
    trigger_full_reset "wineboot failed to initialize or update the existing prefix."
fi

if ! run_in_prefix reg query "HKCU\\Software\\Wine" >/dev/null 2>&1; then
    trigger_full_reset "Registry query failed - Wine registry hive is unreadable."
fi

echo -e "${GREEN}[OK] Prefix core structure is intact and repairable!${NC}"

# 4. Repair Battle.net registry keys & runtimes in-place
echo -e "\n${YELLOW}[3/4] Repairing Battle.net registry keys, WebView2 & VC++ 2022...${NC}"

WV2_EXE="$TMP_DIR/MicrosoftEdgeWebview2Setup.exe"
VCRUN_EXE="$TMP_DIR/vc_redist.x64.exe"

download_if_missing "https://go.microsoft.com/fwlink/p/?LinkId=2124703" "$WV2_EXE"
download_if_missing "https://aka.ms/vs/17/release/vc_redist.x64.exe" "$VCRUN_EXE"

echo "  -> Restoring Battle.net platform registry keys..."
run_in_prefix reg add "HKLM\\SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\Battle.net\\Capabilities" /v "ApplicationName" /t REG_SZ /d "Battle.net" /f >/dev/null
run_in_prefix reg add "HKCU\\Software\\Blizzard Entertainment\\Battle.net\\Launch Options\\VIPR" /v "CONNECTION_STRING" /t REG_SZ /d "eu.actual.battle.net" /f >/dev/null

echo "  -> Setting temporary Windows version to 'win7' for WebView2 repair..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win7 /f >/dev/null

echo -e "  ${RED}PLEASE WAIT: Repairing Microsoft Edge WebView2 Runtime silently (30-90s)...${NC}"
WV2_RC=0
run_with_timer "Repairing Microsoft Edge WebView2 Runtime" run_in_prefix "$WV2_EXE" /silent /install || WV2_RC=$?

echo "  -> Reverting Windows version to 'win10'..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win10 /f >/dev/null

if ! webview2_is_present; then
    trigger_full_reset "WebView2 Runtime installer failed (exit code $WV2_RC) and msedgewebview2.exe is missing."
fi

VC_RC=0
run_with_timer "Repairing Visual C++ 2015-2022 Redistributable (x64)" run_in_prefix "$VCRUN_EXE" /install /quiet /norestart || VC_RC=$?
if [[ "$VC_RC" -ne 0 && "$VC_RC" -ne 1638 && "$VC_RC" -ne 3010 ]]; then
    trigger_full_reset "Visual C++ 2015-2022 installer failed inside the prefix (exit code $VC_RC)."
fi

# 5. Verify game directory files (ensure REV.Runtime.dll is in game directory!) & launcher script
echo -e "\n${YELLOW}[4/4] Verifying game files, DLLs, and launcher script...${NC}"
if [[ -n "$GAME_DIR" && -d "$GAME_DIR" ]]; then
    BACKUP_DIR="$GAME_DIR/old_data_backup"
    mkdir -p "$BACKUP_DIR"

    if [[ ! -f "$GAME_DIR/REV.Runtime.dll" && -f "$BACKUP_DIR/REV.Runtime.dll" ]]; then
        echo -e "  ${YELLOW}[WARNING] 'REV.Runtime.dll' must be in the game directory ($GAME_DIR), otherwise the game will not work!${NC}"
        mv "$BACKUP_DIR/REV.Runtime.dll" "$GAME_DIR/REV.Runtime.dll"
        echo -e "  -> ${GREEN}[OK] Restored 'REV.Runtime.dll' from old_data_backup into the game directory.${NC}"
    elif [[ ! -f "$GAME_DIR/REV.Runtime.dll" ]]; then
        echo -e "  ${RED}[ERROR] 'REV.Runtime.dll' is missing from '$GAME_DIR'! This DLL must be in the game directory, otherwise the game will not work.${NC}"
    fi

    for file in "d3d11.dll" "BlackOps4_boot.exe" "d3dcompiler_46.dll" "dbghelp.dll" "Start BO4 (English).exe" "Start BO4 (Russian).exe"; do
        if [[ -f "$GAME_DIR/$file" ]]; then
            mv "$GAME_DIR/$file" "$BACKUP_DIR/"
            echo "  -> Isolated conflicting legacy file to old_data_backup: $file"
        fi
    done

    EXE_ZIP="$GAME_DIR/project-bo4/launcher/exe.zip"
    if [[ -f "$EXE_ZIP" ]]; then
        if [[ -f "$GAME_DIR/BlackOps4.exe" && ! -f "$BACKUP_DIR/BlackOps4.exe" ]]; then
            cp "$GAME_DIR/BlackOps4.exe" "$BACKUP_DIR/BlackOps4.exe"
        fi
        unzip -o "$EXE_ZIP" -d "$GAME_DIR/" >/dev/null
        echo "  -> Verified & refreshed patched BlackOps4.exe from exe.zip."
    fi

    if [[ -f "$SCRIPT_DIR/Finish_Setup.sh" && -f "$CONFIG_FILE" ]]; then
        echo -e "\n${BLUE}Refreshing launcher script and desktop shortcut via Finish_Setup.sh...${NC}"
        chmod +x "$SCRIPT_DIR/Finish_Setup.sh"
        exec "$SCRIPT_DIR/Finish_Setup.sh"
    fi
fi

echo -e "\n${GREEN}================================================================${NC}"
echo -e "${GREEN}   PREFIX REPAIR COMPLETED SUCCESSFULLY!                        ${NC}"
echo -e "${GREEN}================================================================${NC}"
