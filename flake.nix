{
  description = "";

  inputs = {
    nixpkgs = {
      url = "github:nixos/nixpkgs?ref=nixos-26.11";
    };

    nixpkgs-unstable = {
      url = "github:nixos/nixpkgs?ref=nixos-unstable";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    cc = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    opencode = {
      url = "github:anomalyco/opencode";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # llama.cpp straight from upstream (nixpkgs lags behind new model support).
    llama-cpp = {
      url = "github:ggml-org/llama.cpp";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # AMD NPU (XRT + FastFlowLM) and the Lemonade server (llm/lemonade.nix).
    # No nixpkgs follows: it builds against its own pin so its Cachix
    # (nix.settings in configuration.nix) has the outputs.
    nix-amd-ai.url = "github:noamsto/nix-amd-ai";
  };

  outputs = inputs @ {
    nixpkgs,
    nixpkgs-unstable,
    sops-nix,
    home-manager,
    cc,
    opencode,
    ...
  }: {
    nixosConfigurations = {
      strix = nixpkgs.lib.nixosSystem rec {
        system = "x86_64-linux";

        specialArgs = {
          inherit inputs system;

          pkgs-unstable = import nixpkgs-unstable {
            inherit system;
            config.allowUnfree = true;
          };

          # ROCm-enabled package set, only forced when the native vLLM
          # module (llm/vllm-native.nix) is enabled. Targets Strix Halo (gfx1151).
          pkgs-rocm = import nixpkgs-unstable {
            inherit system;
            config = {
              allowUnfree = true;
              rocmSupport = true;
            };
            overlays = [
              (final: prev: {
                rocmPackages = prev.rocmPackages.overrideScope (rfinal: rprev: {
                  clr = rprev.clr.override {localGpuTargets = ["gfx1151"];};
                });
              })
            ];
          };
        };

        modules = [
          sops-nix.nixosModules.sops
          ./configuration.nix
          home-manager.nixosModules.home-manager
          {
            home-manager = {
              backupFileExtension = "hm-backup";
              useGlobalPkgs = true;
              useUserPackages = true;
              users.peenar = {...}: {
                imports = [
                  ./home-manager/home.nix
                  ./home-manager/waybar.nix
                  ./home-manager/strix-client.nix
                ];
                programs.strix-client = {
                  host = "127.0.0.1";
                  lemonadeKeyFile = "/run/secrets/lemonade_api_key";
                  cogneePasswordFile = "/run/secrets/cognee_default_password";
                };
              };
            };
          }
          (import ./overlays.nix {
            inherit cc opencode;
          })
        ];
      };
    };
  };
}
