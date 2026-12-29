# Lemonade (AMD's local AI server) from github:noamsto/nix-amd-ai: one
# OpenAI-compatible endpoint on port 8000 for GPU and NPU models, routed on
# the request's "model" field. Replaces the llama.cpp router
# (llm/llama-cpp.nix, see git history); same port and model names.
#
#   qwen4-35b-a3b    -> ~/models/Qwen4-35B-A3B-GGUF  (iGPU, Vulkan llama.cpp)
#   inkling-2-mini   -> ~/models/Inkling-2-Mini-GGUF (iGPU, Vulkan llama.cpp)
#   llama3.2-1b-FLM  -> NPU via FastFlowLM (pulled into ~/.cache by lemond-models)
#
# Voice (Lemonade Mobile's call button): whisper-v3-turbo-FLM (NPU) transcribes
# over the realtime WebSocket (:9000/realtime), kokoro-v1 (CPU; Lemonade has no
# NPU TTS) speaks via /v1/audio/speech. whisper.cpp's NPU backend is Windows-only.
#
# The GPU models are read in place from ~/models (extra_models_dir) and show
# up as extra.<name>; the short names above are lemonade aliases set by
# lemond-init. They load on first request, not at boot, and aren't pinned.
#
# Reachable on loopback, the LAN (enp97s0) and Tailscale (tailscale0); the
# firewall opens :8000 on those two interfaces only (configuration.nix):
#   http://127.0.0.1:8000/v1   http://strix.local:8000/v1
#   http://192.168.88.253:8000/v1   http://strix.tail7383a.ts.net:8000/v1
# Every request needs a Bearer key (sops, secrets.nix):
#   /run/secrets/lemonade_api_key        /v1/* inference + model listing
#   /run/secrets/lemonade_admin_api_key  also /internal/* and backend args
#   curl -H "Authorization: Bearer $(</run/secrets/lemonade_api_key)" \
#     http://strix.local:8000/v1/models
#
# Web UI: same URLs without /v1.   CLI: lemonade list | status | load <model>
# (a zsh wrapper hands the CLI the admin key).
# Units: lemond (server), lemond-models (NPU model pull), lemond-init
# Logs:  journalctl -u lemond -f
{
  config,
  inputs,
  system,
  lib,
  ...
}: let
  port = 8000;
  # The lemonade CLI defaults to localhost:13305 and only finds another port
  # through lemond's network discovery, which isn't up yet right after start.
  # Point every CLI user (helper units and interactive shells) at it.
  cliEnv = {
    LEMONADE_HOST = "127.0.0.1";
    LEMONADE_PORT = toString port;
  };

  # Both keys as env vars; lemond enforces them, the CLI sends them.
  keysEnvFile = config.sops.templates."lemonade.env".path;

  # extra.<name> IDs lemonade assigns to ~/models (folder names, see
  # `lemonade list`), and the short names clients use.
  aliases = {
    "qwen4-35b-a3b" = "extra.Qwen4-35B-A3B-GGUF";
    "inkling-2-mini" = "extra.Inkling-2-Mini-GGUF";
  };

  # Shared llama-server flags: 4 concurrent requests per model (subagents),
  # one KV cache shared between them.
  gpuArgs = "--parallel 4 --kv-unified";
