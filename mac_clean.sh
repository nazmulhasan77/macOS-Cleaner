#!/usr/bin/env zsh
# mac_clean.sh — Safe macOS disk storage auditor & junk/cache cleaner
# Usage: ./mac_clean.sh [--audit | --clean | --deep] [--dry-run] [--yes] [--include-sudo]

set -u
setopt NULL_GLOB
setopt PIPE_FAIL

# --- Colors & Formatting ---
if [[ -t 1 ]]; then
  C_RESET=$'\e[0m'
  C_BOLD=$'\e[1m'
  C_DIM=$'\e[2m'
  C_RED=$'\e[31m'
  C_GREEN=$'\e[32m'
  C_YELLOW=$'\e[33m'
  C_BLUE=$'\e[34m'
  C_CYAN=$'\e[36m'
else
  C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""; C_CYAN=""
fi

# --- Global Flags ---
MODE="audit"
DRY_RUN=0
ASSUME_YES=0
INCLUDE_SUDO=0
TOTAL_RECLAIMED_KB=0

usage() {
  cat <<'EOF'
mac_clean.sh — macOS Storage Breakdown & Safe Cleanup Tool

Usage:
  ./mac_clean.sh [MODE] [OPTIONS]

Modes (pick one; default is --audit):
  --audit          Full read-only disk storage breakdown (no deletions)
  --clean          Clean Tier 1 safe caches, logs & unavailable simulators
  --deep           Run Tier 1 + interactive prompts for Tier 2 large items

Options:
  --dry-run        Preview what would be cleaned and sizes without deleting
  -y, --yes        Skip confirmation prompts for Tier 1 (never auto-deletes Tier 2)
  --include-sudo   Also clean system-level caches under /Library (prompts for sudo)
  -h, --help       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --audit)        MODE="audit" ;;
    --clean)        MODE="clean" ;;
    --deep)         MODE="deep" ;;
    --dry-run)      DRY_RUN=1 ;;
    -y|--yes)       ASSUME_YES=1 ;;
    --include-sudo) INCLUDE_SUDO=1 ;;
    -h|--help)      usage; exit 0 ;;
    *)
      echo "${C_RED}Unknown option: $1${C_RESET}" >&2
      usage
      exit 1
      ;;
  esac
  shift
done

# --- Helpers ---
header() {
  echo "\n${C_BOLD}${C_CYAN}==> $1${C_RESET}"
}

info() {
  echo "${C_BLUE}[INFO]${C_RESET} $1"
}

warn() {
  echo "${C_YELLOW}[WARN]${C_RESET} $1"
}

ok() {
  echo "${C_GREEN}[OK]${C_RESET} $1"
}

format_kb() {
  local kb="${1:-0}"
  awk -v kb="$kb" 'BEGIN {
    if (kb >= 1048576) printf "%.2f GiB", kb / 1048576;
    else if (kb >= 1024) printf "%.1f MiB", kb / 1024;
    else printf "%d KiB", kb;
  }'
}

dir_kb() {
  local target="$1"
  [[ -e "$target" ]] || { echo 0; return; }
  du -xsk "$target" 2>/dev/null | awk 'NR==1 {print $1+0}'
}

is_tcc_readable() {
  local target="$1"
  [[ -d "$target" ]] || return 1
  # Use a non-blocking ls probe; perl alarm prevents TCC prompts from hanging indefinitely
  perl -e 'alarm 2; exec @ARGV' ls -A "$target" >/dev/null 2>&1
}

confirm_prompt() {
  local prompt="$1"
  local default_no="${2:-1}"
  if [[ "$ASSUME_YES" -eq 1 && "$default_no" -eq 0 ]]; then
    return 0
  fi
  local reply=""
  if [[ "$default_no" -eq 1 ]]; then
    read -r "reply?${prompt} [y/N]: "
  else
    read -r "reply?${prompt} [Y/n]: "
    [[ -z "$reply" ]] && return 0
  fi
  [[ "$reply" =~ ^[Yy]$ ]]
}

