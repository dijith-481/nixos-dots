{ config, lib, pkgs, inputs, ... }:
let
  scrcpyApp = pkgs.writeShellApplication {
    name = "scrcpy-app";
    runtimeInputs = with pkgs; [
      android-tools
      scrcpy
      gawk
      gnugrep
      libnotify
    ];
    text = ''
      pkg="''${1:-}"
      if [ -z "$pkg" ]; then
        echo "Usage: scrcpy-app <android-package>" >&2
        exit 1
      fi

      devices="$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1}')"
      if printf '%s\n' "$devices" | grep -qE '^[^:]+$'; then
        mode="--select-usb"
        bitrate="2M"
        fps="30"
      elif printf '%s\n' "$devices" | grep -q ':'; then
        mode="--select-tcpip"
        bitrate="1M"
        fps="20"
      else
        notify-send "scrcpy" "No authorized Android device found over USB or Wi-Fi."
        exit 1
      fi

      exec scrcpy "$mode" \
        --new-display=540x1200/160 \
        --video-codec=h264 \
        --video-codec-options=priority=0 \
        -b "$bitrate" \
        --max-fps="$fps" \
        --no-audio \
        --start-app="$pkg"
    '';
  };

  scrcpyAppPicker = pkgs.writeShellApplication {
    name = "scrcpy-app-picker";
    runtimeInputs = with pkgs; [
      android-tools
      scrcpy
      fuzzel
      gawk
      gnugrep
      gnused
      coreutils
      libnotify
    ];
    text = ''
      devices="$(adb devices 2>/dev/null | awk 'NR>1 && $2=="device" {print $1}')"
      if printf '%s\n' "$devices" | grep -qE '^[^:]+$'; then
        mode="--select-usb"
      elif printf '%s\n' "$devices" | grep -q ':'; then
        mode="--select-tcpip"
      else
        notify-send "Phone Apps" "No authorized Android device found over USB or Wi-Fi."
        exit 1
      fi

      apps="$(scrcpy "$mode" --list-apps 2>/dev/null | awk '
        function emit(name, pkg) {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", pkg)
          if (name != "" && pkg != "") printf "%s  [%s]\n", name, pkg
        }
        /^ [*-] / {
          line = substr($0, 4)
          if (pending != "") {
            emit(pending, "")
            pending = ""
          }
          if (match(line, /[[:space:]]{2,}[[:alnum:]_]+(\.[[:alnum:]_]+)+$/)) {
            name = substr(line, 1, RSTART - 1)
            pkg = substr(line, RSTART)
            emit(name, pkg)
          } else {
            pending = line
          }
          next
        }
        pending != "" && /^[[:space:]]+[[:alnum:]_]+(\.[[:alnum:]_]+)+$/ {
          emit(pending, $0)
          pending = ""
        }
      ' | sort -f)"

      if [ -z "$apps" ]; then
        notify-send "Phone Apps" "Could not list apps from the connected Android device."
        exit 1
      fi

      selection="$(printf '%s\n' "$apps" | fuzzel --dmenu --prompt "Phone App > " || true)"
      if [ -z "$selection" ]; then
        exit 0
      fi

      pkg="$(printf '%s\n' "$selection" | sed -n 's/.*\[\([^]]*\)\]$/\1/p')"
      if [ -z "$pkg" ]; then
        notify-send "Phone Apps" "Could not parse package name from selection."
        exit 1
      fi

      exec ${scrcpyApp}/bin/scrcpy-app "$pkg"
    '';
  };
in
{

  home.packages = with pkgs;[
    obsidian
    # Native Wayland is selected by NIXOS_OZONE_WL. Keep Chromium's tested GPU
    # defaults instead of forcing Vulkan, syncobj, multiplane and blocklist bypasses.
    brave
    google-chrome
    ladybird

    # zen twilight only — stable removed (twilight supersedes it)
    inputs.zen-browser.packages."${pkgs.stdenv.hostPlatform.system}".twilight
    # helium — imputnet's privacy-focused Chromium fork (upstream binaries)
    inputs.helium-browser.packages."${pkgs.stdenv.hostPlatform.system}".default
    inputs.delta.packages."${pkgs.stdenv.hostPlatform.system}".delta
    zathura
    localsend
    seahorse
    libsecret
    nautilus
    # gvfs must be in the profile (not just a nautilus dependency) so its
    # D-Bus volume-monitor services get registered and MTP devices show up.
    gvfs
    helvum




    gtk3
    gtk4
    glib

    vulkan-tools

    xwayland-satellite

    zip
    xz
    unzip
    p7zip

    jq

    bluez
    bluetui
    powertop
    yazi
    xdg-desktop-portal-termfilechooser
    qview
    # inkscape
    mpv
    ffmpeg
    v4l-utils
    android-tools
    scrcpy
    scrcpyApp
    scrcpyAppPicker
  ];

  # Shadow Zen's upstream desktop entry (Exec=zen-twilight, a bare name) with one
  # that uses an absolute store path. Apps launched with a minimal PATH (e.g. the
  # Claude desktop app's xdg-open calls) can't find the per-user profile bin, so
  # xdg-open skipped Zen and fell back to Brave, whose entry is absolute.
  xdg.desktopEntries.zen-twilight =
    let
      zenBin = "${inputs.zen-browser.packages."${pkgs.stdenv.hostPlatform.system}".twilight}/bin/zen-twilight";
    in
    {
      name = "Zen Browser (Twilight)";
      genericName = "Web Browser";
      exec = "${zenBin} --name zen-twilight %U";
      icon = "zen-twilight";
      terminal = false;
      startupNotify = true;
      categories = [ "Network" "WebBrowser" ];
      mimeType = [
        "text/html"
        "text/xml"
        "application/xhtml+xml"
        "application/vnd.mozilla.xul+xml"
        "x-scheme-handler/http"
        "x-scheme-handler/https"
      ];
      settings.StartupWMClass = "zen-twilight";
      actions = {
        new-private-window = { name = "New Private Window"; exec = "${zenBin} --private-window %U"; };
        new-window = { name = "New Window"; exec = "${zenBin} --new-window %U"; };
        profile-manager-window = { name = "Profile Manager"; exec = "${zenBin} --ProfileManager"; };
      };
    };

  xdg.desktopEntries.scrcpy-morphe = {
    name = "Morphe (YT Music)";
    genericName = "Phone Music Player";
    comment = "Launch Morphe YouTube Music in a scrcpy virtual display (USB preferred, Wi-Fi fallback)";
    exec = "${scrcpyApp}/bin/scrcpy-app app.morphe.android.apps.youtube.music";
    icon = "multimedia-player";
    terminal = false;
    startupNotify = false;
    categories = [ "AudioVideo" "Audio" ];
    settings.Keywords = "morphe;youtube;music;phone;scrcpy;android;";
  };

  xdg.desktopEntries.scrcpy-phone-apps = {
    name = "Phone Apps (scrcpy)";
    genericName = "Android App Launcher";
    comment = "Pick an app from the connected phone and launch it in a scrcpy virtual display";
    exec = "${scrcpyAppPicker}/bin/scrcpy-app-picker";
    icon = "phone";
    terminal = false;
    startupNotify = false;
    categories = [ "Utility" ];
    settings.Keywords = "phone;android;scrcpy;apps;launcher;";
  };
}
