# OpenCode on the local Lemonade server (llm/lemonade.nix), over loopback.
# Shell commands run in a bubblewrap sandbox. Commands that no rule below allows
# or denies are judged by d3-flash, a decision model on the GPU: about 35 s each.
# It asks when unsure. Of 158 test cases it approved none it should not have;
# gpt-oss-sg-20b-FLM on the NPU approved 4 of 7 dangerous ones in a smaller run.
#
# The sandbox has no network. To allow it for one session:
#   OPENCODE_SANDBOX_NET=1 opencode --standalone
{
  lib,
  pkgs,
  ...
}: let
  rule = action: effect: resource: {inherit action effect resource;};
  rules = action: effect: map (rule action effect);

  reviewModel = "vllm-d3-flash-GGUF"; # registered in llm/lemonade.nix

  # OpenCode checks permissions on the raw command, then runs it with this shell.
  # Sandbox plugins rewrite the command before the check, so deny rules stop
  # matching, and they miss automations. If bwrap fails, nothing runs.
  # Must be named bash: OpenCode picks its command parser by the shell's name.
  sandboxShell = pkgs.writeShellScriptBin "bash" ''
    set -eu
    dir=$(pwd -P)
    root=$(${pkgs.git}/bin/git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir")
    if [ "$root" = / ] || [[ "$HOME/" == "$root/"* ]]; then
      echo "sandbox: refusing to make $root writable, start OpenCode in a project folder" >&2
      exit 126
    fi

    # /run and the home folder start empty: that hides sops secrets, the docker
    # and D-Bus sockets, SSH and age keys, browser profiles and OpenCode's config.
    args=(
      --die-with-parent --unshare-pid --unshare-ipc
      --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp
      --tmpfs /run
      --ro-bind-try /run/current-system /run/current-system
      --ro-bind-try /run/opengl-driver /run/opengl-driver
      --ro-bind-try /run/nscd /run/nscd
      --tmpfs "$HOME"
      --ro-bind-try "$HOME/.config/git" "$HOME/.config/git"
      --bind "$root" "$root"
    )
    # Files that would later run outside the sandbox, as you.
    for f in .git/hooks .git/config .envrc .opencode opencode.json opencode.jsonc; do
      if [ -e "$root/$f" ]; then args+=(--ro-bind "$root/$f" "$root/$f"); fi
    done
    if [ "''${OPENCODE_SANDBOX_NET:-0}" = 1 ]; then
      args+=(--ro-bind-try /run/systemd/resolve /run/systemd/resolve)
    else
      args+=(--unshare-net)
    fi
    exec ${pkgs.bubblewrap}/bin/bwrap "''${args[@]}" --chdir "$dir" ${pkgs.bashInteractive}/bin/bash "$@"
  '';

  # OpenCode's file tools run outside the sandbox, so these need rules too.
  secretPaths = ["/run/secrets*" "~/.config/sops/*" "~/.ssh/*" "~/.claude/*"];
  # Editing these could run code outside the sandbox later.
  trustedFiles = [".git/*" ".envrc" ".opencode/*" "opencode.json*"];

  # Uses the plugin's built-in policy, which is what the tests above ran with.
  reviewer = {
    model = "lemonade/${reviewModel}";
    # Address and key come from providers.lemonade below.
    systemOneProvider = {
      providerID = "lemonade";
      modelIDs = [reviewModel];
    };
    timeoutMs = 180000;
    enforcementMode = "enforce";
    escalationMode = "manual";
    # The model rereads the whole prompt for each of 15 questions, so keep it short.
    maxContextChars = 8000;
    maxPartChars = 2000;
    maxEnrichmentChars = 4000;
    maxIntentChars = 4000;
  };
in {
  programs.opencode = {
    enable = true;
    package = null; # installed in packages.nix
    settings = {
      model = "lemonade/Qwen4-35B-A3B-Uncensored-GGUF-Q8_0";

      # On the NPU, so naming a session doesn't take Qwen4's only slot. OpenCode
      # falls back to the main model if this one fails.
      agents.title.model = "lemonade/llama3.2-1b-FLM";

      # Local models only: OpenCode also offers free cloud models by default.
      policies = [
        (rule "provider.use" "deny" "*")
        (rule "provider.use" "allow" "lemonade")
      ];

      providers.lemonade = {
        name = "Lemonade";
        package = "@opencode/ai/providers/openai-compatible";
        settings = {
          baseURL = "http://127.0.0.1:8000/v1";
          apiKey = "{file:/run/secrets/lemonade_api_key}";
        };
        models = {
          "Qwen4-35B-A3B-Uncensored-GGUF-Q8_0" = {
            capabilities = {
              tools = true;
              input = ["text" "image"];
              output = ["text"];
            };
            # Lemonade loads it with 1M; compact earlier, long prompts are slow.
            limit = {
              context = 262144;
              output = 32768;
            };
          };
          "llama3.2-1b-FLM" = {
            capabilities = {
              tools = false;
              input = ["text"];
              output = ["text"];
            };
            # Same as ctx_size in llm/lemonade.nix.
            limit = {
              context = 8192;
              output = 1024;
            };
          };
        };
      };

      shell = "${sandboxShell}/bin/bash";

      plugins = [{package = "@noppu-labs/opencode-permission-reviewer@3.13.0";}];

      # The last matching rule wins.
      permissions =
        [
          (rule "shell" "ask" "*")
          (rule "external_directory" "ask" "*")
          (rule "external_directory" "allow" "/nix/store/*")
        ]
        # Safe without a review because of the sandbox: project-only, no network.
        # A trailing " *" also matches the command without arguments.
        ++ rules "shell" "allow" [
          "git status *"
          "git diff *"
          "git log *"
          "git show *"
          "jj status *"
          "jj log *"
          "jj diff *"
          "jj show *"
          "ls *"
          "rg *"
          "grep *"
          "cat *"
          "head *"
          "tail *"
          "wc *"
          "nix eval *"
          "cargo check *"
          "cargo build *"
          "cargo test *"
          "npm test *"
          "pytest *"
        ]
        ++ rules "shell" "deny" [
          "sudo *"
          "jj commit *"
          "jj new *"
          "jj edit *"
          "jj describe *"
          "jj git push *"
          "git commit *"
          "git push *"
          "git reset --hard *"
          "git clean *"
          "nixos-rebuild *"
          "docker *"
          "npm publish *"
          "cargo publish *"
        ]
        ++ rules "read" "deny" secretPaths
        ++ rules "edit" "deny" (secretPaths ++ trustedFiles);
    };
  };

  programs.opencode.context = ''
    Shell commands run in a sandbox. Only the project folder is writable. There is no network, the home folder is empty, and /tmp is wiped after every command.
    If a command is refused or the sandbox blocks it, stop and tell the user. Do not look for another way to run it.
  '';

  # A real file, not a link into the store: the reviewer plugin refuses to open
  # symlinks. Changes made in its menu are overwritten on each activation.
  home.activation.opencodePermissionReviewer = lib.hm.dag.entryAfter ["writeBoundary"] ''
    run install -Dm600 ${pkgs.writeText "permission-reviewer.json" (builtins.toJSON reviewer)} \
      "$HOME/.config/opencode/permission-reviewer.jsonc"
  '';
}
