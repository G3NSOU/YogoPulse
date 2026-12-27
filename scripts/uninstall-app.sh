#!/bin/bash
set -euo pipefail

mode=""
dry_run=0
force_pending=0

usage() {
  cat <<'EOF'
Usage: uninstall-app.sh [--dry-run] [--keep-config | --purge-data] [--force-pending-recovery]

Options:
  --dry-run                 Preview every action without quitting, modifying hooks, or removing files.
  --keep-config             Keep Application Support data (default).
  --purge-data              Also delete YogoPulse Application Support data (never deletes host hooks.json).
  --force-pending-recovery  Proceed even when pending-lighting-recovery.json exists.
  -h, --help                Show this help text.

Environment overrides (primarily for isolated tests):
  YOGO_APP_PATH             App bundle path (default: /Applications/YogoPulse.app)
  YOGO_SUPPORT_DIR          Support data directory (default: ~/Library/Application Support/YogoPulse)
  YOGO_AGY_HOOKS            Antigravity hooks.json path (default: ~/.gemini/config/hooks.json)
  YOGO_CODEX_HOOKS          Codex hooks.json path (default: ~/.codex/hooks.json)
  YOGO_BACKUP_DIR           Hook backup directory (default: <support_dir>/backups)
  YOGO_YOGOCTL_PATH         Override yogopulse-cli executable path
  YOGO_SKIP_PROCESS_CHECK   Set to 1 to skip quitting/checking running processes
  YOGO_SKIP_LSREGISTER      Set to 1 to skip lsregister -u
EOF
}

for arg in "$@"; do
  case "$arg" in
    --dry-run)
      dry_run=1
      ;;
    --keep-config)
      if [[ "$mode" == "purge" ]]; then
        echo "Cannot pass both --keep-config and --purge-data." >&2
        exit 2
      fi
      mode="keep"
      ;;
    --purge-data)
      if [[ "$mode" == "keep" ]]; then
        echo "Cannot pass both --keep-config and --purge-data." >&2
        exit 2
      fi
      mode="purge"
      ;;
    --force-pending-recovery)
      force_pending=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$mode" ]]; then
  mode="keep"
fi

app_path="${YOGO_APP_PATH:-/Applications/YogoPulse.app}"
support_dir="${YOGO_SUPPORT_DIR:-$HOME/Library/Application Support/YogoPulse}"
agy_hooks="${YOGO_AGY_HOOKS:-$HOME/.gemini/config/hooks.json}"
codex_hooks="${YOGO_CODEX_HOOKS:-$HOME/.codex/hooks.json}"
backup_dir="${YOGO_BACKUP_DIR:-$support_dir/backups}"
yogoctl_path="${YOGO_YOGOCTL_PATH:-$app_path/Contents/MacOS/yogopulse-cli}"
cli_symlink="${YOGO_CLI_SYMLINK:-$HOME/.local/bin/yogopulse-cli}"
skip_process_check="${YOGO_SKIP_PROCESS_CHECK:-0}"
skip_lsregister="${YOGO_SKIP_LSREGISTER:-0}"
pending_file="$support_dir/pending-lighting-recovery.json"
process_pattern='/YogoPulse\.app/Contents/MacOS/YogoPulse$'
lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

echo "YogoPulse uninstall plan:"
echo "  mode:               $([[ "$mode" == "purge" ]] && echo "purge-data" || echo "keep-config")"
echo "  dry-run:            $([[ "$dry_run" -eq 1 ]] && echo "yes" || echo "no")"
echo "  app bundle:         $app_path"
echo "  support dir:        $support_dir"
echo "  AGY hooks file:     $agy_hooks"
echo "  Codex hooks file:   $codex_hooks"
echo "  hook backup dir:    $backup_dir"
echo "  CLI binary:         $yogoctl_path"

# 1. Gracefully quit any running instance (never SIGKILL).
if [[ "$skip_process_check" != "1" ]]; then
  if pgrep -f "$process_pattern" >/dev/null 2>&1; then
    if [[ "$dry_run" -eq 1 ]]; then
      echo "[dry-run] Would gracefully quit running YogoPulse instance (osascript quit, then SIGTERM fallback)."
    else
      echo "Gracefully quitting running YogoPulse instances..."
      osascript -e 'tell application id "local.yogopulse.app" to quit' >/dev/null 2>&1 || true
      for _ in $(seq 1 10); do
        if ! pgrep -f "$process_pattern" >/dev/null 2>&1; then
          break
        fi
        sleep 0.5
      done
      if pgrep -f "$process_pattern" >/dev/null 2>&1; then
        echo "Sending SIGTERM to remaining YogoPulse instances..."
        pkill -TERM -f "$process_pattern" || true
        for _ in $(seq 1 4); do
          if ! pgrep -f "$process_pattern" >/dev/null 2>&1; then
            break
          fi
          sleep 0.5
        done
      fi
      if pgrep -f "$process_pattern" >/dev/null 2>&1; then
        echo "YogoPulse is still running; refusing forced kill or uninstall." >&2
        exit 1
      fi
    fi
  else
    echo "No running YogoPulse process detected."
  fi
