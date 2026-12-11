# macOS Cleaner — Disk Audit & Safe Cleanup (GUI App + CLI)

Includes both a **native macOS SwiftUI app (`macOS Cleaner.app`)** and a **CLI script (`mac_clean.sh`)** to inspect storage usage, see safety recommendations, check/uncheck items, and clean safely.

![macOS Cleaner Screenshot](Assets/screenshot.png)

## Option A: Native GUI App (`macOS Cleaner.app`)
Build and double-click **`macOS Cleaner.app`** in Finder (or run `open "macOS Cleaner.app"`):
- **Storage Overview Bar**: Live Macintosh HD used/free breakdown by safety level.
- **Recommendations & Filters**: Filter by **Safe to Clean** (green), **Optional / Review** (orange), **Important / Keep** (blue), or by category (`Browsers`, `Xcode & iOS`, `Android & Mobile`, `AI Models`, `VMs & Docker`, `Package Caches`, `Project Deps`, `Large Files`, `Applications`).
- **Checkboxes & Safety Notes**: Check individual items or click **Select All Safe**, reveal any path in Finder, choose **Move to Trash** vs permanent delete, and confirm before cleaning.

Rebuild from Swift sources anytime:
```zsh
./build_app.sh
# Or build a Universal Binary (Apple Silicon + Intel) with .zip & .dmg:
./build_app.sh --universal --zip --dmg --version v1.0.0
```

### Automated GitHub Releases
Pushing a version tag (`git tag v1.0.0 && git push origin v1.0.0`) or triggering **Actions → Release macOS Cleaner → Run workflow** builds a Universal `macOS Cleaner.app`, `macOS-Cleaner.app.zip`, `macOS-Cleaner.dmg`, and `SHA256SUMS.txt` and publishes a GitHub Release with auto-generated release notes.

## Option B: CLI Script (`mac_clean.sh`)

Make executable (already set):
```zsh
chmod +x ./mac_clean.sh
```

### 1. Full Storage Breakdown (Read-Only)
```zsh
./mac_clean.sh --audit
```
Shows APFS disk usage, home directory & `~/Library` top consumers, Chrome IndexedDB breakdown, Xcode/Android/LM Studio/UTM/Docker sizes, large files (`>100 MB`), and `node_modules`/`.venv` folders.

### 2. Preview Cleanup Without Deleting
```zsh
./mac_clean.sh --clean --dry-run
./mac_clean.sh --deep --dry-run
```

### 3. Safe Cache & Junk Cleanup (Tier 1)
```zsh
./mac_clean.sh --clean
# Or non-interactive:
./mac_clean.sh --clean --yes
# Include /Library system app caches (LogiOptionsPlus, leftover Premiere Pro):
./mac_clean.sh --clean --include-sudo
```
**What Tier 1 cleans:**
- Unavailable Xcode iOS Simulators (`xcrun simctl delete unavailable`), `DerivedData`, `iOS DeviceSupport`
- `npm`, `gradle`, `pub-cache`, `huggingface`, `outlines`, `n8n`, `pip`, `uv`, and Homebrew download caches
- Chrome browser & updater caches (only when Chrome is closed — never touches bookmarks, passwords, cookies, or history)
- VS Code extension VSIX cache & GPU/code caches, AWS CLI cache, Android Studio cache, user logs

### 4. Deep Cleanup (Tier 1 + Tier 2 Prompts)
```zsh
./mac_clean.sh --deep
```
Prompts individually before removing large user/dev items:
- Chrome YouTube offline/IndexedDB cache (`https_www.youtube.com_0.indexeddb.*`)
- Android AVD snapshots & NDK
- LM Studio downloaded models
- UTM virtual machines (`.utm`)
- Docker unused images/volumes
- Trash (`~/.Trash`)

> **Tip (macOS Privacy / TCC):** If `--audit` marks `~/Documents`, `~/Downloads`, or `~/.Trash` as `[TCC Protected]`, run the script from macOS **Terminal** (and allow folder access when prompted, or enable **Full Disk Access** for Terminal in System Settings -> Privacy & Security).
