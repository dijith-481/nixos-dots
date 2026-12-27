{ pkgs, config, ... }:

let
  syncScript = pkgs.writeShellApplication {
    name = "proton-drive-sync";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.libnotify
      pkgs.proton-drive
    ];
    text = ''
      set -euo pipefail

      state_dir="${config.xdg.stateHome}/proton-drive-sync"
      stamp_file="$state_dir/last-archive-warn"
      remote_root="''${REMOTE_ROOT:-/my-files}"
      max_age_days="''${MAX_AGE_DAYS:-90}"

      mkdir -p "$state_dir"

      notify_once_daily() {
        local title="$1"
        local body="$2"
        local now last=0
        now="$(date +%s)"
        if [ -f "$stamp_file" ]; then
          last="$(cat "$stamp_file" 2>/dev/null || echo 0)"
        fi
        if [ $((now - last)) -ge 86400 ]; then
          notify-send -u critical "$title" "$body" 2>/dev/null || true
          printf '%s\n' "$now" > "$stamp_file"
        fi
      }

      if [ -n "''${SYNC_DIR:-}" ] && [ -d "$SYNC_DIR" ]; then
        proton-drive fs upload \
          -f create-new-revision \
          -d merge \
          -t \
          "$SYNC_DIR" "$remote_root"
      fi

      if [ -n "''${ARCHIVE_DIR:-}" ] && [ -n "''${ARCHIVE_GLOB:-}" ]; then
        latest_archive=""
        latest_mtime=0
        while IFS= read -r -d "" f; do
          mtime="$(stat -c %Y "$f")"
          if [ "$mtime" -gt "$latest_mtime" ]; then
            latest_mtime="$mtime"
            latest_archive="$f"
          fi
        done < <(find "$ARCHIVE_DIR" -maxdepth 1 -type f -name "$ARCHIVE_GLOB" -print0 2>/dev/null)

        if [ -z "$latest_archive" ]; then
          notify_once_daily \
            "Backup Archive Missing" \
            "No matching archive found in $ARCHIVE_DIR. Time to create a fresh snapshot."
          exit 0
        fi

        proton-drive fs upload \
          -f create-new-revision \
          "$latest_archive" "$remote_root"

        now="$(date +%s)"
        age_days=$(( (now - latest_mtime) / 86400 ))
        if [ "$age_days" -ge "$max_age_days" ]; then
          notify_once_daily \
            "Backup Maintenance Due ($age_days days old)" \
            "$(basename "$latest_archive") is over $max_age_days days old. Run your scheduled rotation drill."
        fi
      fi
    '';
  };
in
{
  systemd.user.services.proton-drive-sync = {
    Unit = {
      Description = "Periodic Proton Drive backup sync";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      EnvironmentFile = "-%h/.config/proton-drive-sync/env";
      ExecStart = "${syncScript}/bin/proton-drive-sync";
    };
  };

  systemd.user.timers.proton-drive-sync = {
    Unit.Description = "Periodically run Proton Drive backup sync";
    Timer = {
      OnBootSec = "5m";
      OnUnitActiveSec = "6h";
      Persistent = true;
      Unit = "proton-drive-sync.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
