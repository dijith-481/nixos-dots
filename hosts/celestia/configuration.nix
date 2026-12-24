{ lib, pkgs, inputs, ... }:
let
  versions = import ../../versions.nix;
  locals = import ./locals.nix { inherit pkgs; };
  kiri = inputs.kiri.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  imports =
    [
      ../../globals.nix
      ./stylix.nix
      ./hardware-configuration.nix
      ./modules/system/display-manager.nix
      ./modules/system/power.nix
      ./modules/system/brave-proton.nix
      ./modules/system/llama-cpp.nix
    ];

  boot.loader.systemd-boot = {

    configurationLimit = 5;
    consoleMode = "max";
    enable = true;
    extraEntries = {
      "arch.conf" = "
		  title Arch Linux
		  efi /efi/GRUB/grubx64.efi
		  ";
    };
  };
  security.tpm2.enable = lib.mkDefault true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd = {
    availableKernelModules = [ "tpm_crb" ];
    kernelModules = [
      "i915"
    ];
    systemd.tpm2.enable = true;
  };
  # Track the newest kernel available in the pinned nixpkgs revision. Meteor
  # Lake graphics, scheduling and power-management fixes land here first.
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.consoleLogLevel = 0;

  boot.plymouth = {
    enable = true;
    theme = lib.mkForce "lone";
    themePackages = with pkgs; [
      # By default we would install all themes
      (adi1090x-plymouth-themes.override {
        selected_themes = [ "lone" ];
      })
    ];
  };

  boot.kernelParams = [
    "quiet"
    # The internal eDP panel's PSR1 sink repeatedly remains in timing re-sync
    # while i915_flip workers wait in drm_atomic_helper_wait_for_flip_done,
    # producing system-wide I/O PSI despite almost no NVMe activity.
    "i915.enable_psr=0"
    # Prevent Intel AX211 Bluetooth USB autosuspend from stalling A2DP streams.
    "btusb.enable_autosuspend=0"
  ];
  # Hide the OS choice for bootloaders.
  # It's still possible to open the bootloader list by pressing any key
  # It will just not appear on screen unless a key is pressed
  boot.loader.timeout = 0;
  zramSwap = {
    enable = true;
    algorithm = "lz4";
    memoryPercent = 40;
  };

  nix = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      auto-optimise-store = true;
      # Avoid letting a single build occupy every logical CPU while the laptop
      # cooling system is unable to keep the package below its throttle point.
      max-jobs = 1;
      cores = 8;
    };

    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 10d";
    };
  };

  # Codex repeatedly leaves bundled-marketplace staging copies in this path.
  # Keep that disposable cache in RAM, with swapping disabled, so growth cannot
  # spill onto the SSD. The 1 GiB ceiling bounds RAM use if Codex loops again.
  fileSystems."/home/dijith/.codex/.tmp/bundled-marketplaces" = {
    device = "tmpfs";
    fsType = "tmpfs";
    options = [
      "noswap"
      "size=1G"
      "mode=0700"
      "uid=1000"
      "gid=100"
      "nodev"
      "nosuid"
    ];
  };

  hardware = {

    enableRedistributableFirmware = true;
    enableAllFirmware = true;
    graphics = {
      enable = true;
      extraPackages = with pkgs; [
        intel-media-driver
        intel-compute-runtime
        vpl-gpu-rt
      ];
    };

    bluetooth = {
      enable = true;
      powerOnBoot = true;
      settings = {
        General = {
          Experimental = true;
        };
      };
    };
  };
  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "iHD";
  };


  networking = {
    hostName = locals.hostname;
    networkmanager.enable = true;
    # Wi-Fi power saving parks the radio between beacons, adding latency and
    # jitter to every round trip (DNS, SSH, interactive web traffic).
    networkmanager.wifi.powersave = false;
    firewall = rec{
      enable = true;
      allowedTCPPorts = [ 22 80 443 5173 3000 3001 4321 8000 8080 45325 22000 ];
      allowedUDPPorts = allowedTCPPorts;
    };
  };

  services.logind.settings.Login = {
    HandlePowerKey = "ignore";
    HandlePowerKeyLongPress = "poweroff";
  };




  services.keyd = {
    enable = true;
    keyboards = {
      default = {
        ids = [ "*" ];
        settings = {
          main = {
            capslock = "overload(control,esc)";
            esc = "capslock";
          };
        };
      };
    };
  };


  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="leds", KERNEL=="platform::micmute", MODE="0666"
  '';

  # Register GVfs services, MTP udev rules, and the GIO module path so
  # Nautilus can discover and mount phones outside a GNOME session.
  services.gvfs.enable = true;

  systemd.user.services.mic-led-sync = {
    description = "Sync Microphone Mute LED with WirePlumber status";

    after = [ "pipewire.service" "wireplumber.service" ];
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];

    path = with pkgs; [
      wireplumber
      pulseaudio
      brightnessctl
      gnugrep
      bash
      coreutils
    ];

    serviceConfig = {
      Type = "simple";
      Restart = "on-failure";
      RestartSec = "5s";
    };

    script = ''
      set -e
      
      update_led() {
        STATUS=$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null) || return 0

        if echo "$STATUS" | grep -q "MUTED"; then
          brightnessctl -d "platform::micmute" set 0
        else
          brightnessctl -d "platform::micmute" set 1
        fi
      }

      update_led

      pactl subscribe | grep --line-buffered "source" | while read -r line; do 
        update_led
      done
    '';
  };

  # Without a local resolver every lookup went straight to the upstream
  # (often a phone hotspot): NixOS's nsncd does not cache, and resolvconf
  # wrote the DHCP servers directly into /etc/resolv.conf. systemd-resolved
  # gives a local cache on 127.0.0.53, and now encrypts every upstream lookup
  # with DNS-over-TLS (port 853) to Cloudflare instead of sending plaintext
  # port-53 queries to whatever resolver the network handed us over DHCP.
  #
  # NetworkManager is kept out of resolved's DNS configuration (main.dns=none
  # below): if it published per-link DHCP servers, those would outrank the
  # global list and resolved would try to speak DoT to a hotspot resolver
  # that does not support it. With no per-link servers, the entries here are
  # the only upstreams, and DNSOverTLS=yes makes that fail closed: if 853 is
  # blocked (captive portals often do this) lookups fail rather than silently
  # falling back to plaintext DNS.
  #
  # DNSSEC stays off: validation is the upstream's job here, and local
  # validation has historically produced SERVFAIL retries on chains that
  # hotspot/ISP forwarders mangled.
  services.resolved = {
    enable = true;
    settings.Resolve = {
      # The #name suffix is the SNI/certificate name used to validate the
      # TLS session; a bare IP would be encrypted but unauthenticated.
      DNS = [
        "1.1.1.1#cloudflare-dns.com"
        "1.0.0.1#cloudflare-dns.com"
        "2606:4700:4700::1111#cloudflare-dns.com"
        "2606:4700:4700::1001#cloudflare-dns.com"
      ];
      FallbackDNS = [
        "9.9.9.9#dns.quad9.net"
        "149.112.112.112#dns.quad9.net"
        "2620:fe::fe#dns.quad9.net"
      ];
      DNSOverTLS = "yes";
      DNSSEC = "false";
      # Avahi already answers mDNS; LLMNR only adds lookup delay.
      MulticastDNS = "false";
      LLMNR = "false";
    };
  };

  # The resolved module assigns networking.networkmanager.dns itself, so
  # override the generated NetworkManager.conf keys instead of the option.
  # cfg.settings is merged last, so the option value stays as-is while NM is
  # told to use its "none" DNS plugin. `systemd-resolved = false` is required
  # on top of that: NM defaults it to true and keeps its systemd-resolved
  # plugin running even in another DNS mode, which would keep publishing
  # DHCP resolvers to resolved behind our back.
  networking.networkmanager.settings.main = {
    dns = "none";
    systemd-resolved = false;
  };

  # BBR copes far better than cubic with the lossy, variable-latency links of
  # Wi-Fi and phone tethering; fq is the qdisc BBR is designed to pace with.
  boot.kernelModules = [ "tcp_bbr" ];
  boot.kernel.sysctl = {
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    # 2 = always probe for a smaller path MTU. The Jio tether black-holes
    # oversized segments without ICMP, and the default (1) only probes after
    # the kernel has already stalled. 2 makes it converge up front.
    "net.ipv4.tcp_mtu_probing" = 2;
  };

  # Docker logs to journald, and a chatty container under load test wrote
  # ~3k lines/min; the journal had grown to 3.4G.
  services.journald.settings.Journal.SystemMaxUse = "1G";

  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa.enable = true;
    # Allow native 44.1 kHz (matching A2DP aptX streams) and keep a larger
    # minimum quantum so 2.4 GHz Wi-Fi/BT jitter does not cause audio glitches.
    extraConfig.pipewire."10-bluetooth-audio-stability" = {
      "context.properties" = {
        "default.clock.rate" = 48000;
        "default.clock.allowed-rates" = [ 44100 48000 ];
        "default.clock.quantum" = 1024;
        "default.clock.min-quantum" = 512;
        "default.clock.max-quantum" = 2048;
      };
    };
  };
  # PipeWire and browser screen capture need RTKit to schedule real-time media
  # threads without falling back to normal priority under CPU load.
  security.rtkit.enable = true;

  # Keep one portal stack at the system layer. Niri supplies the GNOME backend
  # for ScreenCast; GTK handles generic dialogs and power-inhibit requests.
  xdg.portal = {
    enable = true;
    config = {
      niri = {
        default = [ "gnome" "gtk" ];
        "org.freedesktop.impl.portal.Access" = [ "gtk" ];
        "org.freedesktop.impl.portal.FileChooser" = [ "kiri" "gtk" ];
        "org.freedesktop.impl.portal.Notification" = [ "gtk" ];
        "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
        "org.freedesktop.impl.portal.ScreenCast" = [ "gnome" ];
        "org.freedesktop.impl.portal.Inhibit" = [ "gtk" ];
      };
      common.default = [ "gtk" ];
    };
    extraPortals = [ kiri pkgs.xdg-desktop-portal-gtk ];
  };

  services.syncthing = {
    enable = true;
    user = "dijith"; # Run as your user
    dataDir = "/home/dijith"; # Default folder for new syncs
    configDir = "/home/dijith/.config/syncthing"; # Use your user config
    overrideDevices = false; # Don't wipe your manual config changes
    overrideFolders = false; # Don't wipe your manual folders
    openDefaultPorts = true;
  };

  services.libinput.enable = true;
  services.printing.enable = lib.mkDefault true;
  services.avahi.enable = lib.mkDefault true;
  services.udisks2.enable = true;
  security.enableWrappers = true;
  security.wrappers.intel_gpu_top = {
    owner = "root";
    group = "root";
    source = "${pkgs.intel-gpu-tools}/bin/intel_gpu_top";
    capabilities = "cap_perfmon+ep";
  };
  security.wrappers.btop = {
    owner = "root";
    group = "root";
    source = "${pkgs.btop}/bin/btop";
    capabilities = "cap_perfmon+ep";
  };

  programs.dconf.enable = true;
  programs.nix-ld.enable = true; # for one-off prebuilt binaries (and any runtime `vp env on` downloads)
  # Track niri-flake's latest development package, including portal fixes.
  nixpkgs.overlays = [ inputs.niri.overlays.niri ];
  programs.niri.package = pkgs.niri-unstable;
  programs.niri.enable = true;
  programs.appimage.enable = true;
  programs.appimage.binfmt = true;
  programs.fish.enable = true;
  # NH_FLAKE: lets `nh os switch` (and `dots`) find this checkout from anywhere.
  programs.nh = {
    enable = true;
    flake = "/home/dijith/.Data/nixos-dots";
  };
  environment.systemPackages = with pkgs; [
    kiri
    libva-utils
    intel-gpu-tools
    bubblewrap
    git
    vim
    curl
    wget
    htop
    socat
    rustup
    helix
    nh
    dots # `dots help`: switch / update / bump / rollback / gc
    chatgpt
    claude-desktop
    claude-code
    opencode-desktop
  ];

  programs.gnupg.agent = {
    enable = true;
  };
  security.polkit.enable = true;

  # niri-flake's KDE agent crashes while opening its authentication dialog
  # because its QML runtime cannot load the Kvantum module. It also races with
  # hyprpolkitagent for the single per-session polkit-agent registration.
  # Keep polkit itself enabled, but run exactly one working Wayland agent.
  systemd.user.services.niri-flake-polkit.enable = false;
  systemd.user.services.hyprpolkitagent = {
    description = "Hyprland Polkit Authentication Agent";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    unitConfig.ConditionEnvironment = "WAYLAND_DISPLAY";
    serviceConfig = {
      ExecStart = "${pkgs.hyprpolkitagent}/libexec/hyprpolkitagent";
      Slice = "session.slice";
      TimeoutStopSec = "5s";
      Restart = "on-failure";
    };
  };

  services.gnome.gnome-keyring.enable = true;
  programs.kdeconnect.enable = true;
  # wait-online held multi-user.target for ~4.3s on every boot only because
  # docker.service orders after network-online.target. Nothing here needs a
  # routable network before login, and Wi-Fi association is slowest of all.
  systemd.services.NetworkManager-wait-online.enable = false;

  systemd.services.docker = {
    requires = [ "var-lib-vms.mount" ];
    after = [ "var-lib-vms.mount" ];
  };

  # lcd serves the *.localhost short links. Port 80 needs a low-port bind, so it
  # runs as a system service instead of a user one; CAP_NET_BIND_SERVICE is the
  # only privilege it gets. No kernel-wide sysctl, no firewall/DNAT rule, and no
  # privileged daemon is involved.
  systemd.services.lcd = {
    description = "lcd - local *.localhost link shortener";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = {
      Type = "simple";
      User = "dijith";
      Group = "users";
      ExecStart = "/home/dijith/.cargo/bin/lcd --addr 127.0.0.1:80";
      AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
      CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
      Restart = "on-failure";
      RestartSec = 1;
    };
  };

  virtualisation.docker = {
    enable = true;
    daemon = {
      settings = {
        data-root = "/var/lib/vms/docker";
      };
    };
    # Socket-activated: dockerd starts on the first docker command instead of
    # at boot, so dev stacks only come up when run manually.
    enableOnBoot = false;
  };

  time.timeZone = "Asia/Kolkata";
  #i18n.defaultLocale = "en_US.UTF-8";

  fonts = {
    packages = with pkgs;[
      nerd-fonts.iosevka
      nerd-fonts.jetbrains-mono
      inter
      noto-fonts
      noto-fonts-color-emoji
      corefonts
    ];
    fontconfig = {
      enable = true;
      defaultFonts = {
        sansSerif = [ "Inter" "Noto Sans" ];
        serif = [ "Times New Roman" ];
        monospace = [ "Iosevka" ];
        emoji = [ "Noto Color Emoji" ];
      };
    };
  };

  users.users.dijith = {
    isNormalUser = true;
    packages = with pkgs; [
      tree
    ];
    extraGroups = [
      "wheel"
      "docker"
      "video"
      "audio"
      # networking/networkmanager.nix grants a passwordless polkit.Result.YES
      # for every org.freedesktop.NetworkManager.* action to members of this
      # group. Proton VPN's WireGuard kill switch needs it: it commits a /32
      # route onto the existing system-owned NetworkManager profile, which
      # otherwise fails polkit auth with "Insufficient privileges".
      "networkmanager"
    ];
    shell = pkgs.fish;
  };

  # Bind the encrypted data volume into the user's home.
  fileSystems."/home/dijith/.Data" = {
    device = "/mnt/data";
    fsType = "none";
    options = [ "bind" "nofail" "x-systemd.make-directory" ];
    neededForBoot = false;
  };

  # Ensure the user owns the mounted data volume.
  systemd.services.data-access = {
    description = "Set ownership of /home/dijith/.Data";
    wantedBy = [ "multi-user.target" ];
    after = [ "home-dijith-.Data.mount" ];
    requires = [ "home-dijith-.Data.mount" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      # Only the mount root needs ownership correction. Recursing through the
      # whole encrypted data volume caused a large metadata scan every boot.
      chown dijith:users /home/dijith/.Data
    '';
  };

  system.stateVersion = versions.nixos;
}
