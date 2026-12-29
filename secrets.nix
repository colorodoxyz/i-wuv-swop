# sops-nix secrets. Edit values with:  sops secrets/secrets.yaml
# Recipients are configured in .sops.yaml (host key + personal key).
{config, ...}: {
  sops = {
    defaultSopsFile = ./secrets/secrets.yaml;
    defaultSopsFormat = "yaml";

    # Host decryption key. Create once with:
    #   sudo mkdir -p /var/lib/sops-nix && sudo age-keygen -o /var/lib/sops-nix/key.txt
    age.keyFile = "/var/lib/sops-nix/key.txt";
    age.sshKeyPaths = [];
    gnupg.sshKeyPaths = [];

    secrets = {
      # yescrypt hash, generate with: mkpasswd -m yescrypt
      user_password.neededForUsers = true;

      pia_user = {};
      pia_pass = {};

      hf_token = {};

      # Lemonade API keys (llm/lemonade.nix): 32 random bytes each, hex.
      # Readable by peenar so local scripts/agents can send them as a
      # Bearer token; the regular key serves /v1/*, the admin key also
      # /internal/* (config, aliases) and backend-argument overrides.
      lemonade_api_key = {
        owner = "peenar";
        mode = "0400";
      };
      lemonade_admin_api_key = {
        owner = "peenar";
        mode = "0400";
      };

      # cognee's default_user@example.com password (llm/cognee.nix): 32
      # random bytes, hex. Readable by peenar to sign in to the API.
      cognee_default_password = {
        owner = "peenar";
        mode = "0400";
      };
    };

    templates."vllm.env".content = ''
      HF_TOKEN=${config.sops.placeholder.hf_token}
    '';

    # EnvironmentFile for lemond and its helper units; systemd reads it as
    # root before dropping to the service user.
    templates."lemonade.env" = {
      mode = "0400";
      content = ''
        LEMONADE_API_KEY=${config.sops.placeholder.lemonade_api_key}
        LEMONADE_ADMIN_API_KEY=${config.sops.placeholder.lemonade_admin_api_key}
      '';
    };

    # EnvironmentFile for the cognee container: the regular Lemonade key for
    # its LLM and embedding calls, and its sign-in password.
    templates."cognee.env" = {
      mode = "0400";
      content = ''
        LLM_API_KEY=${config.sops.placeholder.lemonade_api_key}
        EMBEDDING_API_KEY=${config.sops.placeholder.lemonade_api_key}
        DEFAULT_USER_PASSWORD=${config.sops.placeholder.cognee_default_password}
      '';
    };
  };
}