# Validate target before removing to guard against empty or root-level paths
is_safe_path() {
  local p="$1"
  [[ -n "$p" ]] || return 1
  case "$p" in
    /|"$HOME"|/Users|/Users/*/*|/Applications|/Library|/System|/private|/private/var)
      # Allow deeper paths under $HOME or /Library/Application Support, block exact top-level roots
      if [[ "$p" == "/" || "$p" == "$HOME" || "$p" == "/Users" || "$p" == "/Applications" || "$p" == "/Library" || "$p" == "/System" || "$p" == "/private" || "$p" == "/private/var" ]]; then
        return 1
      fi
      ;;
  esac
  # Must live inside $HOME or approved /Library subtrees
  case "$p" in
    "$HOME"/*|/Library/Application\ Support/*) return 0 ;;
    *) return 1 ;;
  esac
}

safe_rm() {
  local label="$1"
  local target="$2"
  local use_sudo="${3:-0}"

  [[ -e "$target" ]] || return 0
  if ! is_safe_path "$target"; then
    warn "Refusing unsafe path: $target"
    return 1
  fi

  local kb
  kb=$(dir_kb "$target")
  local human
  human=$(format_kb "$kb")

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  ${C_DIM}[DRY-RUN]${C_RESET} $label -> $target (${C_YELLOW}$human${C_RESET})"
    TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + kb))
    return 0
  fi

  if [[ "$use_sudo" -eq 1 ]]; then
    if sudo rm -rf "$target"; then
      ok "Removed $label ($human)"
      TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + kb))
    else
      warn "Failed to remove $target"
    fi
  else
    if rm -rf "$target" 2>/dev/null; then
      ok "Removed $label ($human)"
      TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + kb))
    else
      warn "Permission denied or locked: $target"
    fi
  fi
}

# Clear children of a directory while preserving the parent folder itself
safe_clean_children() {
  local label="$1"
  local parent="$2"
  local use_sudo="${3:-0}"

  [[ -d "$parent" ]] || return 0
  local kb
  kb=$(dir_kb "$parent")
  [[ "$kb" -gt 0 ]] || return 0
  local human
  human=$(format_kb "$kb")

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  ${C_DIM}[DRY-RUN]${C_RESET} $label -> $parent/* (${C_YELLOW}$human${C_RESET})"
    TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + kb))
    return 0
  fi

  local item base after_kb freed had_err=0
  for item in "$parent"/*(N) "$parent"/.*(N); do
    base="${item:t}"
    [[ "$base" == "." || "$base" == ".." ]] && continue
    is_safe_path "$item" || continue
    if [[ "$use_sudo" -eq 1 ]]; then
      sudo rm -rf "$item" || had_err=1
    else
      rm -rf "$item" 2>/dev/null || had_err=1
    fi
  done

  after_kb=$(dir_kb "$parent")
  freed=$((kb - after_kb))
  [[ "$freed" -lt 0 ]] && freed=0
  TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + freed))
  if [[ "$had_err" -eq 0 ]]; then
    ok "Cleaned $label ($(format_kb "$freed"))"
  else
    warn "Partially cleaned $label ($(format_kb "$freed"); some items locked)"
  fi
}

print_du_top() {
  local title="$1"
  local dir="$2"
  local depth="${3:-1}"
  local limit="${4:-15}"
  [[ -d "$dir" ]] || return 0
  header "$title ($dir)"
  du -x -d "$depth" -k "$dir" 2>/dev/null | sort -rn | head -n "$limit" | while read -r kb path_rest; do
    [[ -n "$kb" ]] || continue
    printf "  %-10s %s\n" "$(format_kb "$kb")" "$path_rest"
  done
}

# --- Audit Mode ---
run_audit() {
  local snapshots d kb
  header "APFS Volume Usage (Decimal GB)"
  df -H / /System/Volumes/Data 2>/dev/null

  snapshots=$(tmutil listlocalsnapshots / 2>/dev/null | tail -n +2)
  if [[ -n "$snapshots" ]]; then
    header "Time Machine Local Snapshots"
    echo "$snapshots"
  fi

  header "Home Directory Top Consumers (Safe Scan)"
  local home_targets=(
    "$HOME/Library/Application Support"
    "$HOME/Library/Developer"
    "$HOME/Library/Android"
    "$HOME/Library/Caches"
    "$HOME/.android"
    "$HOME/.lmstudio"
    "$HOME/.nvm"
    "$HOME/.gradle"
    "$HOME/.npm"
    "$HOME/.cache"
    "$HOME/.pub-cache"
    "$HOME/.ollama"
    "$HOME/.cocoapods"
    "$HOME/.docker"
    "$HOME/Desktop"
    "$HOME/AndroidStudioProjects"
    "$HOME/Movies"
    "$HOME/Music"
    "$HOME/Applications"
  )
  for d in "${home_targets[@]}"; do
    [[ -e "$d" ]] || continue
    kb=$(dir_kb "$d")
    [[ "$kb" -gt 10240 ]] && printf "%s\t%s\n" "$kb" "$d"
  done | sort -rn | while IFS=$'\t' read -r kb d; do
    printf "  %-10s %s\n" "$(format_kb "$kb")" "$d"
  done

  header "macOS Privacy (TCC) Protected Folders"
  for d in "$HOME/Documents" "$HOME/Downloads" "$HOME/Pictures" "$HOME/.Trash"; do
    if is_tcc_readable "$d"; then
      kb=$(dir_kb "$d")
      printf "  %-10s %s\n" "$(format_kb "$kb")" "$d"
    else
      echo "  ${C_YELLOW}[TCC Protected]${C_RESET} $d (grant Terminal permission or check in Finder)"
    fi
  done

  print_du_top "Top Folders in ~/Library/Caches" "$HOME/Library/Caches" 1 12
  print_du_top "Top Folders in ~/Library/Application Support" "$HOME/Library/Application Support" 1 12

  if [[ -d "$HOME/Library/Application Support/Google/Chrome" ]]; then
    header "Google Chrome Breakdown"
    du -x -d 2 -k "$HOME/Library/Application Support/Google/Chrome" 2>/dev/null | sort -rn | head -n 12 | while read -r kb p; do
      printf "  %-10s %s\n" "$(format_kb "$kb")" "$p"
    done
  fi

  header "Developer, VM & AI Storage"
  local dev_paths=(
    "$HOME/Library/Containers/com.utmapp.UTM"
    "$HOME/Library/Containers/com.docker.docker"
    "$HOME/Library/Developer/CoreSimulator/Devices"
    "$HOME/Library/Developer/Xcode/iOS DeviceSupport"
    "$HOME/Library/Developer/Xcode/DerivedData"
    "$HOME/Library/Android/sdk"
    "$HOME/.android/avd"
    "$HOME/.lmstudio/models"
    "$HOME/.lmstudio/extensions"
    "/Library/Developer"
    "/Library/Application Support/Adobe"
    "/Library/Application Support/Logi/LogiOptionsPlus"
    "/opt/homebrew"
  )
  for d in "${dev_paths[@]}"; do
    [[ -e "$d" ]] || continue
    kb=$(dir_kb "$d")
    printf "%s\t%s\n" "$kb" "$d"
  done | sort -rn | while IFS=$'\t' read -r kb d; do
    printf "  %-10s %s\n" "$(format_kb "$kb")" "$d"
  done

  header "Large Files (>100 MB) in Accessible User Folders"
  for d in "$HOME/Desktop" "$HOME/Downloads" "$HOME/Documents"; do
    if is_tcc_readable "$d"; then
      find "$d" -maxdepth 4 -type f -size +100M -exec ls -lh {} + 2>/dev/null | awk '{printf "  %-8s %s\n", $5, $9}'
    fi
  done

  header "Project node_modules & .venv Folders"
  local pd
  for d in "$HOME/Desktop" "$HOME/Documents" "$HOME/AndroidStudioProjects"; do
    if is_tcc_readable "$d"; then
      find "$d" -maxdepth 4 -type d \( -name "node_modules" -o -name ".venv" -o -name "build" \) -prune 2>/dev/null
    fi
  done | while read -r pd; do
    [[ -n "$pd" ]] || continue
    kb=$(dir_kb "$pd")
    [[ "$kb" -gt 20480 ]] && printf "%s\t%s\n" "$kb" "$pd"
  done | sort -rn | while IFS=$'\t' read -r kb pd; do
    printf "  %-10s %s\n" "$(format_kb "$kb")" "$pd"
  done
}

# --- Tier 1: Safe Cache & Junk Cleanup ---
run_tier1_clean() {
  header "Tier 1: Safe Caches, Logs & Obsolete Simulators"

  # 1. Xcode & Simulators
  if command -v xcrun >/dev/null 2>&1; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      local unavail_count
      unavail_count=$(xcrun simctl list devices unavailable 2>/dev/null | grep -c "Shutdown\|Booted" || true)
      echo "  ${C_DIM}[DRY-RUN]${C_RESET} xcrun simctl delete unavailable (${unavail_count} unavailable simulator devices)"
    else
      xcrun simctl delete unavailable 2>/dev/null && ok "Deleted unavailable Xcode simulators" || true
    fi
  fi
  safe_clean_children "Xcode DerivedData" "$HOME/Library/Developer/Xcode/DerivedData"
  safe_clean_children "Xcode iOS DeviceSupport" "$HOME/Library/Developer/Xcode/iOS DeviceSupport"

  # 2. Package Managers & Build Caches
  if command -v npm >/dev/null 2>&1 && [[ -d "$HOME/.npm/_cacache" ]]; then
    local npm_kb
    npm_kb=$(dir_kb "$HOME/.npm/_cacache")
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "  ${C_DIM}[DRY-RUN]${C_RESET} npm cache clean --force ($(format_kb "$npm_kb"))"
      TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + npm_kb))
    else
      npm cache clean --force >/dev/null 2>&1 || true
      ok "Cleaned npm cache ($(format_kb "$npm_kb"))"
      TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + npm_kb))
    fi
  fi

  safe_clean_children "Gradle caches" "$HOME/.gradle/caches"
  safe_clean_children "Gradle daemon logs" "$HOME/.gradle/daemon"
  safe_clean_children "Gradle temp files" "$HOME/.gradle/.tmp"
  safe_clean_children "Flutter/Dart pub-cache" "$HOME/.pub-cache"
  safe_clean_children "HuggingFace cache" "$HOME/.cache/huggingface"
  safe_clean_children "Outlines cache" "$HOME/.cache/outlines"
  safe_clean_children "n8n cache" "$HOME/.cache/n8n"
  safe_clean_children "pip cache" "$HOME/Library/Caches/pip"
  safe_clean_children "uv cache" "$HOME/.cache/uv"

  if command -v brew >/dev/null 2>&1; then
    local brew_cache
    brew_cache=$(brew --cache 2>/dev/null || true)
    local brew_kb=0
    [[ -n "$brew_cache" && -d "$brew_cache" ]] && brew_kb=$(dir_kb "$brew_cache")
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "  ${C_DIM}[DRY-RUN]${C_RESET} brew cleanup --prune=all -s ($(format_kb "$brew_kb"))"
      TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + brew_kb))
    else
      brew cleanup --prune=all -s >/dev/null 2>&1 && ok "Cleaned Homebrew cache ($(format_kb "$brew_kb"))" || true
      TOTAL_RECLAIMED_KB=$((TOTAL_RECLAIMED_KB + brew_kb))
    fi
  fi

  # 3. Chrome & GoogleUpdater Safe Caches (skip if Chrome is open unless user closes it)
  if pgrep -x "Google Chrome" >/dev/null 2>&1; then
    warn "Google Chrome is running — skipping active Chrome caches (quit Chrome with Cmd+Q to include them)."
  else
    safe_clean_children "Chrome browser cache" "$HOME/Library/Caches/Google/Chrome"
    safe_clean_children "GoogleUpdater crx_cache" "$HOME/Library/Application Support/Google/GoogleUpdater/crx_cache"
    safe_clean_children "Chrome extensions_crx_cache" "$HOME/Library/Application Support/Google/Chrome/extensions_crx_cache"
    safe_clean_children "Chrome component_crx_cache" "$HOME/Library/Application Support/Google/Chrome/component_crx_cache"
  fi

  # 4. IDE, AWS & App Caches
  safe_clean_children "VS Code CachedExtensionVSIXs" "$HOME/Library/Application Support/Code/CachedExtensionVSIXs"
  safe_clean_children "VS Code Cache" "$HOME/Library/Application Support/Code/Cache"
  safe_clean_children "VS Code CachedData" "$HOME/Library/Application Support/Code/CachedData"
  safe_clean_children "VS Code GPUCache" "$HOME/Library/Application Support/Code/GPUCache"
  safe_clean_children "AWS CLI/SDK cache" "$HOME/Library/Caches/aws"
  safe_clean_children "Android Studio cache" "$HOME/Library/Caches/Google/AndroidStudio2024.3.2"
  safe_clean_children "User Library Logs" "$HOME/Library/Logs"

  # Avoid interfering with ShipIt if Antigravity update daemon is active
  if ! pgrep -fl "ShipIt" >/dev/null 2>&1; then
    safe_clean_children "Antigravity ShipIt cache" "$HOME/Library/Caches/com.google.antigravity.ShipIt"
  else
    info "ShipIt updater is active — skipping com.google.antigravity.ShipIt"
  fi

  # 5. Optional System-level caches via sudo
  if [[ "$INCLUDE_SUDO" -eq 1 ]]; then
    header "Tier 1 (Sudo): System App Caches"
    safe_clean_children "LogiOptionsPlus cache" "/Library/Application Support/Logi/LogiOptionsPlus/cache" 1
    safe_clean_children "LogiOptionsPlus depots" "/Library/Application Support/Logi/LogiOptionsPlus/depots" 1
    if [[ ! -d "/Applications/Adobe Premiere Pro 2025" && ! -d "/Applications/Adobe Premiere Pro" ]]; then
      safe_rm "Leftover Adobe Premiere Pro support" "/Library/Application Support/Adobe/Premiere Pro" 1
    fi
  fi
}

# --- Tier 2: Interactive High-Impact Cleanup ---
run_tier2_clean() {
  header "Tier 2: High-Impact Optional Items (Explicit Confirmation Required)"

  local yt_blob profile_dir profile_name yt_lvl kb avd_snap skb ndk_kb lm_kb vm vm_kb trash_kb

  # 1. Chrome Profile 6 YouTube IndexedDB (or any large YouTube IndexedDB across profiles)
  for yt_blob in "$HOME/Library/Application Support/Google/Chrome"/*/IndexedDB/https_www.youtube.com_0.indexeddb.blob; do
    [[ -d "$yt_blob" ]] || continue
    profile_dir="${yt_blob:h:h}"
    profile_name="${profile_dir:t}"
    yt_lvl="${yt_blob:h}/https_www.youtube.com_0.indexeddb.leveldb"
    kb=$(($(dir_kb "$yt_blob") + $(dir_kb "$yt_lvl")))
    if [[ "$kb" -gt 51200 ]]; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  ${C_DIM}[DRY-RUN]${C_RESET} Chrome ($profile_name) YouTube IndexedDB -> $(format_kb "$kb")"
      elif confirm_prompt "Delete Chrome ($profile_name) YouTube offline/IndexedDB cache ($(format_kb "$kb"))?"; then
        if pgrep -x "Google Chrome" >/dev/null 2>&1; then
          if confirm_prompt "Google Chrome is running. Quit Google Chrome gracefully now?"; then
            osascript -e 'tell application "Google Chrome" to quit' 2>/dev/null || true
            sleep 2
          else
            warn "Skipping Chrome YouTube IndexedDB while Chrome is running."
            continue
          fi
        fi
        safe_rm "Chrome $profile_name YouTube IndexedDB blob" "$yt_blob"
        safe_rm "Chrome $profile_name YouTube IndexedDB leveldb" "$yt_lvl"
      fi
    fi
  done

  # 2. Android Emulator Snapshots & NDK
  for avd_snap in "$HOME/.android/avd"/*.avd/snapshots; do
    [[ -d "$avd_snap" ]] || continue
    skb=$(dir_kb "$avd_snap")
    if [[ "$skb" -gt 10240 ]]; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  ${C_DIM}[DRY-RUN]${C_RESET} Android AVD snapshots ($avd_snap) -> $(format_kb "$skb")"
      elif confirm_prompt "Delete Android AVD snapshots at $avd_snap ($(format_kb "$skb"))?"; then
        safe_clean_children "Android AVD snapshots" "$avd_snap"
      fi
    fi
  done

  if [[ -d "$HOME/Library/Android/sdk/ndk" ]]; then
    ndk_kb=$(dir_kb "$HOME/Library/Android/sdk/ndk")
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "  ${C_DIM}[DRY-RUN]${C_RESET} Android NDK -> $(format_kb "$ndk_kb")"
    elif confirm_prompt "Delete Android NDK ($HOME/Library/Android/sdk/ndk — $(format_kb "$ndk_kb"))?"; then
      safe_rm "Android NDK" "$HOME/Library/Android/sdk/ndk"
    fi
  fi

  # 3. LM Studio Models
  if [[ -d "$HOME/.lmstudio/models" ]]; then
    lm_kb=$(dir_kb "$HOME/.lmstudio/models")
    if [[ "$lm_kb" -gt 102400 ]]; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  ${C_DIM}[DRY-RUN]${C_RESET} LM Studio models -> $(format_kb "$lm_kb")"
      elif confirm_prompt "Delete LM Studio models ($HOME/.lmstudio/models — $(format_kb "$lm_kb"))?"; then
        safe_clean_children "LM Studio models" "$HOME/.lmstudio/models"
      fi
    fi
  fi

  # 4. UTM Virtual Machines
  if [[ -d "$HOME/Library/Containers/com.utmapp.UTM/Data/Documents" ]]; then
    for vm in "$HOME/Library/Containers/com.utmapp.UTM/Data/Documents"/*.utm; do
      [[ -d "$vm" ]] || continue
      vm_kb=$(dir_kb "$vm")
      if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  ${C_DIM}[DRY-RUN]${C_RESET} UTM VM (${vm:t}) -> $(format_kb "$vm_kb")"
      elif confirm_prompt "Delete UTM Virtual Machine '${vm:t}' ($(format_kb "$vm_kb"))?"; then
        safe_rm "UTM VM ${vm:t}" "$vm"
      fi
    done
  fi

  # 5. Docker Prune
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "  ${C_DIM}[DRY-RUN]${C_RESET} docker system prune -af --volumes"
    elif confirm_prompt "Prune unused Docker images, containers, build cache, and volumes?"; then
      docker system prune -af --volumes
    fi
  fi

  # 6. Empty Trash (requires TCC access from Terminal)
  if is_tcc_readable "$HOME/.Trash"; then
    trash_kb=$(dir_kb "$HOME/.Trash")
    if [[ "$trash_kb" -gt 0 ]]; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  ${C_DIM}[DRY-RUN]${C_RESET} Empty Trash -> $(format_kb "$trash_kb")"
      elif confirm_prompt "Empty Trash ($(format_kb "$trash_kb"))?"; then
        safe_clean_children "Trash" "$HOME/.Trash"
      fi
    fi
  else
    info "Trash is TCC-protected in this shell — empty it from Finder or grant Terminal Full Disk Access."
  fi
}

# --- Main ---
echo "${C_BOLD}mac_clean.sh${C_RESET} | Mode: ${C_CYAN}$MODE${C_RESET} | Dry-run: ${C_CYAN}$DRY_RUN${C_RESET}"
BEFORE_AVAIL=$(df -H /System/Volumes/Data 2>/dev/null | awk 'NR==2 {print $4}')
info "Current Data volume available space: ${C_BOLD}${BEFORE_AVAIL:-unknown}${C_RESET}"

case "$MODE" in
  audit)
    run_audit
    ;;
  clean)
    if [[ "$DRY_RUN" -eq 0 && "$ASSUME_YES" -eq 0 ]]; then
      confirm_prompt "Proceed with Tier 1 safe cache cleanup?" 0 || { info "Aborted."; exit 0; }
    fi
    run_tier1_clean
    ;;
  deep)
    if [[ "$DRY_RUN" -eq 0 && "$ASSUME_YES" -eq 0 ]]; then
      confirm_prompt "Proceed with Tier 1 safe cleanup + Tier 2 interactive prompts?" 0 || { info "Aborted."; exit 0; }
    fi
    run_tier1_clean
    run_tier2_clean
    ;;
esac

if [[ "$MODE" != "audit" ]]; then
  AFTER_AVAIL=$(df -H /System/Volumes/Data 2>/dev/null | awk 'NR==2 {print $4}')
  header "Summary"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  Estimated reclaimable (Tier 1 checked): ${C_YELLOW}$(format_kb "$TOTAL_RECLAIMED_KB")${C_RESET}"
  else
    echo "  Reclaimed: ${C_GREEN}$(format_kb "$TOTAL_RECLAIMED_KB")${C_RESET}"
    echo "  Available before: ${BEFORE_AVAIL:-?} -> Available now: ${C_BOLD}${AFTER_AVAIL:-?}${C_RESET}"
  fi
fi
