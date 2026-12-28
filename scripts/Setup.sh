#!/usr/bin/env bash
# ==============================================================================
# Project BO4 (Shield Client) - Unified Linux Manager & Installer (v2.0.0)
# Merges Setup.sh, Setup_Forward.sh, Finish_Setup.sh, and Repair_Setup.sh
# ==============================================================================
set -euo pipefail

VERSION="2.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.json"
COMPAT_TOOLS_DIR="$HOME/.local/share/Steam/compatibilitytools.d"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/project-bo4-runtimes"
RUNTIME_LOG="$CACHE_DIR/project_bo4_setup.log"

WV2_URL="https://go.microsoft.com/fwlink/?linkid=2124701"
WV2_PAGE_URL="https://developer.microsoft.com/en-us/microsoft-edge/webview2/"
WV2_FILENAME="MicrosoftEdgeWebView2RuntimeInstallerX64.exe"
WV2_MIN_BYTES=52428800   # 50 MiB sanity check

VCRUN_URL="https://aka.ms/vs/17/release/vc_redist.x64.exe"
VCRUN_FILENAME="vc_redist.x64.exe"
VCRUN_MIN_BYTES=10485760 # 10 MiB sanity check

DEFAULT_PREFIX="$HOME/Games/Prefixes/Project-BO4"

CONFLICT_FILES=(
    "d3d11.dll"
    "BlackOps4_boot.exe"
    "d3dcompiler_46.dll"
    "dbghelp.dll"
    "Start BO4 (English).exe"
    "Start BO4 (Russian).exe"
)

# Runtime configuration globals (always initialized for set -u)
GAME_DIR=""
PREFIX_DIR=""
PROTON_DIR=""
UMU_BIN=""
INSTALL_TYPE="clean_or_bnet_copy"
WINE_ROOT=""

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

mkdir -p "$CACHE_DIR"

# ==============================================================================
# Core Utilities & Prompts
# ==============================================================================

clear_screen() {
    if [[ -t 1 && -n "${TERM:-}" && "${TERM:-}" != "dumb" ]]; then
        clear 2>/dev/null || true
    fi
}

pause_prompt() {
    echo ""
    if [[ -t 0 ]]; then
        read -r -p "Press [Enter] to continue..." _ || true
    fi
}

update_wine_root() {
    if [[ -n "$PREFIX_DIR" && -d "$PREFIX_DIR/pfx" ]]; then
        WINE_ROOT="$PREFIX_DIR/pfx"
    else
        WINE_ROOT="$PREFIX_DIR"
    fi
}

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

copy_dir_no_clobber() {
    local src_dir="$1"
    local dst_dir="$2"
    python3 - "$src_dir" "$dst_dir" <<'PYEOF'
import os, shutil, sys

src_root, dst_root = sys.argv[1], sys.argv[2]
for root, _, files in os.walk(src_root):
    rel = os.path.relpath(root, src_root)
    target_dir = dst_root if rel == "." else os.path.join(dst_root, rel)
    os.makedirs(target_dir, exist_ok=True)
    for name in files:
        s_file = os.path.join(root, name)
        d_file = os.path.join(target_dir, name)
        if not os.path.exists(d_file):
            shutil.copy2(s_file, d_file)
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
            echo -e "${YELLOW}Please press [Enter] or type 'Y' for Yes, or 'N' for No.${NC}"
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

reset_runtime_log() {
    mkdir -p "$CACHE_DIR"
    : > "$RUNTIME_LOG"
    echo "Project BO4 Linux Manager v${VERSION} - Log started $(date '+%Y-%m-%d %H:%M:%S')" >> "$RUNTIME_LOG"
    echo "GAME_DIR=${GAME_DIR:-<unset>}" >> "$RUNTIME_LOG"
    echo "PREFIX_DIR=${PREFIX_DIR:-<unset>}" >> "$RUNTIME_LOG"
    echo "PROTON_DIR=${PROTON_DIR:-<unset>}" >> "$RUNTIME_LOG"
    echo "UMU_BIN=${UMU_BIN:-<wine-fallback>}" >> "$RUNTIME_LOG"
    echo "BO4_WV2_WIN7=${BO4_WV2_WIN7:-0} BO4_NO_NTSYNC=${BO4_NO_NTSYNC:-0}" >> "$RUNTIME_LOG"
    echo "----------------------------------------------------------------" >> "$RUNTIME_LOG"
}

run_with_timer() {
    local label="$1"
    shift
    echo "=== $label ($(date '+%Y-%m-%d %H:%M:%S')) ===" >> "$RUNTIME_LOG"
    "$@" >>"$RUNTIME_LOG" 2>&1 &
    local pid=$!
    local elapsed=0
    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  -> %s (please wait... %ds)   " "$label" "$elapsed"
        sleep 1 || break
        elapsed=$((elapsed + 1))
    done
    local rc=0
    wait "$pid" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        printf "\r  -> %s [done in %ds]                              \n" "$label" "$elapsed"
    else
        printf "\r  -> %s [exited with code %d after %ds]              \n" "$label" "$rc" "$elapsed"
    fi
    return "$rc"
}

# ==============================================================================
# Configuration (config.json)
# ==============================================================================

load_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        update_wine_root
        return 0
    fi

    local parsed=""
    parsed="$(python3 - "$CONFIG_FILE" <<'PYEOF'
import json, sys

try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict):
        sys.exit(1)
    fields = [
        str(data.get("game_dir", "") or ""),
        str(data.get("prefix_dir", "") or ""),
        str(data.get("proton_dir", "") or ""),
        str(data.get("umu_bin", "") or ""),
        str(data.get("install_type", "clean_or_bnet_copy") or "clean_or_bnet_copy"),
    ]
    for item in fields:
        print(item.replace("\n", " ").replace("\r", ""))
except Exception:
    sys.exit(1)
PYEOF
    )" || {
        echo -e "${YELLOW}[WARNING] Could not read '$CONFIG_FILE' (corrupted JSON). Starting unconfigured.${NC}"
        update_wine_root
        return 0
    }

    local lines=()
    mapfile -t lines <<< "$parsed"
    GAME_DIR="${lines[0]:-}"
    PREFIX_DIR="${lines[1]:-}"
    PROTON_DIR="${lines[2]:-}"
    UMU_BIN="${lines[3]:-}"
    INSTALL_TYPE="${lines[4]:-clean_or_bnet_copy}"
    update_wine_root
}

save_config() {
    python3 - "$CONFIG_FILE" "$GAME_DIR" "$PREFIX_DIR" "$PROTON_DIR" "$UMU_BIN" "$INSTALL_TYPE" "$SCRIPT_DIR" "$VERSION" <<'PYEOF'
import json, os, sys

cfg_path, game_dir, prefix_dir, proton_dir, umu_bin, install_type, script_dir, ver = sys.argv[1:9]
data = {}
if os.path.isfile(cfg_path):
    try:
        with open(cfg_path, "r", encoding="utf-8") as f:
            loaded = json.load(f)
        if isinstance(loaded, dict):
            data = loaded
    except Exception:
        data = {}

data.update({
    "game_dir": game_dir,
    "prefix_dir": prefix_dir,
    "proton_dir": proton_dir,
    "umu_bin": umu_bin,
    "install_type": install_type or "clean_or_bnet_copy",
    "script_dir": script_dir,
    "manager_version": ver,
})

tmp_path = cfg_path + ".tmp"
with open(tmp_path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=4)
os.replace(tmp_path, cfg_path)
PYEOF
    update_wine_root
}

# ==============================================================================
# System Dependencies, umu-run & Proton Helpers
# ==============================================================================

