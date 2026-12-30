{
  inputs,
  pkgs,
  lib,
  config,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
    ./packages.nix
    ./secrets.nix
    ./llm/strix-halo.nix
    ./llm/vllm-container.nix
    ./llm/vllm-native.nix
    ./llm/lemonade.nix
    ./llm/cognee.nix
  ];

  # This will add each flake input as a registry
  # To make nix3 commands consistent with your flake
  nix.registry = (lib.mapAttrs (_: flake: {inherit flake;})) ((lib.filterAttrs (_: lib.isType "flake")) inputs);

  # This will additionally add your inputs to the system's legacy channels
  # Making legacy nix commands consistent as well, awesome!
  nix.nixPath = ["/etc/nix/path"];

  nixpkgs.config.allowUnfree = true;

  environment = {
    variables = {
      EDITOR = "nvim";
      BROWSER = "firefox";
      DEFAULT_BROWSER = "firefox";
      TERMINAL = "kitty";
      HYPRSHOT_DIR = "/home/peenar/screenshots/";
    };
    etc =
      lib.mapAttrs'
      (name: value: {
        name = "nix/path/${name}";
        value.source = value.flake;
      })
      config.nix.registry;
  };

  nix.gc.automatic = true;
  nix.settings = {
    experimental-features = ["nix-command" "flakes"];
    auto-optimise-store = true;
    # Prebuilt XRT / FastFlowLM / Lemonade for nix-amd-ai (llm/lemonade.nix).
    # Must live here, not in the flake's nixConfig: that is ignored for
    # non-trusted users and everything would build from source.
    substituters = ["https://nix-amd-ai.cachix.org"];
    trusted-public-keys = ["nix-amd-ai.cachix.org-1:F4OU4vw/lV2oiG6SBHZ+nqjl4EFJuqI4X9A7pvaBmhQ="];
  };

  networking = {
    useDHCP = lib.mkDefault true;
    hostName = "strix";
    networkmanager.enable = true;
    firewall.extraCommands = ''
      iptables -I INPUT -m pkttype --pkt-type multicast -j ACCEPT
      iptables -A INPUT -m pkttype --pkt-type multicast -j ACCEPT
      iptables -I INPUT -p udp -m udp --match multiport --dports 1990,2021 -j ACCEPT
    '';
    # Lemonade (llm/lemonade.nix, API-key protected) and cognee (llm/cognee.nix,
    # password protected): wired LAN and the tailnet only; Wi-Fi and the second
    # NIC stay closed. 8000 is Lemonade's API, 9000 its realtime-transcription
    # WebSocket (voice calls), 8300 cognee.
    firewall.interfaces = {
      enp97s0.allowedTCPPorts = [8000 8300 9000];
      tailscale0.allowedTCPPorts = [8000 8300 9000];
    };
  };

  time.timeZone = "America/Los_Angeles";
  i18n.defaultLocale = "en_US.UTF-8";

  hardware = {
    bluetooth.enable = true;
  };

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # Keep mutable until the sops-managed password is confirmed working
  # (/run/secrets-for-users/user_password exists and sudo accepts it),
  # then flip to false.
  users.mutableUsers = true;

  users.users = {
    root.hashedPasswordFile = config.sops.secrets.user_password.path;
    peenar = {
      description = "nunya";
      hashedPasswordFile = config.sops.secrets.user_password.path;
      extraGroups = ["wheel" "docker" "networkmanager" "dialout" "video" "render"];
      isNormalUser = true;
      shell = pkgs.zsh;
    };
  };

  programs = {
    zsh.enable = true;
    hyprland = {
      enable = true;
      withUWSM = true;
      xwayland.enable = true;
      portalPackage = pkgs.xdg-desktop-portal-hyprland;
    };
  };

  services = {
    displayManager = {
      gdm = {
        enable = true;
        # The login screen would otherwise suspend the box after ~15-20 idle
        # minutes (e.g. after a reboot, before anyone logs in), taking
        # Lemonade (llm/lemonade.nix, starts at boot) offline. Inside the
        # Hyprland session hypridle only locks and blanks the screen.
        autoSuspend = false;
      };
      defaultSession = "hyprland";
    };

    tailscale.enable = true;

    syncthing = {
      enable = true;
      user = "peenar";
      dataDir = "/home/peenar/Documents";
      configDir = "/home/peenar/.config/syncthing";
    };

    avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
      # Answer for strix.local so LAN clients can reach Lemonade by name.
      settings.publish = {
        disable-publishing = false;
        publish-addresses = true;
      };
    };

    printing = {
      enable = true;
      drivers = [pkgs.brlaser];
    };

    xserver = {
      enable = true;
      videoDrivers = ["amdgpu"];
      xkb.layout = "us";
    };
  };

  virtualisation.docker.enable = true;

  # Disabled in favour of llama.cpp, now served by Lemonade (llm/lemonade.nix,
  # :8000): same Qwen4, ~2.6x faster decode on this box. Don't enable both at
  # once; together they need more than the 123 GB of unified memory.
  services.vllm-rocm = {
    enable = false;
    port = 8001; # :8000 belongs to Lemonade
    modelsDir = "/home/peenar/models";
    # Presets live in llm/vllm-presets.nix.
    #   qwen4-fp8     - Qwen4-35B-A3B FP8 (works on the nightly image, ~17 tok/s)
    #   qwen4-bf16    - Qwen4-35B-A3B BF16 (runs out of memory while loading)
    #   inkling2-mini - Inkling-2-Mini (vLLM refuses it on gfx1151/ROCm)
    preset = "qwen4-fp8";
  };

  # https://nixos.wiki/wiki/FAQ/When_do_I_update_stateVersion
  system.stateVersion = "26.11";
}
