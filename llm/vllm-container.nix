# vLLM (ROCm, gfx1151) running as a systemd-managed docker container.
# OpenAI-compatible API on http://<listenAddress>:<port>/v1
#
# Service: docker-vllm.service   Logs: journalctl -u docker-vllm -f
{
  config,
  lib,
  ...
}: let
  cfg = config.services.vllm-rocm;
  presets = import ./vllm-presets.nix;
in {
  options.services.vllm-rocm = {
    enable = lib.mkEnableOption "vLLM on ROCm (Strix Halo) in a container";

    preset = lib.mkOption {
      type = lib.types.nullOr (lib.types.enum (builtins.attrNames presets));
      default = null;
      description = ''
        Model preset from llm/vllm-presets.nix. Sets image, model,
        servedModelName, gpuMemoryUtilization, maxModelLen and extraArgs
        (all with mkDefault, so they can still be overridden).
      '';
    };

    modelsDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/home/peenar/models";
      description = "Host directory of pre-downloaded models, mounted read-only at /models.";
    };

    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {};
      description = "Extra environment variables for the container.";
    };

    useHfToken = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Pass HF_TOKEN from the sops template "vllm.env". Requires the sops
        host key to be set up (see secrets.nix); not needed for ungated models.
      '';
    };

    image = lib.mkOption {
      type = lib.types.str;
      # Community Strix Halo build (TheRock ROCm wheels, gfx1151).
      # https://github.com/kyuz0/amd-strix-halo-vllm-toolboxes
      default = "docker.io/kyuz0/vllm-therock-gfx1151:20261102-152517@sha256:f8a7433d662b37b200ca19996d4013288071341ad514e66de69ea4871cfa3966";
      description = "Container image providing a gfx1151-capable vLLM.";
    };

    model = lib.mkOption {
      type = lib.types.str;
      default = "Qwen/Qwen3-30B-A3B-Instruct-2507";
      description = "Hugging Face model id (or path inside the container) to serve.";
    };

    servedModelName = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Name exposed via the API (defaults to the model id).";
    };

    listenAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Host address the API port is published on.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8000;
    };

    gpuMemoryUtilization = lib.mkOption {
      type = lib.types.float;
      default = 0.85;
      description = "Fraction of GPU-visible (GTT) memory vLLM may claim.";
    };

    maxModelLen = lib.mkOption {
      type = lib.types.int;
      default = 32768;
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["--enable-auto-tool-choice" "--tool-call-parser" "hermes"];
      description = "Extra arguments passed to `vllm serve`.";
    };

    cacheDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/vllm/hf-cache";
      description = "Host directory for the Hugging Face model cache.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.vllm-rocm = let
      p = presets.${cfg.preset};
    in
      lib.mkIf (cfg.preset != null) {
        image = lib.mkDefault p.image;
        model = lib.mkDefault p.model;
        servedModelName = lib.mkDefault (p.servedModelName or null);
        gpuMemoryUtilization = lib.mkDefault p.gpuMemoryUtilization;
        maxModelLen = lib.mkDefault p.maxModelLen;
        extraArgs = lib.mkDefault (p.extraArgs or []);
        environment = lib.mkDefault (p.environment or {});
      };

    virtualisation.docker.enable = true;
    virtualisation.oci-containers.backend = "docker";

    systemd.tmpfiles.rules = [
      "d /var/lib/vllm 0750 root root -"
      "d ${cfg.cacheDir} 0750 root root -"
    ];

    virtualisation.oci-containers.containers.vllm = {
      image = cfg.image;
      entrypoint = "vllm";
      cmd =
        [
          "serve"
          cfg.model
          "--host"
          "0.0.0.0"
          "--port"
          "8000"
          "--gpu-memory-utilization"
          (toString cfg.gpuMemoryUtilization)
          "--max-model-len"
          (toString cfg.maxModelLen)
        ]
        ++ lib.optionals (cfg.servedModelName != null) ["--served-model-name" cfg.servedModelName]
        ++ cfg.extraArgs;

      ports = ["${cfg.listenAddress}:${toString cfg.port}:8000"];
      volumes =
        ["${cfg.cacheDir}:/root/.cache/huggingface"]
        ++ lib.optional (cfg.modelsDir != null) "${cfg.modelsDir}:/models:ro";
      environment = cfg.environment;
      environmentFiles = lib.optional cfg.useHfToken config.sops.templates."vllm.env".path;

      extraOptions = [
        "--device=/dev/kfd"
        "--device=/dev/dri"
        # Numeric GIDs: not every image defines a "render" group.
        "--group-add=${toString config.users.groups.video.gid}"
        "--group-add=${toString config.users.groups.render.gid}"
        "--ipc=host"
        "--security-opt=seccomp=unconfined"
        "--cap-add=SYS_PTRACE"
      ];
    };

    # Model downloads can take a long time on first start.
    systemd.services.docker-vllm.serviceConfig.TimeoutStartSec = lib.mkForce "infinity";
  };
}