in {
  imports = [inputs.nix-amd-ai.nixosModules.default];

  hardware.amd-npu = {
    enable = true;
    gpuTarget = "gfx1151";

    enableNPU = true; # XRT + amdxdna udev/memlock; needs the IOMMU (iommu=pt)
    enableFastFlowLM = true; # NPU LLM runtime (unfree kernels, non-commercial OK)

    enableLemonade = true;
    enableVulkan = true;
    enableROCm = false; # Vulkan decoded faster on this box
    enableImageGen = false;
    # Our upstream llama.cpp (flake input) instead of nix-amd-ai's pinned build:
    # newer model support, and the same binary the benchmarks ran on.
    llamaCppVulkanPackage = inputs.llama-cpp.packages.${system}.vulkan;

    lemonade = {
      user = "peenar";
      # All interfaces; the firewall decides which networks get in. The
      # llama-server backends lemond spawns stay on 127.0.0.1.
      host = "0.0.0.0";
      inherit port;
      desktopApp.enable = false; # the web UI on :8000 is enough

      # Origins whose browsers may use the web UI / API (loopback is always
      # allowed). Non-browser clients send no Origin and aren't affected.
      allowedOrigins = [
        "http://192.168.88.253:${toString port}"
        "http://strix.local:${toString port}"
        "http://100.118.54.126:${toString port}"
        "http://strix:${toString port}"
        "http://strix.tail7383a.ts.net:${toString port}"
      ];

      settings = {
        extra_models_dir = "/home/peenar/models";
        llamacpp.backend = "vulkan";
        max_loaded_models = -1; # both GPU models and the NPU model resident
        # Default "auto" is OS-assigned; pinned so the firewall rule for it
        # (configuration.nix) stays valid. Lemonade Mobile dials it first.
        websocket_port = 9000;
      };

      # Qwen3-Embedding: cognee's embeddings (llm/cognee.nix).
      models = ["llama3.2-1b-FLM" "whisper-v3-turbo-FLM" "kokoro-v1" "Qwen3-Embedding-0.6B-GGUF"];

      # Keys are lemonade's canonical IDs (`lemonade list`). Values carried
      # over from the old llama.cpp presets. mmproj files attach automatically.
      recipeOptions = {
        ${aliases."qwen4-35b-a3b"} = {
          # Explicit false: recipe_options.json merges keys, so dropping one
          # would leave the old pin in place.
          pinned = false;
          ctx_size = 131072;
          # model card, thinking mode
          llamacpp_args = "${gpuArgs} --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0";
        };
        ${aliases."inkling-2-mini"} = {
          pinned = false;
          ctx_size = 131072;
          # generation_config.json: temperature 1.0, no truncation
          llamacpp_args = "${gpuArgs} --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.0";
        };
        # Pulled from Hugging Face (AtomicChat), used by the iOS app's chats and cognee.
        # ~63 GB at 1M ctx: doesn't fit next to both models above at 128k.
        "user.Qwen4-35B-A3B-Uncensored-GGUF-Q8_0".ctx_size = 1048576;
      };
    };
  };

  # sops-nix decrypts in an activation script, which runs before units are
  # (re)started, so the env file exists by the time these start.
  systemd.services.lemond.serviceConfig.EnvironmentFile = keysEnvFile;
  # The module's NPU model puller runs the CLI too.
  systemd.services.lemond-models = {
    environment = cliEnv;
    serviceConfig.EnvironmentFile = keysEnvFile;
  };

  environment.sessionVariables = cliEnv;
  # Interactive CLI: read the admin key per call instead of exporting it into
  # every process of the session.
  programs.zsh.interactiveShellInit = ''
    lemonade() {
      LEMONADE_ADMIN_API_KEY="$(<${config.sops.secrets.lemonade_admin_api_key.path})" command lemonade "$@"
    }
  '';

  # Keep the old model names working and preload the NPU whisper. Type=simple
  # so nixos-rebuild doesn't wait for the load. Aliases persist in
  # ~/.cache/lemonade, so each one is replaced rather than added. Aliases are
  # /internal/*, so this needs the admin key.
  systemd.services.lemond-init = {
    description = "Lemonade model aliases and preload";
    after = ["lemond.service"];
    requires = ["lemond.service"];
    wantedBy = ["multi-user.target"];
    path = ["/run/current-system/sw"];
    environment = cliEnv;
    serviceConfig = {
      Type = "simple";
      User = "peenar";
      Restart = "no";
      EnvironmentFile = keysEnvFile;
    };
    script = ''
      for _ in $(seq 60); do
        lemonade status >/dev/null 2>&1 && break
        sleep 2
      done

      rc=0
      ${lib.concatStrings (lib.mapAttrsToList (alias: target: ''
          lemonade alias remove ${alias} >/dev/null 2>&1 || true
          lemonade alias add ${alias} ${target} || rc=1
        '')
        aliases)}
      # The realtime WebSocket errors instead of loading its ASR model on demand.
      lemonade load whisper-v3-turbo-FLM || rc=1
      exit $rc
    '';
  };
}