fi

# 2. Check for pending lighting recovery snapshot after process exits.
if [[ -f "$pending_file" ]]; then
  if [[ "$dry_run" -eq 1 ]]; then
    if [[ "$force_pending" -eq 1 ]]; then
      echo "[dry-run] Pending recovery file detected ($pending_file); would proceed due to --force-pending-recovery."
    else
      echo "[dry-run] WARNING: Pending recovery file detected ($pending_file). Real uninstall will refuse unless you recover first or pass --force-pending-recovery."
    fi
  elif [[ "$force_pending" -ne 1 ]]; then
    echo "Pending lighting recovery record found at $pending_file." >&2
    echo "Restore keyboard lighting first (yogopulse-cli recover wired|wireless) or pass --force-pending-recovery." >&2
    exit 1
  else
    echo "WARNING: Proceeding despite pending recovery record ($pending_file) due to --force-pending-recovery."
  fi
else
  echo "No pending lighting recovery record found."
fi

# 3. Uninstall AGY and Codex hooks while yogopulse-cli is still available on disk.
if [[ -x "$yogoctl_path" ]]; then
  if [[ "$dry_run" -eq 1 ]]; then
    echo "[dry-run] Would run: $yogoctl_path hooks uninstall --source all --agy-hooks $agy_hooks --codex-hooks $codex_hooks --backup-dir $backup_dir"
    echo "[dry-run] Current hook status:"
    "$yogoctl_path" hooks status --agy-hooks "$agy_hooks" --codex-hooks "$codex_hooks" --backup-dir "$backup_dir" || true
  else
    echo "Uninstalling YogoPulse hooks (preserving Orca/Memmy and other entries)..."
    "$yogoctl_path" hooks uninstall --source all --agy-hooks "$agy_hooks" --codex-hooks "$codex_hooks" --backup-dir "$backup_dir"
  fi
else
  echo "WARNING: yogopulse-cli not found or not executable at $yogoctl_path; skipping automatic hook removal."
fi

# 4. Verify bundle identity and remove application bundle.
if [[ -e "$app_path" ]]; then
  info_plist="$app_path/Contents/Info.plist"
  if [[ ! -f "$info_plist" ]]; then
    echo "Missing Info.plist at $info_plist; refusing removal." >&2
    exit 1
  fi
  bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info_plist")
  if [[ "$bundle_id" != "local.yogopulse.app" ]]; then
    echo "Unexpected bundle identifier '$bundle_id' at $app_path; refusing removal." >&2
    exit 1
  fi
  if [[ "$dry_run" -eq 1 ]]; then
    if [[ "$skip_lsregister" != "1" ]]; then
      echo "[dry-run] Would unregister $app_path from LaunchServices."
    fi
    if [[ -L "$cli_symlink" && "$(readlink "$cli_symlink")" == "$app_path/Contents/MacOS/yogopulse-cli" ]]; then
      echo "[dry-run] Would remove CLI symlink: $cli_symlink"
    fi
    echo "[dry-run] Would remove app bundle: $app_path"
  else
    if [[ "$skip_lsregister" != "1" && -x "$lsregister" ]]; then
      "$lsregister" -u "$app_path" >/dev/null 2>&1 || true
    fi
    if [[ -L "$cli_symlink" && "$(readlink "$cli_symlink")" == "$app_path/Contents/MacOS/yogopulse-cli" ]]; then
      rm -f "$cli_symlink"
      echo "Removed CLI symlink: $cli_symlink"
    fi
    rm -rf "$app_path"
    echo "Removed app bundle: $app_path"
  fi
else
  echo "App bundle not present at $app_path."
fi

# 5. Optionally purge Application Support data (never removes host hooks.json files).
if [[ "$mode" == "purge" ]]; then
  if [[ -e "$support_dir" ]]; then
    if [[ "$dry_run" -eq 1 ]]; then
      echo "[dry-run] Would remove support data directory: $support_dir"
    else
      rm -rf "$support_dir"
      echo "Removed support data directory: $support_dir"
    fi
  else
    echo "Support data directory not present at $support_dir."
  fi
else
  echo "Keeping support data directory: $support_dir"
fi

echo ""
echo "Summary:"
if [[ "$dry_run" -eq 1 ]]; then
  echo "  Dry-run complete. No processes stopped and no files modified."
else
  echo "  Uninstall complete. Host hooks.json files were kept intact with non-Yogo entries preserved."
fi
echo "  Note: If you granted macOS TCC permissions (输入监控 / 辅助功能), remove YogoPulse manually in 系统设置 → 隐私与安全性."
