import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :lorx, Lorx.Repo,
  username: "postgres",
  password: "postgres",
  hostname: System.get_env("DB_HOST", "localhost"),
  database: "lorx_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :lorx, LorxWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "thh4JxPvbqIjDhPJjy197DAszhV+V/8HOkBP5/8YUUTXhh0o9QWN5o+dws35tYko",
  server: false

# Never contact real devices from tests: every request made through Tesla is
# answered by an in-memory stub.
config :tesla, adapter: Lorx.FakeDeviceAdapter

config :lorx, :device,
  polling_interval: 900_000,
  saving_interval: 900_000,
  pm_ip: "power-meter.test",
  external_temp_ip: nil

# In test we don't send emails
config :lorx, Lorx.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true
