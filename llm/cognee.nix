# cognee (github.com/topoteretes/cognee): graph + vector memory with
# add/cognify/search and remember/recall APIs, running on Lemonade's models:
#
#   LLM         Qwen4-35B-A3B-Uncensored-GGUF-Q8_0  (shared with the iOS app's chats)
#   embeddings  Qwen3-Embedding-0.6B-GGUF  (Lemonade, 1024 dims)
#
# API on http://127.0.0.1:8300 (loopback only; docs at /docs). Host
# networking, so the container reaches Lemonade on 127.0.0.1:8000 and binds
# loopback itself; no published ports or firewall rules.
#
# Auth is on: sign in as default_user@example.com with the password in
# /run/secrets/cognee_default_password (sops, secrets.nix):
#   POST /api/v1/auth/login  (form: username, password)  -> access_token
#   then  -H "Authorization: Bearer <token>"  on /api/v1/remember, /recall, ...
# The JWT secret is per process, so tokens stop working on restart: log in again.
#
# Storage: /var/lib/cognee (SQLite + LanceDB + Kuzu, file-based).
# Service: docker-cognee.service   Logs: journalctl -u docker-cognee -f
{config, ...}: let
  lemonade = "http://127.0.0.1:8000/v1";
in {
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
      HTTP_PORT = "8300"; # :8000 is Lemonade, which spawns backends on 8001+
      ENV = "prod"; # "local"/"dev" make the entrypoint run gunicorn --reload
      TELEMETRY_DISABLED = "1";
      HF_HOME = "/cognee-storage/hf"; # tokenizer cache survives restarts

      LLM_PROVIDER = "custom";
      LLM_MODEL = "openai/Qwen4-35B-A3B-Uncensored-GGUF-Q8_0";
      LLM_ENDPOINT = lemonade;
      LLM_MAX_CONCURRENT_REQUESTS = "1"; # Lemonade runs this model with --parallel 1

      EMBEDDING_PROVIDER = "openai_compatible";
      EMBEDDING_MODEL = "Qwen3-Embedding-0.6B-GGUF";
      EMBEDDING_ENDPOINT = lemonade;
      EMBEDDING_DIMENSIONS = "1024";
      # shortcut: 1.6.16's openai_compatible engine ignores HUGGINGFACE_TOKENIZER,
      # so chunk sizing falls back to TikToken (startup warning about
      # Qwen3-Embedding-0.6B-GGUF on Hugging Face). Set
      # HUGGINGFACE_TOKENIZER = "Qwen/Qwen3-Embedding-0.6B" once upstream passes it through.
    };
    # LLM_API_KEY / EMBEDDING_API_KEY (Lemonade key) and DEFAULT_USER_PASSWORD.
    environmentFiles = [config.sops.templates."cognee.env".path];
  };
}
