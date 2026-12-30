# cognee (github.com/topoteretes/cognee): graph + vector memory with
# add/cognify/search and remember/recall APIs, running on Lemonade's models:
#
#   LLM         Qwen4-35B-A3B-Uncensored-GGUF-Q8_0  (shared with the iOS app's chats)
#   embeddings  embed-gemma-300m-FLM  (Lemonade on the NPU, 768 dims)
#
# Everyday use, with the notes command (llm/notes.sh, which also runs on clients):
#   notes add FILE...     store files; indexing continues in the background
#   notes find "words"    matching passages (embeddings only)
#   notes ask "question"  answer written by Qwen4 from the stored notes
#   notes status          whether indexing is running, done or failed
#
# Changing the embedding model means adding every document again: vectors from
# different models can't be compared.
#
# API on port 8300 (docs at /docs), through nginx: loopback, the wired LAN and
# Tailscale; the firewall opens it on those two interfaces (configuration.nix).
# LAN traffic is plain HTTP. cognee itself listens on 127.0.0.1:8301 only. Host
# networking lets the container reach Lemonade on 127.0.0.1:8000.
#
# Auth is on: sign in as default_user@example.com with the password in
# /run/secrets/cognee_default_password (sops, secrets.nix):
#   POST /api/v1/auth/login  (form: username, password)  -> access_token
#   then  -H "Authorization: Bearer <token>"  on /api/v1/remember, /recall, ...
# The JWT secret is per process, so tokens stop working on restart: log in again.
#
# Storage: /var/lib/cognee (SQLite + LanceDB + Kuzu, file-based).
# Service: docker-cognee.service   Logs: journalctl -u docker-cognee -f
{
  config,
  pkgs,
  ...
}: let
  lemonade = "http://127.0.0.1:8000/v1";
  port = 8301; # Lemonade spawns its backends on 8001 and up

  notes = pkgs.writeShellApplication {
    name = "notes";
    runtimeInputs = [pkgs.curl pkgs.jq];
    text = builtins.readFile ./notes.sh;
  };
in {
  environment.systemPackages = [notes];

  services.nginx = {
    enable = true;
    virtualHosts.cognee = {
      listen = [{addr = "0.0.0.0"; port = 8300;}];
      # cognee lets anyone who reaches it sign up and use the models, and has no
      # setting to turn that off.
      locations."^~ /api/v1/auth/register".return = "403";
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        extraConfig = ''
          client_max_body_size 200m;
          proxy_read_timeout 10m;
        '';
      };
    };
  };

  virtualisation.oci-containers.backend = "docker";

  # The image runs as uid/gid 1000 (cognee), which is also peenar.
  systemd.tmpfiles.rules = ["d /var/lib/cognee 0750 1000 100 -"];

  virtualisation.oci-containers.containers.cognee = {
    image = "docker.io/cognee/cognee:1.6.16@sha256:33952ffc5a948e95dd7a514064fc1f0155d8e142dac7a310ee0a05e2530d78f8";
    extraOptions = ["--network=host"];
    # Image defaults SYSTEM_ROOT_DIRECTORY/DATA_ROOT_DIRECTORY under here.
    volumes = ["/var/lib/cognee:/cognee-storage"];
    environment = {
      BIND_ADDRESS = "127.0.0.1";
      HTTP_PORT = toString port;
      ENV = "prod"; # "local"/"dev" make the entrypoint run gunicorn --reload
      TELEMETRY_DISABLED = "1";
      HF_HOME = "/cognee-storage/hf"; # tokenizer cache survives restarts

      LLM_PROVIDER = "custom";
      LLM_MODEL = "openai/Qwen4-35B-A3B-Uncensored-GGUF-Q8_0";
      LLM_ENDPOINT = lemonade;
      # Without this, Qwen4 thinks at length about every piece of text it indexes.
      LLM_ARGS = builtins.toJSON {extra_body.chat_template_kwargs.enable_thinking = false;};
      # The check gives up after 30 s and fails the import, but Qwen4 takes about
      # 50 s to load when it isn't in memory yet.
      COGNEE_SKIP_CONNECTION_TEST = "true";
      LLM_MAX_CONCURRENT_REQUESTS = "1"; # Lemonade runs this model with --parallel 1

      EMBEDDING_PROVIDER = "openai_compatible";
      EMBEDDING_MODEL = "embed-gemma-300m-FLM";
      EMBEDDING_ENDPOINT = lemonade;
      EMBEDDING_DIMENSIONS = "768";
      # The model rejects input over 2048 tokens. cognee doesn't know its
      # tokenizer and counts with TikToken (startup warning), so stay well below.
      EMBEDDING_MAX_COMPLETION_TOKENS = "1024";
    };
    # LLM_API_KEY / EMBEDDING_API_KEY (Lemonade key) and DEFAULT_USER_PASSWORD.
    environmentFiles = [config.sops.templates."cognee.env".path];
  };
}
