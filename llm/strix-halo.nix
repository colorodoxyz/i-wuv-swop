# AMD Ryzen AI MAX+ 395 / Radeon 8060S (Strix Halo, gfx1151) tuning for
# running LLMs out of unified memory.
#
# Manual steps (BIOS):
#   - Set the UMA / "VRAM" carve-out to the minimum (512MB). The GPU then
#     allocates from GTT, whose size is controlled by the ttm limits below.
#   - Pick the BIOS's highest performance / TDP mode. This board exposes no
#     ACPI platform_profile to Linux, so it can't be set from NixOS.
#
# Kernel: 7.4 for AMD PerfOpt. With the iGPU in an IOMMU identity domain
# (iommu=pt), amdgpu turns off ATS/PRI/PASID on the GPU after init, so GPU
# memory access skips IOMMU translation: about the speed of amd_iommu=off,
# but the IOMMU stays on (the NPU works, interrupt remapping stays on).
# There's no Thunderbolt DMA protection either way: firmware doesn't mark the
# USB4 ports external-facing (thunderbolt domain*/iommu_dma_protection = 0).
# PCIe tunnels are gated only by the TB security level "user" (authorization).
# Check it's active: `lspci -vvv -s bd:00.0 | grep -E 'ATSCtl|PRICtl|PASIDCtl'`
# should show "Enable-", and
# /sys/bus/pci/devices/0000:bd:00.0/iommu_group/type should read "identity".
# If the rc misbehaves, boot the previous generation from the systemd-boot menu.
{pkgs, ...}: let
  # GTT limit in 4KiB pages. 27648000 pages ~= 105 GiB of the 128 GB,
  # leaving ~20 GiB for the OS and desktop.
  gttPages = "27648000";
in {
  # 7.4 is still a release candidate (final expected ~2026-12-20). Switch to
  # pkgs.linuxPackages_latest once 7.4 reaches nixos-26.11.
  boot.kernelPackages = pkgs.linuxPackages_testing;

  boot.kernelParams = [
    "ttm.pages_limit=${gttPages}"
    "ttm.page_pool_size=${gttPages}"
    # Identity domain for the iGPU, which PerfOpt requires (see header).
    # Measured here (llama-bench, Qwen4-35B-A3B Q8_0, Vulkan): 6.18 with
    # amd_iommu=off tg128 46.95 / pp512 1337; 7.4-rc6 with iommu=pt and
    # PerfOpt tg128 46.13 (-1.7%) / pp512 1331 (noise).
    # Fallback: "amd_iommu=off" for max speed, but it disables the NPU
    # (amdxdna) and interrupt remapping, and hardware.amd-npu
    # (llm/lemonade.nix) asserts against it.
    "iommu=pt"
    # If ROCm workloads (vLLM) hang with MES errors, add
    # "amdgpu.cwsr_enable=0" (ROCm/ROCm#5590). Not needed for Vulkan llama.cpp.
  ];

  hardware.graphics.enable = true;
  hardware.amdgpu.opencl.enable = true;

  environment.systemPackages = with pkgs; [
    rocmPackages.rocminfo
    rocmPackages.rocm-smi
    amdgpu_top
    nvtopPackages.amd
  ];
}
