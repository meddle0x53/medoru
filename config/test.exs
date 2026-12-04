import Config

database_socket_dir = System.get_env("DATABASE_SOCKET_DIR", "/var/run/postgresql")

database_host =
  System.get_env("DATABASE_HOST") ||
    if File.exists?(Path.join(database_socket_dir, ".s.PGSQL.5432")) do
      nil
    else
      "localhost"
    end

database_config =
  [
    username: System.get_env("DATABASE_USER", "meddle"),
    password: System.get_env("DATABASE_PASSWORD"),
    database:
      System.get_env("DATABASE_NAME", "medoru_test#{System.get_env("MIX_TEST_PARTITION")}"),
    pool: Ecto.Adapters.SQL.Sandbox,
    # Keep pool size reasonable to avoid PostgreSQL connection limits.
    # Each async test needs a connection, so this limits concurrent tests.
    pool_size: 10
  ]

database_config =
  if database_host do
    Keyword.merge(database_config,
      hostname: database_host,
      port: String.to_integer(System.get_env("DATABASE_PORT", "5432"))
    )
  else
    Keyword.put(database_config, :socket_dir, database_socket_dir)
  end

# Configure your database
# Uses DATABASE_HOST when set. Otherwise, it uses the local Unix socket if it
# exists, falling back to localhost for the Docker Compose Postgres container.
config :medoru, Medoru.Repo, database_config

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :medoru, MedoruWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "vfqSXmecaYm+1rRT8GJItBx3yg0jThKqG0vwT5qJUFe5HJq/O6eTv3FNU3pEBoaS",
  server: false

# In test we don't send emails
config :medoru, Medoru.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# OpenAI configuration (mocked in tests)
config :medoru, :openai_api_key, nil
config :medoru, :openai_model, "gpt-4o-mini"
# Read-through ETS caching in Medoru.Grammar.ReadingConverter is disabled in
# tests so async tests inserting words/kanji don't see stale cache entries.
config :medoru, :cache_reading_converter, false
config :medoru, :openai_tts_model, "gpt-4o-mini-tts"
config :medoru, :openai_tts_voice, "shimmer"
config :medoru, :openai_tts_speed, 0.9
config :medoru, :openai_image_model, "gpt-image-2"

# Test VAPID keys (safe to share, only for test suite)
config :medoru, :vapid_details,
  subject: "mailto:admin@medoru.net",
  public_key:
    "BLxuja-129dN_6pVsAeAABXiRkPtOogAmAuM2pomg7RquL_sflksWO4rDUnngBF6xG26ZEiTMFkBc-p7h68MwOs",
  private_key: "HIGtxCi2gwAzBI2hjdZWHkPwnHHtWfv3RjKqmC6ovI0"
