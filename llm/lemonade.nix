# Lemonade (AMD's local AI server) from github:noamsto/nix-amd-ai: one
# OpenAI-compatible endpoint on port 8000 for GPU and NPU models, routed on
# the request's "model" field. Replaces the llama.cpp router
# (llm/llama-cpp.nix, see git history); same port.
#
#   Qwen4-35B-A3B-Uncensored-GGUF-Q8_0 -> Hugging Face cache (iGPU, Vulkan llama.cpp)
#   inkling-2-mini   -> ~/models/Inkling-2-Mini-GGUF (iGPU, Vulkan llama.cpp)
#   llama3.2-1b-FLM  -> NPU via FastFlowLM (pulled into ~/.config/flm by lemond-models);
#                       names OpenCode's sessions
#   embed-gemma-300m-FLM -> same; cognee's embeddings (llm/cognee.nix)
#   gpt-oss-sg-20b-FLM -> same; GPT-OSS-Safeguard, judges content against a policy
#   vllm-d3-flash-GGUF -> Hugging Face cache (iGPU); decision model that reviews
#                         OpenCode's commands (home-manager/strix-client.nix)
#
# Inkling is read in place from ~/models (extra_models_dir) and shows up as
# extra.<name>; its short name above is a lemonade alias set by lemond-init.
# All models load on first request, not at boot, and aren't pinned.
#
# Downloaded models that aren't declared here (whisper, kokoro, Flux, ...) stay
# listed, and load if a client asks for them by name. Voice calls in Lemonade
# Mobile need `lemonade load whisper-v3-turbo-FLM` first: the realtime WebSocket
# errors instead of loading its ASR model on demand.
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
  pkgs,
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
    "inkling-2-mini" = "extra.Inkling-2-Mini-GGUF";
  };

  # Shared llama-server flags: 4 concurrent requests per model (subagents),
  # one KV cache shared between them.
  gpuArgs = "--parallel 4 --kv-unified";

  # Updated MTP head for Qwen4, already in ~/models; linked into the Hugging Face
  # cache under the commit that cache's refs/main names.
  mtpHead = "mtp-Qwen4-35B-A3B-Q8_0.gguf";
  mtpSnapshots = "/home/peenar/.cache/huggingface/hub/models--ggml-org--Qwen4-35B-A3B-GGUF/snapshots";
  mtpSnapshot = "${mtpSnapshots}/a13293c9b6e09d4a3d767b3f5cad8e0b8491eb11";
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
        # Only the GGUFs listed here show up in Lemonade; ~/models holds others.
        # Link files, not folders: the scan doesn't follow directory symlinks.
        extra_models_dir = "${pkgs.linkFarm "lemonade-models" (lib.genAttrs [
          "Inkling-2-Mini-GGUF/Inkling-2-Mini-NVFP4.gguf"
          "Inkling-2-Mini-GGUF/mmproj-Inkling-2-Mini-Q8_0.gguf"
        ] (f: "/home/peenar/models/${f}"))}";
        llamacpp.backend = "vulkan";
        max_loaded_models = -1; # both GPU models and the NPU model resident
        # Default "auto" is OS-assigned; pinned so the firewall rule for it
        # (configuration.nix) stays valid. Lemonade Mobile dials it first.
        websocket_port = 9000;
      };

      models = ["llama3.2-1b-FLM" "gpt-oss-sg-20b-FLM" "embed-gemma-300m-FLM"];

      # Keys are lemonade's canonical IDs (`lemonade list`). Values carried
      # over from the old llama.cpp presets. mmproj files attach automatically.
      recipeOptions = {
        ${aliases."inkling-2-mini"} = {
          # Explicit false: recipe_options.json merges keys, so dropping one
          # would leave the old pin in place.
          pinned = false;
          ctx_size = 131072;
          # generation_config.json: temperature 1.0, no truncation
          llamacpp_args = "${gpuArgs} --temp 1.0 --top-p 1.0 --top-k 0 --min-p 0.0";
        };
        # Lemonade's automatic size is 131072, which takes 5.6 GiB instead of 2.7.
        "builtin.llama3.2-1b-FLM".ctx_size = 8192;
        # Pulled from Hugging Face (AtomicChat), used by the iOS app's chats and cognee.
        # ~63 GB at 1M ctx.
        "user.Qwen4-35B-A3B-Uncensored-GGUF-Q8_0" = {
          ctx_size = 1048576;
          # Drafting 2 with the updated head (customModels below) is fastest for
          # code: 68.8 t/s, vs 49.5 with MTP off. For prose, the GGUF's built-in
          # head at 1 is faster.
          llamacpp_args = "--spec-type draft-mtp --spec-draft-n-max 2";
        };
        # Decision models need the whole prompt in one physical batch (-ub), and
        # 4 questions run at once, so the context must hold 4 prompts.
        "user.vllm-d3-flash-GGUF" = {
          ctx_size = 65536;
          llamacpp_args = "--parallel 4 -b 16384 -ub 16384";
        };
      };

      customModels."vllm-d3-flash-GGUF" = {
        recipe = "llamacpp";
        checkpoints.main = "ggml-org/vllm-d3-flash-GGUF:vllm-d3-flash-Q8_0.gguf";
        labels = ["classification" "systemone"];
      };

      # This GGUF's built-in MTP head predates Qwen's 2026-12-07 update, so draft
      # with the updated one. Lemonade rejects -md in llamacpp_args and local
      # paths here; the tmpfiles link below puts our copy in its cache.
      customModels."Qwen4-35B-A3B-Uncensored-GGUF-Q8_0" = {
        recipe = "llamacpp";
        checkpoints = {
          main = "AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF:Q8_0";
          mmproj = "AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF:mmproj-Qwen4-35B-A3B-BF16.gguf";
          draft = "ggml-org/Qwen4-35B-A3B-GGUF:${mtpHead}";
        };
      };
    };
  };

  systemd.tmpfiles.rules = [
    "d ${mtpSnapshots} 0755 peenar users -"
    "d ${mtpSnapshot} 0755 peenar users -"
    "L ${mtpSnapshot}/${mtpHead} - peenar users - /home/peenar/models/Qwen4-35B-A3B-GGUF/${mtpHead}"
  ];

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

  # Keep the old model names working. Type=simple so nixos-rebuild doesn't wait
  # for lemond to answer. Aliases persist in ~/.cache/lemonade, so each one is
  # replaced rather than added. Aliases are /internal/*, so this needs the
  # admin key.
  systemd.services.lemond-init = {
    description = "Lemonade model aliases";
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
      exit $rc
    '';
  };
}
