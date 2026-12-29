# Model presets for services.vllm-rocm (llm/vllm-container.nix).
# Select one with:  services.vllm-rocm.preset = "<name>";
# Each field is applied with mkDefault, so it can be overridden per host.
#
# Weights live in services.vllm-rocm.modelsDir (mounted at /models, read-only),
# downloaded with e.g.:
#   nix shell nixpkgs#python3Packages.huggingface-hub -c \
#     hf download Qwen/Qwen4-35B-A3B-FP8 --local-dir /home/peenar/models/Qwen4-35B-A3B-FP8
# (These checkpoints were deleted on 2026-12-07 after moving to llama.cpp;
# download them again before re-enabling a preset.)
#
# Memory note (Strix Halo, 123 GB unified, ~105 GiB GTT): Qwen4 keeps its
# n-gram embedding table in host RAM (~20 GB FP8 / ~41 GB BF16), which comes
# out of the same physical memory as vLLM's GTT share. Keep
# gpuMemoryUtilization low enough that both fit.
let
  # Official vLLM ROCm images (gfx1151 is a supported target upstream).
  # nightly 2026-12-07: vLLM 0.35.0rc1.dev376+g899943466, ROCm 10.1, torch 2.14.
  nightlyImage = "docker.io/vllm/vllm-openai-rocm:nightly@sha256:ae33d5e7466ab2ca373570f3b81bf6555272dddf74b650e965611e435ea897a3";
  # Previously vllm/vllm-openai-rocm:qwen4 (2026-12-04, vLLM 0.35.0.dev0, ROCm 10.0):
  #   sha256:f0b1907a237ba8c7b62e537297ed8944944cb94c97496500107182318c57ad5a
  qwen4Image = nightlyImage;

  qwen4Args = [
    "--trust-remote-code" # tokenizer is tiktoken-based custom code
    "--enable-prefix-caching"
    "--enable-auto-tool-choice"
    "--tool-call-parser"
    "qwen4"
    "--reasoning-parser"
    "qwen4"
    # Each decode sequence needs a Mamba (GDN) cache block; the default of 256
    # exceeds what fits here. 32 is plenty for a single-user box.
    "--max-num-seqs"
    "32"
  ];
in {
  # Qwen/Qwen4-35B-A3B-FP8: block-scaled FP8 (128x128).
  # WORKS on the 2026-12-07 nightly image: 36.6 GiB weights, ~16.5 GiB KV
  # (~470k tokens), ~16.7 tok/s decode, reasoning + tool calls OK.
  # (The 2026-12-04 :qwen4 image hit HSA_STATUS_ERROR_MEMORY_FAULT in the
  # FP8 MoE kernel during warmup.)
  qwen4-fp8 = {
    image = qwen4Image;
    model = "/models/Qwen4-35B-A3B-FP8";
    servedModelName = "qwen4-35b-a3b";
    gpuMemoryUtilization = 0.70;
    maxModelLen = 32768;
    extraArgs = qwen4Args;
  };

  # Qwen/Qwen4-35B-A3B: BF16, ~73 GB on GPU + ~41 GB host n-gram table.
  # Tested 2026-12-07: ran the host out of memory while loading weights
  # (page cache + GTT copy + n-gram table > 123 GB) and was stopped.
  qwen4-bf16 = {
    image = qwen4Image;
    model = "/models/Qwen4-35B-A3B";
    servedModelName = "qwen4-35b-a3b";
    gpuMemoryUtilization = 0.72;
    maxModelLen = 16384;
    extraArgs = qwen4Args;
  };

  # thinkingmachines/Inkling-2-Mini: mixed NVFP4/MXFP8 (modelopt) checkpoint.
  # DOES NOT RUN on this machine. Tested 2026-12-07 with the nightly image:
  #   ValueError: Inkling2 on ROCm requires gfx942 (CDNA3, MI300 series) or
  #   gfx950 (CDNA4, MI350 series)
  # and vllm/models/inkling2/amd/model.py also rejects looped checkpoints
  # ("Looped Inkling2 checkpoints (Inkling 2 Mini) are not supported on ROCm"),
  # so converting the weights to BF16 would not help. Kept for when upstream
  # adds support.
  inkling2-mini = {
    image = nightlyImage;
    model = "/models/Inkling-2-Mini";
    servedModelName = "inkling-2-mini";
    gpuMemoryUtilization = 0.30;
    maxModelLen = 32768;
    extraArgs = [
      "--enable-auto-tool-choice"
      "--tool-call-parser"
      "inkling"
      "--reasoning-parser"
      "inkling"
    ];
  };
}
