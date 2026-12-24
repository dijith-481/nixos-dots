{ lib, pkgs, ... }:

let
  modelsDir = "/var/lib/vms/llama-cpp";

  modelsPreset = (pkgs.formats.ini { }).generate "models-preset.ini" {
    # Shared defaults for all models
    "*" = {
      n-gpu-layers = 99;
      flash-attn = "on";
      cache-type-k = "q8_0";
      cache-type-v = "q8_0";
      no-mmproj = true;
      ctx-size = 32768;
      parallel = 1;       # Single slot keeps KV prompt cache hot and lowers memory overhead
      load-mode = "none"; # Avoid duplicate mmap page-cache copy on Intel Arc unified memory
    };

    # 1. Fast coding & tool-calling daily driver (~8.1 GB MoE, 2.5B active)
    "daily" = {
      hf-repo = "JetBrains/Mellum2.1-12B-A2.5B-Instruct-GGUF:Q4_K_M";
      offline = true; # Already cached; skips the 15s Hugging Face check on load
    };

    # 2. Heavyweight coding & tool-calling model (~19 GB MoE, 3B active + MTP)
    "qwen" = {
      hf-repo = "ggml-org/Qwen4-35B-A3B-GGUF:Q4_K_M";
      spec-type = "draft-mtp";
      spec-draft-n-max = 3;
    };
  };
in
{
  # Expose llama-cli / llama-bench in PATH alongside the server package
  environment.systemPackages = [ pkgs.llama-cpp-vulkan ];

  # Dedicated system user so llama-server can persist downloaded GGUFs on the
  # 180 GB /var/lib/vms volume while keeping strict systemd sandboxing.
  users.groups.llama-cpp = { };
  users.users.llama-cpp = {
    isSystemUser = true;
    group = "llama-cpp";
    home = "/var/lib/llama-cpp"; # Prevents Mesa from trying /var/empty/.cache on manual runs
    extraGroups = [
      "video"
      "render"
    ];
  };

  services.llama-cpp = {
    enable = true;
    package = pkgs.llama-cpp-vulkan;

    settings = {
      host = "127.0.0.1";
      port = 18080;
      models-preset = modelsPreset;
      models-max = 1; # Never hold both models in 32 GB RAM at once
      jinja = true;   # Required for proper tool-calling templates
    };
  };

  systemd.tmpfiles.rules = [
    "d ${modelsDir} 0750 llama-cpp llama-cpp -"
  ];

  systemd.services.llama-cpp = {
    requires = [ "var-lib-vms.mount" ];
    after = [ "var-lib-vms.mount" ];

    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "llama-cpp";
      Group = "llama-cpp";
      ReadWritePaths = [ modelsDir ];
      # Store Hugging Face GGUF downloads on the 180 GB volume and keep Mesa
      # Vulkan shader caches inside systemd's CacheDirectory (/var/cache/llama-cpp).
      Environment = lib.mkForce [
        "LLAMA_CACHE=${modelsDir}"
        "XDG_CACHE_HOME=/var/cache/llama-cpp"
      ];
    };
  };
}
