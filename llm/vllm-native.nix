# EXPERIMENTAL: native nixpkgs vLLM built with ROCm for gfx1151.
#
# Disabled by default. Enabling it forces `pkgs-rocm` (see flake.nix), which
# rebuilds the ROCm stack + torch + vLLM from source for gfx1151. Expect a
# multi-hour build and, depending on nixpkgs, incomplete gfx1151 support.
# Runs on a different port than the container so both can coexist.
#
# Status (2026-12, nixpkgs-unstable): evaluation fails because
# `composable_kernel-gfx1151` is marked broken. Re-check after flake updates;
# forcing it via problems.handlers is possible but unlikely to build.
{
  config,
  lib,
  pkgs-rocm,
  ...
}: let
  cfg = config.services.vllm-native;
in {
  options.services.vllm-native = {
    enable = lib.mkEnableOption "native (nixpkgs) vLLM with ROCm";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs-rocm.python3Packages.vllm;
      defaultText = lib.literalExpression "pkgs-rocm.python3Packages.vllm";
    };

    model = lib.mkOption {
      type = lib.types.str;
      default = "Qwen/Qwen3-30B-A3B-Instruct-2507";
    };

    listenAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8001;
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = ["--gpu-memory-utilization" "0.85" "--max-model-len" "32768"];
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.vllm-native = {
      description = "vLLM (native, ROCm)";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target"];
      wants = ["network-online.target"];

      environment = {
        HF_HOME = "/var/lib/vllm-native/hf";
        HSA_OVERRIDE_GFX_VERSION = "11.5.1";
        PYTORCH_ROCM_ARCH = "gfx1151";
      };

      serviceConfig = {
        ExecStart = lib.escapeShellArgs ([
            "${cfg.package}/bin/vllm"
            "serve"
            cfg.model
            "--host"
            cfg.listenAddress
            "--port"
            (toString cfg.port)
          ]
          ++ cfg.extraArgs);
        EnvironmentFile = config.sops.templates."vllm.env".path;
        DynamicUser = true;
        SupplementaryGroups = ["video" "render"];
        StateDirectory = "vllm-native";
        DeviceAllow = ["/dev/kfd rw" "/dev/dri rw"];
        PrivateDevices = false;
        Restart = "on-failure";
        TimeoutStartSec = "infinity";
      };
    };
  };
}