check_and_install_prereqs() {
    echo -e "${YELLOW}[Step] Checking system tools, GPU, and Vulkan support...${NC}"
    local missing_tools=()
    local tool=""
    for tool in curl unzip python3 tar; do
        command -v "$tool" &>/dev/null || missing_tools+=("$tool")
    done

    local has_vulkan=false
    command -v vulkaninfo &>/dev/null && has_vulkan=true

    local has_wine_or_umu=false
    if command -v umu-run &>/dev/null || command -v wine &>/dev/null; then
        has_wine_or_umu=true
    fi

    if [[ ${#missing_tools[@]} -eq 0 && "$has_vulkan" == true && "$has_wine_or_umu" == true ]]; then
        echo -e "${GREEN}[OK] Required system utilities detected.${NC}"
        return 0
    fi

    echo -e "${YELLOW}The following components are missing or not detected:${NC}"
    if [[ ${#missing_tools[@]} -gt 0 ]]; then
        echo "  - Base utilities: ${missing_tools[*]}"
    fi
    if [[ "$has_vulkan" == false ]]; then
        echo "  - Vulkan tools (vulkan-tools)"
    fi
    if [[ "$has_wine_or_umu" == false ]]; then
        echo "  - Wine / umu-launcher"
    fi

    if ! prompt_yn_default_yes "Attempt automatic installation of missing packages?"; then
        print_manual_driver_guide
        return 1
    fi

    if command -v pacman &>/dev/null; then
        local pkgs=(curl unzip python tar vulkan-tools wine vulkan-icd-loader)
        local multilib_on=false
        if grep -qE '^\[multilib\]' /etc/pacman.conf 2>/dev/null; then
            multilib_on=true
            pkgs+=(lib32-vulkan-icd-loader)
        fi
        local gpu_info=""
        if command -v lspci &>/dev/null; then
            gpu_info="$(lspci 2>/dev/null | grep -iE 'VGA|3D|Display' || true)"
        fi
        if [[ "${gpu_info,,}" == *"nvidia"* ]]; then
            echo -e "${DIM}  -> Detected NVIDIA GPU.${NC}"
        fi
        if [[ "${gpu_info,,}" == *"amd"* || "${gpu_info,,}" == *"ati"* || "${gpu_info,,}" == *"radeon"* ]]; then
            pkgs+=(mesa vulkan-radeon)
            [[ "$multilib_on" == true ]] && pkgs+=(lib32-mesa lib32-vulkan-radeon)
        fi
        if [[ "${gpu_info,,}" == *"intel"* ]]; then
            pkgs+=(mesa vulkan-intel)
            [[ "$multilib_on" == true ]] && pkgs+=(lib32-mesa lib32-vulkan-intel)
        fi
        sudo pacman -S --needed "${pkgs[@]}"
        if ! command -v umu-run &>/dev/null && pacman -Si umu-launcher &>/dev/null 2>&1; then
            sudo pacman -S --needed umu-launcher || true
        fi
        if [[ "$multilib_on" == false ]]; then
            echo -e "${YELLOW}[NOTE] '[multilib]' is disabled in /etc/pacman.conf. Enable it if you need 32-bit Vulkan libraries.${NC}"
        fi
    elif command -v apt &>/dev/null; then
        sudo apt update && sudo apt install -y curl unzip python3 tar vulkan-tools wine64
    elif command -v dnf &>/dev/null; then
        sudo dnf install -y curl unzip python3 tar vulkan-tools wine
    else
        echo -e "${RED}[ERROR] Package manager not recognized.${NC}"
        print_manual_driver_guide
        return 1
    fi
    return 0
}

print_manual_driver_guide() {
    echo -e "\n${YELLOW}Manual Verification & Installation Guide:${NC}"
    echo "1. Check GPU hardware:   lspci -k | grep -A 3 -E '(VGA|3D)'"
    echo "2. Check Vulkan support: vulkaninfo --summary"
    echo "3. Distro packages:"
    echo "   - Arch / EndeavourOS / CachyOS:"
    echo "     * NVIDIA: sudo pacman -S nvidia-utils lib32-nvidia-utils vulkan-icd-loader lib32-vulkan-icd-loader wine umu-launcher curl unzip python tar"
    echo "     * AMD:    sudo pacman -S mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon vulkan-icd-loader lib32-vulkan-icd-loader wine umu-launcher curl unzip python tar"
    echo "     * Intel:  sudo pacman -S mesa lib32-mesa vulkan-intel lib32-vulkan-intel vulkan-icd-loader lib32-vulkan-icd-loader wine umu-launcher curl unzip python tar"
    echo "   - Debian / Ubuntu / Mint:"
    echo "     * sudo dpkg --add-architecture i386 && sudo apt update && sudo apt install -y mesa-vulkan-drivers libvulkan1 vulkan-tools wine64 curl unzip python3 tar"
    echo "   - Fedora:"
    echo "     * sudo dnf install -y mesa-vulkan-drivers vulkan-loader vulkan-tools wine curl unzip python3 tar"
}

is_valid_proton_dir() {
    local dir="$1"
    if [[ -n "$dir" && -d "$dir" && -f "$dir/proton" ]]; then
        return 0
    fi
    return 1
}

is_ge_proton_dir() {
    local dir="$1"
    is_valid_proton_dir "$dir" || return 1
    local bname="" ver_content=""
    bname="$(basename "$dir")"
    if [[ "${bname,,}" == *"ge-proton"* ]]; then
        return 0
    fi
    if [[ -f "$dir/version" ]]; then
        ver_content="$(tr -d '\r\n' < "$dir/version" 2>/dev/null || true)"
        if [[ "${ver_content,,}" == *"ge-proton"* ]]; then
            return 0
        fi
    fi
    return 1
}

proton_kind_label() {
    local dir="$1"
    if ! is_valid_proton_dir "$dir"; then
        printf '%s' "Invalid / Missing"
    elif is_ge_proton_dir "$dir"; then
        printf '%s' "GE-Proton (Recommended)"
    else
        printf '%s' "Alternative Proton (Experimental)"
    fi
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
    os.path.expanduser("~/.steam/root/steamapps/common"),
    os.path.expanduser("~/.local/share/Steam/steamapps/common"),
    os.path.expanduser("~/.var/app/com.valvesoftware.Steam/data/Steam/steamapps/common"),
]

for base in search_bases:
    if not os.path.isdir(base):
        continue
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

find_all_proton_builds() {
    local search_paths=(
        "$HOME/.steam/root/compatibilitytools.d"
        "$HOME/.steam/steam/compatibilitytools.d"
        "$HOME/.local/share/Steam/compatibilitytools.d"
        "$HOME/.var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d"
        "$HOME/.local/share/lutris/runners/proton"
        "/usr/share/steam/compatibilitytools.d"
        "$HOME/.steam/root/steamapps/common"
        "$HOME/.local/share/Steam/steamapps/common"
        "$HOME/.var/app/com.valvesoftware.Steam/data/Steam/steamapps/common"
    )
    local found_raw=()
    local sp="" dir=""
    for sp in "${search_paths[@]}"; do
        [[ -d "$sp" ]] || continue
        while IFS= read -r dir; do
            is_valid_proton_dir "$dir" && found_raw+=("$dir")
        done < <(find -L "$sp" -maxdepth 1 -mindepth 1 -type d -iname "*proton*" 2>/dev/null || true)
    done

    [[ ${#found_raw[@]} -eq 0 ]] && return 0

    python3 - "${found_raw[@]}" <<'PYEOF'
import os, re, sys

def is_ge(path):
    name = os.path.basename(path).lower()
    if "ge-proton" in name:
        return True
    vfile = os.path.join(path, "version")
    if os.path.isfile(vfile):
        try:
            with open(vfile, "r", encoding="utf-8", errors="ignore") as f:
                if "ge-proton" in f.read().lower():
                    return True
        except OSError:
            pass
    return False

def sort_key(path):
    name = os.path.basename(path)
    cleaned = re.sub(r'-(x86_64|aarch64|arm64)$', '', name, flags=re.IGNORECASE)
    nums = [int(x) for x in re.findall(r'\d+', cleaned)]
    # GE-Proton builds first, newest last within group (actually newest first here)
    return (0 if is_ge(path) else 1, [-n for n in nums], name.lower())

seen = {}
for p in sys.argv[1:]:
    real = os.path.realpath(p)
    if real not in seen or len(p) < len(seen[real]):
        seen[real] = p

for p in sorted(seen.values(), key=sort_key):
    print(p)
PYEOF
}

fetch_latest_ge_proton_info() {
    local api_url="https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases?per_page=10"
    local json_resp=""
    json_resp="$(curl -fsSL --connect-timeout 15 -H "Accept: application/vnd.github+json" "$api_url" 2>/dev/null || true)"

    if [[ -n "$json_resp" ]]; then
        local parsed=""
        parsed="$(printf '%s' "$json_resp" | python3 -c '
import json, platform, sys

try:
    data = json.load(sys.stdin)
    releases = [data] if isinstance(data, dict) else data
    arch = platform.machine().lower()
    arch_suffix = "-aarch64.tar.gz" if arch in ("aarch64", "arm64") else "-x86_64.tar.gz"

    for rel in releases:
        if not isinstance(rel, dict):
            continue
        if rel.get("draft") or rel.get("prerelease"):
            continue
        tag = str(rel.get("tag_name", "")).strip()
        title = str(rel.get("name", "")).strip().lower()
        tag_l = tag.lower()
        if "bugged" in title or "do not use" in title or "bugged" in tag_l:
            continue
        assets = rel.get("assets", [])
        tar_url, tar_name = "", ""
        for a in assets:
            name = str(a.get("name", ""))
            url = str(a.get("browser_download_url", ""))
            if name.endswith(arch_suffix) and not name.endswith(".sha512sum"):
                tar_url, tar_name = url, name
                break
        if not tar_url:
            for a in assets:
                name = str(a.get("name", ""))
                url = str(a.get("browser_download_url", ""))
                if name.endswith(".tar.gz") and not name.endswith(".sha512sum"):
                    tar_url, tar_name = url, name
                    break
        if tag and tar_url and tar_name:
            print(f"{tag}|{tar_name}|{tar_url}")
            sys.exit(0)
except Exception:
    pass
sys.exit(1)
' || true)"
        if [[ -n "$parsed" ]]; then
            printf '%s\n' "$parsed"
            return 0
        fi
    fi

    # Fallback via redirect if GitHub API is rate-limited
    local effective_url="" tag="" arch="" tar_name="" tar_url=""
    effective_url="$(curl -fsSLI --connect-timeout 15 -o /dev/null -w '%{url_effective}' "https://github.com/GloriousEggroll/proton-ge-custom/releases/latest" 2>/dev/null || true)"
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
}

version_is_older() {
    python3 - "$1" "$2" <<'PYEOF'
import re, sys

def parse_ver(s):
    s = re.sub(r'-(x86_64|aarch64|arm64)$', '', s, flags=re.IGNORECASE)
    nums = [int(x) for x in re.findall(r'\d+', s)]
    return nums if nums else [0]

cur, lat = parse_ver(sys.argv[1]), parse_ver(sys.argv[2])
length = max(len(cur), len(lat))
cur += [0] * (length - len(cur))
lat += [0] * (length - len(lat))
sys.exit(0 if cur < lat else 1)
PYEOF
}

install_ge_proton_release() {
    local target_dir="${1:-$COMPAT_TOOLS_DIR}"
    local release_info=""
    echo -e "${YELLOW}Fetching latest stable GE-Proton release info from GitHub...${NC}"
    release_info="$(fetch_latest_ge_proton_info || true)"
    if [[ -z "$release_info" ]]; then
        echo -e "${RED}[ERROR] Could not fetch latest GE-Proton release metadata from GitHub.${NC}"
        return 1
    fi

    local rel_tag="" tar_name="" tar_url=""
    IFS='|' read -r rel_tag tar_name tar_url <<< "$release_info"
    local tar_stem="${tar_name%.tar.gz}"
    mkdir -p "$target_dir"

    local candidate=""
    for candidate in "$target_dir/$tar_stem" "$target_dir/$rel_tag"; do
        if is_ge_proton_dir "$candidate"; then
            PROTON_DIR="$(shortest_proton_path "$candidate")"
            echo -e "${GREEN}[OK] $rel_tag is already installed at: $PROTON_DIR${NC}"
            return 0
        fi
    done

    local dl_dir="$CACHE_DIR/ge-proton-dl"
    mkdir -p "$dl_dir"
    local archive_path="$dl_dir/$tar_name"

    echo -e "${YELLOW}Downloading $rel_tag ($tar_name)...${NC}"
    if ! curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 --progress-bar "$tar_url" -o "${archive_path}.part"; then
        echo -e "${RED}[ERROR] Failed to download $tar_name.${NC}"
        rm -f "${archive_path}.part"
        return 1
    fi
    mv "${archive_path}.part" "$archive_path"

    echo -e "${YELLOW}Extracting $tar_name into $target_dir ...${NC}"
    if ! tar -xzf "$archive_path" -C "$target_dir"; then
        echo -e "${RED}[ERROR] Failed to extract $tar_name.${NC}"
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
        installed_path="$(find -L "$target_dir" -maxdepth 1 -mindepth 1 -type d -iname "*${rel_tag}*" 2>/dev/null | sort -V | tail -n 1 || true)"
    fi

    if ! is_ge_proton_dir "$installed_path"; then
        echo -e "${RED}[ERROR] Extracted GE-Proton folder could not be located in $target_dir.${NC}"
        return 1
    fi

    PROTON_DIR="$(shortest_proton_path "$installed_path")"
    echo -e "${GREEN}[OK] Installed GE-Proton release: $PROTON_DIR${NC}"
    return 0
}

detect_umu_bin() {
    local umu_cand=""
    for umu_cand in \
        "$(command -v umu-run 2>/dev/null || true)" \
        "$HOME/.local/bin/umu-run" \
        "$HOME/.local/share/lutris/runtime/umu/umu-run" \
        "$HOME/.local/share/faugus-launcher/umu-run" \
        "/usr/bin/umu-run"
    do
        if [[ -n "$umu_cand" && -f "$umu_cand" && -x "$umu_cand" ]]; then
            UMU_BIN="$umu_cand"
            return 0
        fi
    done
    return 1
}

configure_umu_interactive() {
    if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then
        echo -e "${GREEN}[OK] umu-run detected: $UMU_BIN${NC}"
        return 0
    fi
    if detect_umu_bin; then
        echo -e "${GREEN}[OK] umu-run detected: $UMU_BIN${NC}"
        return 0
    fi

    echo -e "${YELLOW}[WARNING] 'umu-run' (umu-launcher) was not found in standard paths.${NC}"
    if command -v pacman &>/dev/null && pacman -Si umu-launcher &>/dev/null 2>&1; then
        if prompt_yn_default_yes "Install 'umu-launcher' via pacman now (recommended)?"; then
            sudo pacman -S --needed umu-launcher || true
            if detect_umu_bin; then
                echo -e "${GREEN}[OK] umu-run installed: $UMU_BIN${NC}"
                return 0
            fi
        fi
    fi

    echo -e "${DIM}Note: Without umu-run, Proton falls back to bare Wine (skips Steam Linux Runtime).${NC}"
    local raw_umu="" cleaned=""
    while true; do
        if ! read -re -p "Enter path to 'umu-run' (or press [Enter] for Wine fallback): " raw_umu; then
            echo ""
            UMU_BIN=""
            return 0
        fi
        cleaned="$(clean_path "$raw_umu")"
        if [[ -z "$cleaned" ]]; then
            UMU_BIN=""
            return 0
        elif [[ -f "$cleaned" && -x "$cleaned" ]]; then
            UMU_BIN="$cleaned"
            echo -e "${GREEN}[OK] Using umu-run: $UMU_BIN${NC}"
            return 0
        else
            echo -e "${RED}[ERROR] '$cleaned' is not an executable file.${NC}"
        fi
    done
}

select_proton_interactive() {
    local builds=()
    mapfile -t builds < <(find_all_proton_builds)

    echo -e "\n${CYAN}--- Proton Build Selection ---${NC}"
    echo -e "${DIM}GE-Proton is recommended. Alternative builds (e.g. proton-cachyos-slr, Steam Proton) are allowed.${NC}"

    if [[ ${#builds[@]} -gt 0 ]]; then
        echo ""
        local i=0 label=""
        for i in "${!builds[@]}"; do
            label="$(proton_kind_label "${builds[$i]}")"
            printf "  [%d] %s  (%s)\n" "$((i + 1))" "${builds[$i]}" "$label"
        done
        echo "  [D] Download & install latest stable GE-Proton"
        echo "  [M] Enter / drag & drop a custom Proton folder path"
        echo "  [C] Cancel (keep current)"
        echo ""

        local sel=""
        while true; do
            if ! read -r -p "Choose Proton build [default 1]: " sel; then
                echo ""
                return 1
            fi
            sel="${sel:-1}"
            if [[ "$sel" =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= ${#builds[@]} )); then
                local chosen=""
                chosen="$(shortest_proton_path "${builds[$((sel - 1))]}")"
                PROTON_DIR="$chosen"
                if ! is_ge_proton_dir "$PROTON_DIR"; then
                    echo -e "${YELLOW}[INFO] Selected non-GE Proton build: $PROTON_DIR${NC}"
                    echo -e "${DIM}       Standalone WebView2 installer works on many builds; if rendering issues occur, try GE-Proton or BO4_WV2_WIN7=1.${NC}"
                else
                    local latest_info="" latest_tag="" found_base=""
                    found_base="$(basename "$PROTON_DIR")"
                    latest_info="$(fetch_latest_ge_proton_info || true)"
                    [[ -n "$latest_info" ]] && IFS='|' read -r latest_tag _ _ <<< "$latest_info"
                    if [[ -n "$latest_tag" ]] && version_is_older "$found_base" "$latest_tag"; then
                        echo -e "${YELLOW}[INFO] Newer stable GE-Proton ($latest_tag) is available compared to '$found_base'.${NC}"
                        if prompt_yn_default_no "Download and switch to $latest_tag now?"; then
                            install_ge_proton_release "$COMPAT_TOOLS_DIR" || true
                        fi
                    fi
                fi
                echo -e "${GREEN}[OK] Proton set to: $PROTON_DIR${NC}"
                return 0
            elif [[ "${sel,,}" == "d" ]]; then
                if install_ge_proton_release "$COMPAT_TOOLS_DIR"; then
                    return 0
                fi
                return 1
            elif [[ "${sel,,}" == "m" ]]; then
                prompt_manual_proton_path && return 0
                return 1
            elif [[ "${sel,,}" == "c" ]]; then
                return 1
            else
                echo -e "${YELLOW}Invalid selection. Enter a number (1-${#builds[@]}), D, M, or C.${NC}"
            fi
        done
    else
        echo -e "${YELLOW}[INFO] No local Proton builds were found.${NC}"
        if prompt_yn_default_yes "Download and install the latest stable GE-Proton release now?"; then
            if install_ge_proton_release "$COMPAT_TOOLS_DIR"; then
                return 0
            fi
        fi
        prompt_manual_proton_path && return 0
        return 1
    fi
}

prompt_manual_proton_path() {
    local raw="" cleaned=""
    while true; do
        if ! read -re -p "Drag & drop a Proton folder (must contain 'proton', empty to cancel): " raw; then
            echo ""
            return 1
        fi
        cleaned="$(clean_path "$raw")"
        if [[ -z "$cleaned" ]]; then
            return 1
        fi
        if is_valid_proton_dir "$cleaned"; then
            PROTON_DIR="$(shortest_proton_path "$cleaned")"
            if ! is_ge_proton_dir "$PROTON_DIR"; then
                echo -e "${YELLOW}[INFO] Non-GE Proton build accepted: $PROTON_DIR${NC}"
            fi
            return 0
        fi
        echo -e "${RED}[ERROR] '$cleaned' is not a valid Proton directory (file 'proton' not found).${NC}"
    done
}

# ==============================================================================
# Wine / Proton Prefix Helpers & Safety Guards
# ==============================================================================

resolve_proton_bin() {
    local bin_name="$1"
    if [[ -n "$PROTON_DIR" && -x "$PROTON_DIR/files/bin/$bin_name" ]]; then
        printf '%s' "$PROTON_DIR/files/bin/$bin_name"
    elif [[ -n "$PROTON_DIR" && -x "$PROTON_DIR/dist/bin/$bin_name" ]]; then
        printf '%s' "$PROTON_DIR/dist/bin/$bin_name"
    fi
}

run_in_prefix() {
    local env_args=(
        "WINEPREFIX=$PREFIX_DIR"
        "PROTONPATH=$PROTON_DIR"
        "GAMEID=${GAMEID:-umu-default}"
        "STORE=${STORE:-none}"
    )
    if [[ "${BO4_NO_NTSYNC:-0}" == "1" ]]; then
        env_args+=("PROTON_NO_NTSYNC=1")
    fi

    if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then
        env "${env_args[@]}" "$UMU_BIN" "$@"
    else
        local wine_bin=""
        wine_bin="$(resolve_proton_bin wine || true)"
        if [[ -z "$wine_bin" ]]; then
            echo -e "${RED}[ERROR] Neither umu-run nor Proton wine binary found under '$PROTON_DIR'.${NC}" >&2
            return 1
        fi
        update_wine_root
        WINEPREFIX="$WINE_ROOT" "$wine_bin" "$@"
    fi
}

flush_wineserver() {
    update_wine_root
    local ws_bin=""
    ws_bin="$(resolve_proton_bin wineserver || true)"
    if [[ -n "$ws_bin" && -d "$WINE_ROOT" ]]; then
        timeout 15 env WINEPREFIX="$WINE_ROOT" "$ws_bin" -w >/dev/null 2>&1 || true
    fi
}

kill_prefix_processes() {
    update_wine_root
    local ws_bin=""
    ws_bin="$(resolve_proton_bin wineserver || true)"
    if [[ -n "$ws_bin" && -d "$WINE_ROOT" ]]; then
        env WINEPREFIX="$WINE_ROOT" "$ws_bin" -k >/dev/null 2>&1 || true
        sleep 1
    fi
}

prefix_is_safe_to_delete() {
    local pfx="$1"
    local game="$2"
    [[ -n "$pfx" ]] || return 1

    local pfx_real="" home_real="" game_real=""
    pfx_real="$(realpath -m "$pfx")"
    home_real="$(realpath -m "$HOME")"
    if [[ -n "$game" ]]; then
        game_real="$(realpath -m "$game")"
    fi

    [[ -n "$pfx_real" ]] || return 1
    [[ "$pfx_real" != "/" ]] || return 1
    [[ "$pfx_real" != "$home_real" ]] || return 1
    if [[ -n "$game_real" ]]; then
        [[ "$pfx_real" != "$game_real" ]] || return 1
        [[ "$pfx_real" != "$game_real/"* ]] || return 1
        [[ "$game_real" != "$pfx_real/"* ]] || return 1
    fi
    [[ ! -f "$pfx/BlackOps4.exe" && ! -f "$pfx_real/BlackOps4.exe" ]] || return 1
    return 0
}

prompt_game_dir() {
    local raw="" cleaned=""
    echo ""
    while true; do
        if ! read -re -p "Drag & drop your 'Call of Duty Black Ops 4' folder: " raw; then
            echo ""
            return 1
        fi
        cleaned="$(clean_path "$raw")"
        if [[ -n "$cleaned" && -d "$cleaned" && -f "$cleaned/BlackOps4.exe" ]]; then
            GAME_DIR="$cleaned"
            echo -e "${GREEN}[OK] BlackOps4.exe verified in: $GAME_DIR${NC}"
            detect_install_type
            return 0
        fi
        echo -e "${RED}[ERROR] 'BlackOps4.exe' was not found in '$cleaned'.${NC}"
    done
}

detect_install_type() {
    local found_extras=() f=""
    for f in "${CONFLICT_FILES[@]}"; do
        if [[ -n "$GAME_DIR" && -f "$GAME_DIR/$f" ]]; then
            found_extras+=("$f")
        fi
    done
    if [[ ${#found_extras[@]} -gt 0 ]]; then
        INSTALL_TYPE="modified_release"
        echo -e "${YELLOW}[INFO] Legacy/conflicting client files detected (will be backed up): ${found_extras[*]}${NC}"
    else
        INSTALL_TYPE="clean_or_bnet_copy"
        echo -e "${GREEN}[INFO] Clean base installation detected.${NC}"
    fi
}

prompt_prefix_dir() {
    local raw="" cleaned="" pfx_real="" game_real=""
    game_real="$(realpath -m "$GAME_DIR")"
    echo ""
    if prompt_yn_default_yes "Do you already have a Wine/Proton prefix folder for this game?"; then
        while true; do
            if ! read -re -p "Drag & drop your existing prefix folder: " raw; then
                echo ""
                return 1
            fi
            cleaned="$(clean_path "$raw")"
            if [[ -z "$cleaned" || ! -d "$cleaned" ]]; then
                echo -e "${RED}[ERROR] Directory '$cleaned' does not exist.${NC}"
                continue
            fi
            pfx_real="$(realpath -m "$cleaned")"
            if [[ "$pfx_real" == "$game_real" || "$pfx_real" == "$game_real/"* || "$game_real" == "$pfx_real/"* || -f "$cleaned/BlackOps4.exe" ]]; then
                echo -e "${RED}[ERROR] Prefix folder cannot be (or overlap with) your game folder!${NC}"
                continue
            fi
            PREFIX_DIR="$cleaned"
            update_wine_root
            echo -e "${GREEN}[OK] Prefix set: $PREFIX_DIR${NC}"
            return 0
        done
    else
        echo -e "${YELLOW}Enter/drag a new folder path, or press [Enter] for default:${NC}"
        echo -e "Default: ${BLUE}$DEFAULT_PREFIX${NC}"
        while true; do
            if ! read -re -p "Target path for new prefix: " raw; then
                echo ""
                return 1
            fi
            cleaned="$(clean_path "$raw")"
            [[ -n "$cleaned" ]] || cleaned="$DEFAULT_PREFIX"
            pfx_real="$(realpath -m "$cleaned")"
            if [[ "$pfx_real" == "$game_real" || "$pfx_real" == "$game_real/"* || "$game_real" == "$pfx_real/"* || -f "$cleaned/BlackOps4.exe" ]]; then
                echo -e "${RED}[ERROR] Prefix folder cannot be (or overlap with) your game folder!${NC}"
                continue
            fi
            mkdir -p "$cleaned"
            PREFIX_DIR="$cleaned"
            update_wine_root
            echo -e "${GREEN}[OK] Created prefix directory: $PREFIX_DIR${NC}"
            return 0
        done
    fi
}

# ==============================================================================
# Installer Download Integrity & WebView2 Verification / Recovery
# ==============================================================================

is_valid_pe_installer() {
    local file="$1"
    local min_bytes="$2"
    python3 - "$file" "$min_bytes" <<'PYEOF'
import os, sys

path, min_bytes = sys.argv[1], int(sys.argv[2])
if not os.path.isfile(path) or os.path.getsize(path) < min_bytes:
    sys.exit(1)
with open(path, "rb") as f:
    sys.exit(0 if f.read(2) == b"MZ" else 1)
PYEOF
}

download_pe_if_missing() {
    local url="$1"
    local dest="$2"
    local min_bytes="$3"
    if is_valid_pe_installer "$dest" "$min_bytes"; then
        return 0
    fi
    rm -f "$dest" "${dest}.part"
    if ! curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 --progress-bar "$url" -o "${dest}.part"; then
        rm -f "${dest}.part"
        echo -e "${RED}[ERROR] Download failed: $url${NC}" >&2
        return 1
    fi
    if ! is_valid_pe_installer "${dest}.part" "$min_bytes"; then
        rm -f "${dest}.part"
        echo -e "${RED}[ERROR] Downloaded file from '$url' is incomplete or not a valid Windows executable (PE/MZ).${NC}" >&2
        return 1
    fi
    mv "${dest}.part" "$dest"
    return 0
}

prepare_webview2_standalone() {
    local dest="$1"
    local local_override="$SCRIPT_DIR/$WV2_FILENAME"

    if [[ -f "$local_override" ]] && is_valid_pe_installer "$local_override" "$WV2_MIN_BYTES"; then
        echo -e "  ${GREEN}[OK] Using local WebView2 Standalone installer: $local_override${NC}"
        cp -f "$local_override" "$dest"
        return 0
    fi

    if is_valid_pe_installer "$dest" "$WV2_MIN_BYTES"; then
        echo -e "  ${GREEN}[OK] Using cached WebView2 Standalone installer: $dest${NC}"
        return 0
    fi

    echo ""
    echo -e "  ${YELLOW}Microsoft Edge WebView2 Runtime (Evergreen Standalone x64) is required.${NC}"
    echo "  It will be downloaded directly from Microsoft's official link."
    echo "  By continuing, you acknowledge Microsoft's license terms:"
    echo -e "  ${BLUE}${WV2_PAGE_URL}${NC}"
    echo -e "  ${DIM}(Or place ${WV2_FILENAME} manually in ${CACHE_DIR})${NC}"

    if ! prompt_yn_default_yes "  Download Microsoft Edge WebView2 Runtime now?"; then
        echo -e "${RED}[ABORTED] Download declined. Place '${WV2_FILENAME}' at '$dest' and retry.${NC}"
        return 1
    fi

    download_pe_if_missing "$WV2_URL" "$dest" "$WV2_MIN_BYTES"
}

webview2_app_exe() {
    local root="$1"
    local app_dir="$root/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application"
    [[ -d "$app_dir" ]] || return 1
    find "$app_dir" -mindepth 2 -maxdepth 2 -iname "msedgewebview2.exe" -print -quit 2>/dev/null || return 1
}

get_webview2_reg_version() {
    local root="$1"
    [[ -n "$root" && -d "$root" ]] || return 1
    python3 - "$root" <<'PYEOF'
import os, re, sys

root = sys.argv[1]
guid = "{f3017226-fe2a-4295-8bdf-00c3a9a7e4c5}"
targets = {
    f"software\\wow6432node\\microsoft\\edgeupdate\\clients\\{guid}",
    f"software\\microsoft\\edgeupdate\\clients\\{guid}",
}

for reg_name in ("system.reg", "user.reg"):
    reg_path = os.path.join(root, reg_name)
    if not os.path.isfile(reg_path):
        continue
    in_section = False
    try:
        with open(reg_path, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                stripped = line.strip()
                if stripped.startswith("["):
                    m = re.match(r"^\[([^\]]+)\]", stripped)
                    if m:
                        key = m.group(1).replace("\\\\", "\\").lower()
                        in_section = key in targets
                    else:
                        in_section = False
                    continue
                if in_section and stripped.lower().startswith('"pv"='):
                    val = stripped.split("=", 1)[1].strip().strip('"')
                    if val and val != "0.0.0.0":
                        print(val, end="")
                        sys.exit(0)
    except OSError:
        pass
sys.exit(1)
PYEOF
}

webview2_is_verified() {
    local root="$1"
    local exe_path="" reg_ver=""
    exe_path="$(webview2_app_exe "$root" || true)"
    [[ -n "$exe_path" ]] || return 1
    reg_ver="$(get_webview2_reg_version "$root" || true)"
    [[ -n "$reg_ver" ]] || return 1
    return 0
}

repair_webview2_from_edgecore() {
    local root="$1"
    local edgecore_dir="$root/drive_c/Program Files (x86)/Microsoft/EdgeCore"
    [[ -d "$edgecore_dir" ]] || return 1

    local core_exe=""
    core_exe="$(find "$edgecore_dir" -mindepth 2 -maxdepth 2 -iname "msedgewebview2.exe" 2>/dev/null | sort -V | tail -n 1 || true)"
    [[ -n "$core_exe" ]] || return 1

    local core_ver_dir="" ver="" app_base="" target_dir=""
    core_ver_dir="$(dirname "$core_exe")"
    ver="$(basename "$core_ver_dir")"
    app_base="$root/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application"
    target_dir="$app_base/$ver"

    echo -e "  ${YELLOW}[INFO] Found unpacked WebView2 $ver in EdgeCore — completing registration...${NC}"
    mkdir -p "$target_dir"
    cp -a "$core_ver_dir/." "$target_dir/"

    local guid="{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
    local reg_loc='C:\Program Files (x86)\Microsoft\EdgeWebView\Application'
    local reg_key=""
    for reg_key in \
        "HKLM\\SOFTWARE\\WOW6432Node\\Microsoft\\EdgeUpdate\\Clients\\$guid" \
        "HKLM\\SOFTWARE\\Microsoft\\EdgeUpdate\\Clients\\$guid"
    do
        run_in_prefix reg add "$reg_key" /v pv /t REG_SZ /d "$ver" /f >>"$RUNTIME_LOG" 2>&1 || true
        run_in_prefix reg add "$reg_key" /v name /t REG_SZ /d "Microsoft Edge WebView2 Runtime" /f >>"$RUNTIME_LOG" 2>&1 || true
        run_in_prefix reg add "$reg_key" /v location /t REG_SZ /d "$reg_loc" /f >>"$RUNTIME_LOG" 2>&1 || true
    done
    flush_wineserver
    webview2_is_verified "$root"
}

dump_webview2_diagnostics() {
    local root="$1"
    local diag_out=""
    diag_out="$(
        {
            echo "=== WebView2 Diagnostics ($(date '+%Y-%m-%d %H:%M:%S')) ==="
            echo "-- EdgeCore:"
            ls -la "$root/drive_c/Program Files (x86)/Microsoft/EdgeCore" 2>&1 || true
            echo "-- EdgeWebView/Application:"
            ls -la "$root/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application" 2>&1 || true
            local log_list=() f=""
            if [[ -f "$root/drive_c/ProgramData/Microsoft/EdgeUpdate/Log/MicrosoftEdgeUpdate.log" ]]; then
                log_list+=("$root/drive_c/ProgramData/Microsoft/EdgeUpdate/Log/MicrosoftEdgeUpdate.log")
            fi
            if [[ -f "$root/drive_c/windows/temp/msedge_installer.log" ]]; then
                log_list+=("$root/drive_c/windows/temp/msedge_installer.log")
            fi
            if [[ -d "$root/drive_c/users" ]]; then
                while IFS= read -r f; do
                    log_list+=("$f")
                done < <(find "$root/drive_c/users" -maxdepth 4 -iname "msedge_installer.log" 2>/dev/null || true)
            fi
            for f in "${log_list[@]}"; do
                echo "-- tail -n 25 $f:"
                tail -n 25 "$f" 2>&1 || true
            done
        }
    )"
    printf '%s\n' "$diag_out" >> "$RUNTIME_LOG"
    echo -e "${DIM}${diag_out}${NC}" | tail -n 35 || true
}

# ==============================================================================
# Shield Launcher Staging, Legacy Backup, Runtimes & Patching
# ==============================================================================

install_launcher_from_dir() {
    local dir="$1"
    if [[ -f "$dir/Launch Project BO4.exe" ]]; then
        echo -e "${GREEN}[OK] 'Launch Project BO4.exe' found in: $dir${NC}"
        if [[ "$(realpath -m "$dir")" != "$(realpath -m "$GAME_DIR")" ]]; then
            echo "Copying Shield Launcher files into the game directory..."
            copy_dir_no_clobber "$dir" "$GAME_DIR"
        fi
        return 0
    fi
    return 1
}

install_launcher_from_zip() {
    local zip_path="$1"
    local tmp_extract=""
    tmp_extract="$(mktemp -d "${CACHE_DIR}/launcher_extract.XXXXXX")"
    if ! unzip -o "$zip_path" -d "$tmp_extract" >/dev/null; then
        rm -rf "$tmp_extract"
        return 1
    fi
    local found_exe=""
    found_exe="$(find "$tmp_extract" -name "Launch Project BO4.exe" -print -quit 2>/dev/null || true)"
    if [[ -z "$found_exe" ]]; then
        rm -rf "$tmp_extract"
        return 1
    fi
    copy_dir_no_clobber "$(dirname "$found_exe")" "$GAME_DIR"
    rm -rf "$tmp_extract"
    return 0
}

fetch_shield_launcher_zip_url() {
    local endpoints=(
        "https://api.github.com/repos/NotNierPea/shield-launcher/releases/tags/Release"
        "https://api.github.com/repos/NotNierPea/shield-launcher/releases/latest"
        "https://api.github.com/repos/NotNierPea/shield-launcher/releases"
    )
    local api_url="" json_resp="" url=""
    for api_url in "${endpoints[@]}"; do
        json_resp="$(curl -fsSL --connect-timeout 15 -H "Accept: application/vnd.github+json" "$api_url" 2>/dev/null || true)"
        [[ -n "$json_resp" ]] || continue
        url="$(printf '%s' "$json_resp" | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
    releases = [data] if isinstance(data, dict) else data
    for rel in releases:
        for a in rel.get("assets", []):
            name = str(a.get("name", ""))
            if name.lower().endswith(".zip") and "launcher" in name.lower():
                print(a["browser_download_url"])
                sys.exit(0)
    for rel in releases:
        for a in rel.get("assets", []):
            if str(a.get("name", "")).lower().endswith(".zip"):
                print(a["browser_download_url"])
                sys.exit(0)
except Exception:
    pass
' 2>/dev/null || true)"
        if [[ -n "$url" ]]; then
            printf '%s' "$url"
            return 0
        fi
    done
    return 1
}

ensure_shield_launcher() {
    echo ""
    if [[ -f "$GAME_DIR/Launch Project BO4.exe" ]]; then
        echo -e "${GREEN}[OK] Shield Launcher already present in game directory.${NC}"
        return 0
    fi

    if prompt_yn_default_yes "Have you already downloaded the Project BO4 Shield Launcher?"; then
        local raw="" cleaned=""
        while true; do
            if ! read -re -p "Drag & drop extracted launcher folder or .zip file: " raw; then
                echo ""
                return 1
            fi
            cleaned="$(clean_path "$raw")"
            if [[ -f "$cleaned" && "${cleaned,,}" == *.zip ]]; then
                if install_launcher_from_zip "$cleaned"; then
                    echo -e "${GREEN}[OK] Shield Launcher extracted into '$GAME_DIR'.${NC}"
                    return 0
                fi
                echo -e "${RED}[ERROR] 'Launch Project BO4.exe' not found inside '$cleaned'.${NC}"
            elif [[ -d "$cleaned" ]] && install_launcher_from_dir "$cleaned"; then
                return 0
            else
                echo -e "${RED}[ERROR] 'Launch Project BO4.exe' not found in '$cleaned'.${NC}"
            fi
        done
    else
        echo -e "${YELLOW}Fetching latest Shield Launcher release from NotNierPea/shield-launcher...${NC}"
        local tmp_zip="$CACHE_DIR/project_bo4_launcher.zip"
        local dl_url=""
        rm -f "$tmp_zip"
        dl_url="$(fetch_shield_launcher_zip_url || true)"

        if [[ -n "$dl_url" ]]; then
            echo -e "${GREEN}[OK] Found release asset: $dl_url${NC}"
            if curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 --progress-bar "$dl_url" -o "$tmp_zip" && install_launcher_from_zip "$tmp_zip"; then
                rm -f "$tmp_zip"
                echo -e "${GREEN}[OK] Shield Launcher installed into '$GAME_DIR'.${NC}"
                return 0
            fi
            rm -f "$tmp_zip"
        fi

        echo -e "${RED}[WARNING] Automatic GitHub download failed (network error or rate limit).${NC}"
        echo -e "${YELLOW}Provide a direct .zip URL OR drag & drop local .zip / extracted folder:${NC}"
        local raw_manual="" manual=""
        while true; do
            if ! read -re -p "Enter .zip URL or local folder/.zip path: " raw_manual; then
                echo ""
                return 1
            fi
            manual="$(clean_path "$raw_manual")"
            if [[ "$manual" =~ ^https?:// ]]; then
                if curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 --progress-bar "$manual" -o "$tmp_zip" && install_launcher_from_zip "$tmp_zip"; then
                    rm -f "$tmp_zip"
                    echo -e "${GREEN}[OK] Shield Launcher downloaded and installed.${NC}"
                    return 0
                fi
                rm -f "$tmp_zip"
                echo -e "${RED}[ERROR] Could not download or extract a valid launcher from that URL.${NC}"
            elif [[ -f "$manual" && "${manual,,}" == *.zip ]]; then
                if install_launcher_from_zip "$manual"; then
                    echo -e "${GREEN}[OK] Shield Launcher extracted into '$GAME_DIR'.${NC}"
                    return 0
                fi
                echo -e "${RED}[ERROR] 'Launch Project BO4.exe' not found inside that .zip file.${NC}"
            elif [[ -d "$manual" ]] && install_launcher_from_dir "$manual"; then
                return 0
            else
                echo -e "${RED}[ERROR] Invalid path or URL.${NC}"
            fi
        done
    fi
}

backup_and_verify_game_files() {
    local backup_dir="$GAME_DIR/old_data_backup"
    mkdir -p "$backup_dir"

    if [[ ! -f "$GAME_DIR/REV.Runtime.dll" && -f "$backup_dir/REV.Runtime.dll" ]]; then
        echo -e "  ${YELLOW}[WARNING] Restoring 'REV.Runtime.dll' from old_data_backup to game directory...${NC}"
        mv "$backup_dir/REV.Runtime.dll" "$GAME_DIR/REV.Runtime.dll"
        echo -e "  -> ${GREEN}[OK] Restored: $GAME_DIR/REV.Runtime.dll${NC}"
    elif [[ ! -f "$GAME_DIR/REV.Runtime.dll" ]]; then
        echo -e "  ${RED}[WARNING] 'REV.Runtime.dll' is missing from '$GAME_DIR'! The game needs it to run.${NC}"
    fi

    local file=""
    for file in "${CONFLICT_FILES[@]}"; do
        if [[ -f "$GAME_DIR/$file" ]]; then
            mv -f "$GAME_DIR/$file" "$backup_dir/"
            echo "  -> Moved conflicting legacy file to old_data_backup: $file"
        fi
    done
}

extract_patched_exe() {
    local strict_warn="${1:-1}"
    local backup_dir="$GAME_DIR/old_data_backup"
    local exe_zip="$GAME_DIR/project-bo4/launcher/exe.zip"
    mkdir -p "$backup_dir"

    if [[ -f "$exe_zip" ]]; then
        if [[ -f "$GAME_DIR/BlackOps4.exe" && ! -f "$backup_dir/BlackOps4.exe" ]]; then
            cp -f "$GAME_DIR/BlackOps4.exe" "$backup_dir/BlackOps4.exe"
        fi
        unzip -o "$exe_zip" -d "$GAME_DIR/" >/dev/null
        echo -e "  ${GREEN}[OK] Patched BlackOps4.exe extracted from exe.zip.${NC}"
        return 0
    fi

    if [[ "$strict_warn" == "1" ]]; then
        echo -e "  ${YELLOW}[WARNING] $exe_zip not found yet! Let Shield Launcher download finish and click VERIFY FILES.${NC}"
    else
        echo -e "  ${DIM}[INFO] $exe_zip not found yet (normal if launcher content hasn't been downloaded yet).${NC}"
    fi
    return 0
}

apply_battlenet_registry() {
    echo "  -> Setting Battle.net platform registry keys for Shield Client..."
    if ! run_in_prefix reg add "HKLM\\SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\Battle.net\\Capabilities" /v "ApplicationName" /t REG_SZ /d "Battle.net" /f >>"$RUNTIME_LOG" 2>&1; then
        echo -e "  ${RED}[ERROR] Failed to write Battle.net HKLM registry key. Check log: $RUNTIME_LOG${NC}"
        return 1
    fi
    if ! run_in_prefix reg add "HKCU\\Software\\Blizzard Entertainment\\Battle.net\\Launch Options\\VIPR" /v "CONNECTION_STRING" /t REG_SZ /d "eu.actual.battle.net" /f >>"$RUNTIME_LOG" 2>&1; then
        echo -e "  ${RED}[ERROR] Failed to write Battle.net HKCU registry key. Check log: $RUNTIME_LOG${NC}"
        return 1
    fi
    flush_wineserver
    return 0
}

install_or_repair_runtimes() {
    local force_wv2="${1:-0}"
    update_wine_root
    local wv2_exe="$CACHE_DIR/$WV2_FILENAME"
    local vcrun_exe="$CACHE_DIR/$VCRUN_FILENAME"

    # 1. WebView2 Evergreen Standalone x64
    if [[ "$force_wv2" != "1" ]] && webview2_is_verified "$WINE_ROOT"; then
        local cur_ver=""
        cur_ver="$(get_webview2_reg_version "$WINE_ROOT" || true)"
        echo -e "  ${GREEN}[OK] Microsoft Edge WebView2 Runtime already verified ($cur_ver) — skipping.${NC}"
    else
        prepare_webview2_standalone "$wv2_exe" || return 1

        if [[ "${BO4_WV2_WIN7:-0}" == "1" ]]; then
            echo "  -> Applying per-app 'win7' compat for msedgewebview2.exe (BO4_WV2_WIN7=1)..."
            run_in_prefix reg add "HKCU\\Software\\Wine\\AppDefaults\\msedgewebview2.exe" /v Version /t REG_SZ /d win7 /f >>"$RUNTIME_LOG" 2>&1 || true
            flush_wineserver
        fi

        echo -e "  ${YELLOW}Installing Microsoft Edge WebView2 Runtime (Standalone x64, usually 30-90s)...${NC}"
        local wv2_rc=0
        run_with_timer "Installing WebView2 Runtime (Standalone)" run_in_prefix "$wv2_exe" /silent /install || wv2_rc=$?
        flush_wineserver

        if ! webview2_is_verified "$WINE_ROOT"; then
            repair_webview2_from_edgecore "$WINE_ROOT" || true
        fi

        if ! webview2_is_verified "$WINE_ROOT"; then
            echo -e "\n${RED}[ERROR] Microsoft Edge WebView2 Runtime was NOT installed (installer exited with code $wv2_rc)!${NC}"
            echo -e "${YELLOW}Diagnostic summary (full log: $RUNTIME_LOG):${NC}"
            dump_webview2_diagnostics "$WINE_ROOT"
            echo -e "${YELLOW}Troubleshooting hints:${NC}"
            echo "  - Retry with NTSync disabled:   BO4_NO_NTSYNC=1 ./Setup.sh"
            echo "  - Per-app Win7 WebView2 mode:   BO4_WV2_WIN7=1 ./Setup.sh"
            echo "  - Try another Proton build via Menu [4] (GE-Proton recommended)."
            echo "  - Manual installer drop-in:     $CACHE_DIR/$WV2_FILENAME"
            return 1
        fi

        local wv2_ver=""
        wv2_ver="$(get_webview2_reg_version "$WINE_ROOT" || true)"
        echo -e "  ${GREEN}[OK] Microsoft Edge WebView2 Runtime verified ($wv2_ver, installer rc=$wv2_rc).${NC}"
    fi

    # 2. Visual C++ 2015-2022 Redistributable (x64)
    download_pe_if_missing "$VCRUN_URL" "$vcrun_exe" "$VCRUN_MIN_BYTES" || return 1
    local vc_rc=0
    run_with_timer "Installing Visual C++ 2015-2022 (x64)" run_in_prefix "$vcrun_exe" /install /quiet /norestart || vc_rc=$?
    flush_wineserver
    if [[ "$vc_rc" -ne 0 && "$vc_rc" -ne 1638 && "$vc_rc" -ne 3010 ]]; then
        echo -e "${RED}[ERROR] Visual C++ 2015-2022 installation failed (exit code $vc_rc). Log: $RUNTIME_LOG${NC}"
        return 1
    fi
    return 0
}

# ==============================================================================
# Launcher Script, Desktop Entry & INFO.md Generator
# ==============================================================================

generate_launcher_and_info() {
    if [[ -z "$GAME_DIR" || ! -d "$GAME_DIR" ]]; then
        echo -e "${RED}[ERROR] Valid game directory is not configured.${NC}"
        return 1
    fi
    if [[ -z "$PREFIX_DIR" || -z "$PROTON_DIR" ]]; then
        echo -e "${RED}[ERROR] Prefix and Proton directory must be configured first.${NC}"
        return 1
    fi

    update_wine_root
    local launcher_script="$GAME_DIR/start-bo4.sh"
    local desktop_local="$GAME_DIR/Project-BO4.desktop"
    local apps_dir="$HOME/.local/share/applications"
    local desktop_apps="$apps_dir/Project-BO4.desktop"
    local info_file="$GAME_DIR/INFO.md"
    local icon_path="$GAME_DIR/project-bo4/launcher/images/launcher.png"
    [[ -f "$icon_path" ]] || icon_path="applications-games"

    python3 - "$launcher_script" "$GAME_DIR" "$PREFIX_DIR" "$PROTON_DIR" "$UMU_BIN" <<'PYEOF'
import sys
from pathlib import Path

launcher_path, game_dir, prefix_dir, proton_dir, umu_bin = sys.argv[1:6]

def dq(val: str) -> str:
    return val.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`")

lines = [
    "#!/usr/bin/env bash",
    "# Project BO4 Launcher for Linux (generated by Setup.sh v2.0.0)",
    "set -euo pipefail",
    "",
    f'GAME_DIR="{dq(game_dir)}"',
    'cd "$GAME_DIR" || exit 1',
    "",
    "# ==============================================================================",
    "# CONFIGURATION (Edit these paths to change Proton or Wine prefix)",
    "# ==============================================================================",
    f'export WINEPREFIX="{dq(prefix_dir)}"',
    f'export PROTONPATH="{dq(proton_dir)}"',
    'export GAMEID="${GAMEID:-umu-default}"',
    'export STORE="${STORE:-none}"',
    'export WINEDLLOVERRIDES="xinput9_1_0=n,b"',
    "",
    f'UMU_BIN="{dq(umu_bin)}"',
    "# ==============================================================================",
    "",
    'if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then',
    '    exec "$UMU_BIN" "./Launch Project BO4.exe" "$@"',
    'elif [[ -x "$PROTONPATH/files/bin/wine" ]]; then',
    '    WINE_ROOT="$WINEPREFIX"',
    '    [[ -d "$WINEPREFIX/pfx" ]] && WINE_ROOT="$WINEPREFIX/pfx"',
    '    export WINEPREFIX="$WINE_ROOT"',
    '    exec "$PROTONPATH/files/bin/wine" "./Launch Project BO4.exe" "$@"',
    'elif [[ -x "$PROTONPATH/dist/bin/wine" ]]; then',
    '    WINE_ROOT="$WINEPREFIX"',
    '    [[ -d "$WINEPREFIX/pfx" ]] && WINE_ROOT="$WINEPREFIX/pfx"',
    '    export WINEPREFIX="$WINE_ROOT"',
    '    exec "$PROTONPATH/dist/bin/wine" "./Launch Project BO4.exe" "$@"',
    'else',
    '    echo "[ERROR] Neither umu-run nor a valid Proton Wine binary under \'$PROTONPATH\' was found." >&2',
    '    exit 1',
    'fi',
]

Path(launcher_path).write_text("\n".join(lines) + "\n", encoding="utf-8")
PYEOF
    chmod +x "$launcher_script"

    mkdir -p "$apps_dir"
    local exec_escaped=""
    exec_escaped="$(python3 - "$launcher_script" <<'PYEOF'
import sys
s = sys.argv[1].replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`").replace("%", "%%")
print(f'"{s}"')
PYEOF
    )"

    cat <<EOF > "$desktop_local"
[Desktop Entry]
Type=Application
Name=Call of Duty: Black Ops 4 (Project BO4)
Comment=Launch Project BO4 Shield Client via Proton
Exec=$exec_escaped
Path=$GAME_DIR
Icon=$icon_path
Terminal=false
Categories=Game;ActionGame;
StartupNotify=true
EOF
    chmod +x "$desktop_local"
    cp -f "$desktop_local" "$desktop_apps"
    chmod +x "$desktop_apps"

    command -v update-desktop-database &>/dev/null && update-desktop-database "$apps_dir" >/dev/null 2>&1 || true
    if command -v kbuildsycoca6 &>/dev/null; then
        kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    elif command -v kbuildsycoca5 &>/dev/null; then
        kbuildsycoca5 --noincremental >/dev/null 2>&1 || true
    fi

    cat <<EOF > "$info_file"
# Project BO4 (Shield Client) - Linux Launcher & Integration Guide

Generated by **Project BO4 Linux Manager v${VERSION}**.

## Configured Paths & Shortcuts
- **Manager Script:** \`$SCRIPT_DIR/Setup.sh\`
- **Game Directory:** \`$GAME_DIR\`
- **Launcher Script:** \`$launcher_script\`
- **Desktop Entry (Game Folder):** \`$desktop_local\`
- **Desktop Entry (App Menu):** \`$desktop_apps\`
- **Icon Path:** \`$icon_path\`
- **Wine / Proton Prefix:** \`$PREFIX_DIR\`
- **Proton Build:** \`$PROTON_DIR\`

---

## 1. Launching the Game
Launch from your application menu, double-click \`Project-BO4.desktop\` / \`start-bo4.sh\`, or run:
\`\`\`bash
"$launcher_script"
\`\`\`
Inside the Shield Launcher, click **PLAY CLIENT** to start the game.

> **Startup Notice:** Launching the game or clicking **PLAY CLIENT** can take around **30 seconds** while Steam Runtime, Proton, and the Shield Client initialize. This is normal.

---

## 2. Managing, Repairing & Updating Proton
Run \`$SCRIPT_DIR/Setup.sh\` anytime to open the manager UI:
- Repair runtimes (WebView2 Standalone / VC++ 2022) & Battle.net registry keys
- Switch or update Proton (GE-Proton recommended; alternative builds supported)
- Re-install the prefix cleanly without touching game files
- View diagnostics & WebView2 installer logs

To change Proton manually inside \`$launcher_script\`, edit \`export PROTONPATH="..."\`:
- **GE-Proton (Recommended):** \`export PROTONPATH="$HOME/.local/share/Steam/compatibilitytools.d/GE-Proton11-20"\`
- **Proton-CachyOS (SLR):** \`export PROTONPATH="/usr/share/steam/compatibilitytools.d/proton-cachyos-slr"\`
- **Steam Proton Experimental:** \`export PROTONPATH="$HOME/.steam/root/steamapps/common/Proton - Experimental"\`

---

## 3. Integrating into Game Launchers (Lutris, Heroic, Bottles)

> **Important:** The Shield Client requires \`WINEDLLOVERRIDES="xinput9_1_0=n,b"\`. Add \`start-bo4.sh\` as a native Linux executable so external launchers do not overwrite this override.

### A) Lutris (Recommended via Linux Runner)
1. Click **+** -> **Add locally installed game**.
2. **Game info:** Name \`Call of Duty: Black Ops 4 (Project BO4)\`, Runner \`Linux (runs native games)\`.
3. **Game options:** Executable \`$launcher_script\`, Working directory \`$GAME_DIR\`.
4. Save and launch.

### B) Heroic Games Launcher
1. **Library** -> **Add Game**, platform **Linux**.
2. Executable: \`$launcher_script\`.

### C) Bottles
1. Add shortcut to \`$GAME_DIR/Launch Project BO4.exe\`.
2. **Settings -> DLL Overrides:** \`xinput9_1_0\` = \`Native, then Builtin (n,b)\`.
3. Ensure \`vcredist2022\` and \`webview2\` are installed if using a different bottle.

---

## 4. Troubleshooting & Optional Flags
- **Black/Blank Shield Launcher Window:** Run \`BO4_WV2_WIN7=1 "$SCRIPT_DIR/Setup.sh" --repair\` to apply per-app \`win7\` compatibility ONLY for \`msedgewebview2.exe\`, or switch to latest GE-Proton via Menu \`[4]\`.
- **Installer Issues with NTSync:** Run \`BO4_NO_NTSYNC=1 "$SCRIPT_DIR/Setup.sh" --repair\`.
- **Required DLL (\`REV.Runtime.dll\`):** Must stay inside \`$GAME_DIR\`.
- **Black Screen / Alt+Tab Freeze (Wayland / NVIDIA):** Switch Display Mode in-game to **Fullscreen (Borderless)**.
- **Enable Proton Debug Log:**
  \`\`\`bash
  PROTON_LOG=1 "$launcher_script"
  \`\`\`
- **Force-Close Hanging Prefix:**
  \`\`\`bash
  WINEPREFIX="$WINE_ROOT" "$PROTON_DIR/files/bin/wineserver" -k
  \`\`\`
- **Legacy File Backup:** Conflicting legacy files were safely moved to \`$GAME_DIR/old_data_backup\`.
EOF

    echo -e "\n${GREEN}[OK] Launcher & docs generated:${NC}"
    echo -e "  - Launcher : ${BLUE}$launcher_script${NC}"
    echo -e "  - App Menu : ${BLUE}$desktop_apps${NC}"
    echo -e "  - Guide    : ${BLUE}$info_file${NC}"
    echo -e "${DIM}  Note: Launching the game / clicking PLAY CLIENT can take ~30s. This is normal.${NC}"
    return 0
}

# ==============================================================================
# Manager Actions
# ==============================================================================

run_full_install_pipeline() {
    reset_runtime_log

    echo -e "\n${CYAN}=== [1/4] Backing up conflicting legacy files & verifying Shield Launcher ===${NC}"
    backup_and_verify_game_files
    ensure_shield_launcher || return 1

    echo -e "\n${CYAN}=== [2/4] Initializing prefix & installing runtimes ===${NC}"
    mkdir -p "$PREFIX_DIR"
    update_wine_root

    if ! run_with_timer "Initializing Wine/Proton prefix" run_in_prefix wineboot -u; then
        echo -e "${RED}[ERROR] Prefix initialization (wineboot -u) failed! Log: $RUNTIME_LOG${NC}"
        return 1
    fi
    update_wine_root
    flush_wineserver

    apply_battlenet_registry || return 1
    install_or_repair_runtimes 0 || return 1

    echo -e "\n${CYAN}=== [3/4] Shield Launcher initial content download & Verify Files ===${NC}"
    echo -e "${RED}================================================================${NC}"
    echo -e "${RED} CRITICAL INSTRUCTIONS - READ BEFORE CONTINUING:                ${NC}"
    echo -e "${RED} 1. Wait inside the launcher until the download completes.      ${NC}"
    echo -e "${RED} 2. Click 'VERIFY FILES' in the launcher and wait until done.   ${NC}"
    echo -e "${RED} 3. DO NOT CLICK PLAY YET! Close the launcher ONLY AFTER both   ${NC}"
    echo -e "${RED}    download and Verify Files have completed.                   ${NC}"
    echo -e "${RED}================================================================${NC}"
    read -r -p "Press [Enter] to start the Shield Launcher..." _ || true

    local orig_pwd="$PWD"
    cd "$GAME_DIR"
    local launcher_rc=0
    WINEDLLOVERRIDES="xinput9_1_0=n,b" run_in_prefix "./Launch Project BO4.exe" || launcher_rc=$?
    cd "$orig_pwd"
    if [[ "$launcher_rc" -ne 0 ]]; then
        echo -e "${YELLOW}[INFO] Shield Launcher closed with non-zero status ($launcher_rc). Continuing setup...${NC}"
    fi

    echo -e "\n${CYAN}=== [4/4] Patching BlackOps4.exe & generating launcher/INFO.md ===${NC}"
    extract_patched_exe 1
    generate_launcher_and_info || return 1

    echo -e "\n${GREEN}================================================================${NC}"
    echo -e "${GREEN}   PROJECT BO4 v${VERSION} SETUP COMPLETED SUCCESSFULLY!        ${NC}"
    echo -e "${GREEN}================================================================${NC}"
    return 0
}

action_install() {
    echo -e "\n${BLUE}=== Install / Fresh Setup ===${NC}"
    if ! check_and_install_prereqs; then
        return 1
    fi

    if [[ -n "$GAME_DIR" && -d "$GAME_DIR" && -f "$GAME_DIR/BlackOps4.exe" && -n "$PREFIX_DIR" && -n "$PROTON_DIR" ]] && is_valid_proton_dir "$PROTON_DIR"; then
        echo -e "\nExisting configuration found:"
        echo "  Game   : $GAME_DIR"
        echo "  Prefix : $PREFIX_DIR"
        echo "  Proton : $PROTON_DIR ($(proton_kind_label "$PROTON_DIR"))"
        echo "  umu    : ${UMU_BIN:-<wine fallback>}"
        if ! prompt_yn_default_yes "Use these configured paths?"; then
            prompt_game_dir || return 1
            prompt_prefix_dir || return 1
            configure_umu_interactive || return 1
            select_proton_interactive || return 1
        fi
    else
        echo ""
        if ! prompt_yn_default_yes "Is Call of Duty: Black Ops 4 already installed?"; then
            echo -e "${RED}Please install Call of Duty: Black Ops 4 first, then run ./Setup.sh again.${NC}"
            return 1
        fi
        prompt_game_dir || return 1
        prompt_prefix_dir || return 1
        configure_umu_interactive || return 1
        select_proton_interactive || return 1
    fi

    save_config
    run_full_install_pipeline
}

action_repair() {
    echo -e "\n${BLUE}=== Repair Prefix, Runtimes & Game Files ===${NC}"
    if [[ -z "$GAME_DIR" || ! -d "$GAME_DIR" || ! -f "$GAME_DIR/BlackOps4.exe" ]]; then
        echo -e "${YELLOW}[INFO] Game directory is not configured yet.${NC}"
        prompt_game_dir || return 1
    fi
    if [[ -z "$PREFIX_DIR" ]]; then
        echo -e "${YELLOW}[INFO] Prefix directory is not configured yet.${NC}"
        prompt_prefix_dir || return 1
    fi
    if [[ -z "$UMU_BIN" || ! -x "$UMU_BIN" ]]; then
        detect_umu_bin || true
    fi
    if ! is_valid_proton_dir "$PROTON_DIR"; then
        echo -e "${YELLOW}[INFO] Valid Proton build is not configured.${NC}"
        select_proton_interactive || return 1
    fi
    PROTON_DIR="$(shortest_proton_path "$PROTON_DIR")"
    save_config
    reset_runtime_log

    echo -e "\n${YELLOW}[1/4] Stopping any running Wine/Proton processes in prefix...${NC}"
    kill_prefix_processes
    echo "  -> Done."

    echo -e "\n${YELLOW}[2/4] Checking core prefix integrity...${NC}"
    update_wine_root
    local prefix_broken=0
    local broken_reason=""

    if [[ ! -d "$PREFIX_DIR" ]]; then
        prefix_broken=1
        broken_reason="Prefix directory '$PREFIX_DIR' does not exist."
    elif [[ ! -f "$WINE_ROOT/system.reg" || ! -f "$WINE_ROOT/user.reg" || ! -d "$WINE_ROOT/drive_c/windows/system32" ]]; then
        prefix_broken=1
        broken_reason="Core Wine registry or system32 files are missing in '$WINE_ROOT'."
    elif [[ ! -s "$WINE_ROOT/system.reg" || ! -s "$WINE_ROOT/user.reg" ]]; then
        prefix_broken=1
        broken_reason="Wine registry hives (system.reg / user.reg) are empty."
    elif ! run_with_timer "Testing wineboot -u" run_in_prefix wineboot -u; then
        prefix_broken=1
        broken_reason="wineboot -u failed inside the existing prefix."
    elif ! run_in_prefix reg query "HKCU\\Software\\Wine" >>"$RUNTIME_LOG" 2>&1; then
        prefix_broken=1
        broken_reason="Registry query failed (hive unreadable)."
    fi

    if [[ "$prefix_broken" -eq 1 ]]; then
        echo -e "\n${RED}[ERROR] Prefix cannot be repaired in-place: $broken_reason${NC}"
        echo -e "${DIM}Log: $RUNTIME_LOG${NC}"
        if prompt_yn_default_no "Switch to Re-Install (wipe broken prefix & rebuild; game files stay safe)?"; then
            action_reinstall
            return $?
        fi
        return 1
    fi
    update_wine_root
    echo -e "${GREEN}[OK] Core prefix structure is healthy.${NC}"

    echo -e "\n${YELLOW}[3/4] Restoring Battle.net keys, WebView2 Standalone & VC++ 2022...${NC}"
    apply_battlenet_registry || return 1
    install_or_repair_runtimes 0 || return 1

    echo -e "\n${YELLOW}[4/4] Verifying game files, exe.zip, launcher & INFO.md...${NC}"
    backup_and_verify_game_files
    extract_patched_exe 0
    generate_launcher_and_info || return 1

    echo -e "\n${GREEN}================================================================${NC}"
    echo -e "${GREEN}   PREFIX & SETUP REPAIR COMPLETED SUCCESSFULLY!                ${NC}"
    echo -e "${GREEN}================================================================${NC}"
    return 0
}

action_reinstall() {
    echo -e "\n${RED}=== Re-Install (Wipe Prefix & Rebuild) ===${NC}"
    echo "This removes ONLY your Wine/Proton prefix and rebuilds it cleanly."
    echo "Your game installation files will NOT be touched."

    if [[ -z "$GAME_DIR" || ! -d "$GAME_DIR" || ! -f "$GAME_DIR/BlackOps4.exe" ]]; then
        prompt_game_dir || return 1
    fi
    if [[ -z "$PREFIX_DIR" ]]; then
        prompt_prefix_dir || return 1
    fi
    if [[ -z "$UMU_BIN" || ! -x "$UMU_BIN" ]]; then
        configure_umu_interactive || return 1
    fi
    if ! is_valid_proton_dir "$PROTON_DIR"; then
        select_proton_interactive || return 1
    fi
    PROTON_DIR="$(shortest_proton_path "$PROTON_DIR")"

    if ! prefix_is_safe_to_delete "$PREFIX_DIR" "$GAME_DIR"; then
        echo -e "${RED}[ABORTED] Refusing to delete '$PREFIX_DIR' (unsafe path or overlaps game/home/root).${NC}"
        return 1
    fi

    echo ""
    echo -e "  Target prefix to ${RED}DELETE${NC}: ${BOLD}$PREFIX_DIR${NC}"
    echo -e "  Game directory (safe)  : $GAME_DIR"
    echo -e "  Proton build           : $PROTON_DIR ($(proton_kind_label "$PROTON_DIR"))"
    echo ""

    if ! prompt_yn_default_no "Are you sure you want to permanently delete this prefix and rebuild?"; then
        echo -e "${YELLOW}Cancelled. No files were deleted.${NC}"
        return 0
    fi

    kill_prefix_processes
    if [[ -d "$PREFIX_DIR" ]]; then
        echo -e "${YELLOW}Removing prefix: $PREFIX_DIR ...${NC}"
        rm -rf "$PREFIX_DIR"
    fi
    mkdir -p "$PREFIX_DIR"
    update_wine_root
    save_config

    run_full_install_pipeline
}

action_change_proton() {
    echo -e "\n${BLUE}=== Change / Update Proton Build ===${NC}"
    if select_proton_interactive; then
        save_config
        if [[ -n "$GAME_DIR" && -d "$GAME_DIR" && -n "$PREFIX_DIR" ]]; then
            if prompt_yn_default_yes "Regenerate start-bo4.sh, .desktop entry, and INFO.md with new Proton path?"; then
                generate_launcher_and_info || true
            fi
        fi
    fi
}

action_edit_paths() {
    echo -e "\n${BLUE}=== Configure / Edit Paths ===${NC}"
    if [[ -z "$GAME_DIR" ]] || prompt_yn_default_no "Change Game Directory (current: ${GAME_DIR:-<none>})?"; then
        prompt_game_dir || return 1
    fi
    if [[ -z "$PREFIX_DIR" ]] || prompt_yn_default_no "Change Prefix Directory (current: ${PREFIX_DIR:-<none>})?"; then
        prompt_prefix_dir || return 1
    fi
    if prompt_yn_default_no "Reconfigure umu-run path (current: ${UMU_BIN:-<wine fallback>})?"; then
        UMU_BIN=""
        configure_umu_interactive || return 1
    fi
    if [[ -z "$PROTON_DIR" ]] || prompt_yn_default_no "Change Proton build (current: ${PROTON_DIR:-<none>})?"; then
        select_proton_interactive || return 1
    fi
    save_config
    echo -e "${GREEN}[OK] Configuration saved to $CONFIG_FILE${NC}"
}

action_diagnostics() {
    update_wine_root
    echo -e "\n${BLUE}================================================================${NC}"
    echo -e "${BOLD}  Project BO4 v${VERSION} - Diagnostics & Log Summary${NC}"
    echo -e "${BLUE}================================================================${NC}"
    echo "  Config File    : $CONFIG_FILE ($( [[ -f "$CONFIG_FILE" ]] && echo "exists" || echo "missing" ))"
    echo "  Cache / Logs   : $CACHE_DIR"
    echo "  Runtime Log    : $RUNTIME_LOG"
    echo "  Game Dir       : ${GAME_DIR:-<not set>}"
    if [[ -n "$GAME_DIR" ]]; then
        echo "    - BlackOps4.exe          : $( [[ -f "$GAME_DIR/BlackOps4.exe" ]] && echo "OK" || echo "MISSING" )"
        echo "    - REV.Runtime.dll        : $( [[ -f "$GAME_DIR/REV.Runtime.dll" ]] && echo "OK" || echo "MISSING" )"
        echo "    - Launch Project BO4.exe : $( [[ -f "$GAME_DIR/Launch Project BO4.exe" ]] && echo "OK" || echo "MISSING" )"
        echo "    - exe.zip                : $( [[ -f "$GAME_DIR/project-bo4/launcher/exe.zip" ]] && echo "OK" || echo "not downloaded yet" )"
        echo "    - start-bo4.sh           : $( [[ -x "$GAME_DIR/start-bo4.sh" ]] && echo "OK" || echo "MISSING" )"
    fi
    echo "  Prefix Dir     : ${PREFIX_DIR:-<not set>}"
    echo "  Wine Root      : ${WINE_ROOT:-<not set>}"
    if [[ -n "$WINE_ROOT" && -d "$WINE_ROOT" ]]; then
        local wv2_exe="" wv2_reg=""
        wv2_exe="$(webview2_app_exe "$WINE_ROOT" || true)"
        wv2_reg="$(get_webview2_reg_version "$WINE_ROOT" || true)"
        echo "    - system.reg / user.reg  : $( [[ -s "$WINE_ROOT/system.reg" && -s "$WINE_ROOT/user.reg" ]] && echo "OK" || echo "MISSING/EMPTY" )"
        echo "    - WebView2 exe           : ${wv2_exe:-MISSING}"
        echo "    - WebView2 registry pv   : ${wv2_reg:-MISSING}"
        echo "    - EdgeCore contents      :"
        ls -1 "$WINE_ROOT/drive_c/Program Files (x86)/Microsoft/EdgeCore" 2>/dev/null | sed 's/^/        /' || echo "        <none>"
    fi
    echo "  Proton         : ${PROTON_DIR:-<not set>} ($(proton_kind_label "$PROTON_DIR"))"
    echo "  umu-run        : ${UMU_BIN:-<wine fallback>}"
    echo "  Cached WV2     : $( [[ -f "$CACHE_DIR/$WV2_FILENAME" ]] && echo "present ($(du -h "$CACHE_DIR/$WV2_FILENAME" | cut -f1))" || echo "not cached" )"
    echo "  Local WV2 Ovrd : $( [[ -f "$SCRIPT_DIR/$WV2_FILENAME" ]] && echo "present" || echo "none" )"
    if command -v vulkaninfo &>/dev/null; then
        echo ""
        echo "  Vulkan Summary:"
        vulkaninfo --summary 2>/dev/null | grep -E "GPU|deviceName|apiVersion|driverName" | head -n 12 | sed 's/^/    /' || echo "    <unavailable>"
    fi
    if [[ -f "$RUNTIME_LOG" ]]; then
        echo ""
        echo "  Last 15 lines of $RUNTIME_LOG:"
        tail -n 15 "$RUNTIME_LOG" | sed 's/^/    /'
    fi
    if [[ -n "$WINE_ROOT" && -f "$WINE_ROOT/drive_c/ProgramData/Microsoft/EdgeUpdate/Log/MicrosoftEdgeUpdate.log" ]]; then
        echo ""
        echo "  Last 15 lines of MicrosoftEdgeUpdate.log:"
        tail -n 15 "$WINE_ROOT/drive_c/ProgramData/Microsoft/EdgeUpdate/Log/MicrosoftEdgeUpdate.log" | sed 's/^/    /'
    fi
    echo -e "${BLUE}================================================================${NC}"
}

# ==============================================================================
# ASCII Manager UI
# ==============================================================================

print_banner_and_status() {
    update_wine_root
    local game_status="${RED}Not configured${NC}"
    if [[ -n "$GAME_DIR" && -f "$GAME_DIR/BlackOps4.exe" ]]; then
        local dll_tag="REV.Runtime.dll:OK"
        [[ -f "$GAME_DIR/REV.Runtime.dll" ]] || dll_tag="REV.Runtime.dll:MISSING"
        game_status="${GREEN}${GAME_DIR}${NC} ${DIM}(${dll_tag})${NC}"
    elif [[ -n "$GAME_DIR" ]]; then
        game_status="${YELLOW}${GAME_DIR}${NC} ${RED}(BlackOps4.exe missing)${NC}"
    fi

    local pfx_status="${RED}Not configured${NC}"
    if [[ -n "$PREFIX_DIR" && -d "$WINE_ROOT" ]]; then
        if webview2_is_verified "$WINE_ROOT"; then
            local wv2_v=""
            wv2_v="$(get_webview2_reg_version "$WINE_ROOT" || true)"
            pfx_status="${GREEN}${PREFIX_DIR}${NC} ${DIM}(WebView2: ${wv2_v})${NC}"
        else
            pfx_status="${YELLOW}${PREFIX_DIR}${NC} ${RED}(WebView2: MISSING)${NC}"
        fi
    elif [[ -n "$PREFIX_DIR" ]]; then
        pfx_status="${YELLOW}${PREFIX_DIR}${NC} ${DIM}(not initialized yet)${NC}"
    fi

    local proton_status="${RED}Not configured${NC}"
    if is_valid_proton_dir "$PROTON_DIR"; then
        if is_ge_proton_dir "$PROTON_DIR"; then
            proton_status="${GREEN}${PROTON_DIR}${NC} ${DIM}(GE-Proton)${NC}"
        else
            proton_status="${YELLOW}${PROTON_DIR}${NC} ${DIM}(Alt Proton)${NC}"
        fi
    elif [[ -n "$PROTON_DIR" ]]; then
        proton_status="${RED}${PROTON_DIR} (invalid)${NC}"
    fi

    local umu_status="${YELLOW}Wine fallback${NC}"
    if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then
        umu_status="${GREEN}${UMU_BIN}${NC}"
    fi

    echo -e "${CYAN}"
    cat <<'ASCII'
  ____            _           _     ____   ___  _  _
 |  _ \ _ __ ___ (_) ___  ___| |_  | __ ) / _ \| || |
 | |_) | '__/ _ \| |/ _ \/ __| __| |  _ \| | | | || |_
 |  __/| | | (_) | |  __/ (__| |_  | |_) | |_| |__   _|
 |_|   |_|  \___// |\___|\___|\__| |____/ \___/   |_|
               |__/     Linux Setup & Prefix Manager
ASCII
    echo -e "${NC}${BLUE}================================================================${NC}"
    echo -e "  ${BOLD}Version${NC}  : v${VERSION}"
    echo -e "  ${BOLD}Game${NC}     : ${game_status}"
    echo -e "  ${BOLD}Prefix${NC}   : ${pfx_status}"
    echo -e "  ${BOLD}Proton${NC}   : ${proton_status}"
    echo -e "  ${BOLD}umu-run${NC}  : ${umu_status}"
    if [[ "${BO4_WV2_WIN7:-0}" == "1" || "${BO4_NO_NTSYNC:-0}" == "1" ]]; then
        echo -e "  ${BOLD}Flags${NC}    : ${YELLOW}BO4_WV2_WIN7=${BO4_WV2_WIN7:-0} BO4_NO_NTSYNC=${BO4_NO_NTSYNC:-0}${NC}"
    fi
    echo -e "${BLUE}================================================================${NC}"
    echo ""
    echo -e "  ${GREEN}[1]${NC} Install / Fresh Setup        ${DIM}(Prereqs, runtimes, verify, patch)${NC}"
    echo -e "  ${YELLOW}[2]${NC} Repair Prefix & Runtimes     ${DIM}(Battle.net keys, WebView2, VC++, files)${NC}"
    echo -e "  ${RED}[3]${NC} Re-Install (Wipe Prefix)     ${DIM}(Deletes prefix only & rebuilds cleanly)${NC}"
    echo -e "  ${CYAN}[4]${NC} Change / Update Proton       ${DIM}(GE-Proton recommended, others allowed)${NC}"
    echo -e "  ${BLUE}[5]${NC} Regenerate Launcher & INFO   ${DIM}(start-bo4.sh, .desktop, INFO.md)${NC}"
    echo -e "  ${BLUE}[6]${NC} Diagnostics & Logs           ${DIM}(Checks WebView2, Registry, Vulkan, logs)${NC}"
    echo -e "  ${DIM}[7]${NC} Configure / Edit Paths       ${DIM}(Game, Prefix, umu-run, Proton)${NC}"
    echo -e "  ${DIM}[0]${NC} Exit"
    echo ""
    echo -e "${BLUE}----------------------------------------------------------------${NC}"
}

print_help() {
    cat <<EOF
Project BO4 Linux Setup & Prefix Manager v${VERSION}

Usage: ./Setup.sh [OPTION]
  (no option)     Open interactive ASCII manager menu
  --install       Run full Install / Fresh Setup
  --repair        Repair existing prefix, runtimes, and game files
  --reinstall     Wipe prefix (after confirmation) and rebuild cleanly
  --proton        Select or update Proton build
  --finish        Regenerate start-bo4.sh, .desktop entry, and INFO.md
  --diagnostics   Print system, prefix, WebView2, and log diagnostics
  -v, --version   Show version
  -h, --help      Show this help

Optional environment variables:
  BO4_WV2_WIN7=1  Apply per-app 'win7' compat ONLY for msedgewebview2.exe
  BO4_NO_NTSYNC=1 Disable NTSync during runtime/setup commands
EOF
}

main_menu() {
    while true; do
        clear_screen
        print_banner_and_status
        local choice=""
        if ! read -r -p "  Select an option [0-7]: " choice; then
            echo ""
            exit 0
        fi
        case "$choice" in
            1)
                action_install || echo -e "\n${RED}[FAILED] Install step ended with an error. Check option [6] Diagnostics.${NC}"
                pause_prompt
                ;;
            2)
                action_repair || echo -e "\n${RED}[FAILED] Repair ended with an error. Check option [6] Diagnostics.${NC}"
                pause_prompt
                ;;
            3)
                action_reinstall || echo -e "\n${RED}[FAILED] Re-Install ended with an error. Check option [6] Diagnostics.${NC}"
                pause_prompt
                ;;
            4)
                action_change_proton || true
                pause_prompt
                ;;
            5)
                generate_launcher_and_info || true
                pause_prompt
                ;;
            6)
                action_diagnostics || true
                pause_prompt
                ;;
            7)
                action_edit_paths || true
                pause_prompt
                ;;
            0|q|Q|exit)
                echo -e "${DIM}Exiting Project BO4 Manager. Have fun!${NC}"
                exit 0
                ;;
            *)
                echo -e "${YELLOW}Invalid option '$choice'. Please enter a number from 0 to 7.${NC}"
                sleep 1
                ;;
        esac
    done
}

# ==============================================================================
# Entry Point
# ==============================================================================

load_config
if [[ -z "$UMU_BIN" ]]; then
    detect_umu_bin || true
fi

case "${1:-}" in
    "")
        main_menu
        ;;
    --install)
        action_install
        ;;
    --repair)
        action_repair
        ;;
    --reinstall)
        action_reinstall
        ;;
    --proton)
        action_change_proton
        ;;
    --finish)
        generate_launcher_and_info
        ;;
    --diagnostics)
        action_diagnostics
        ;;
    -v|--version)
        echo "Project BO4 Linux Setup & Prefix Manager v${VERSION}"
        ;;
    -h|--help)
        print_help
        ;;
    *)
        echo -e "${RED}[ERROR] Unknown option: $1${NC}" >&2
        print_help >&2
        exit 1
        ;;
esac