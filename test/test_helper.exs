# Logs are shown only for failing tests.
ExUnit.start(capture_log: true)
Ecto.Adapters.SQL.Sandbox.mode(Lorx.Repo, :manual)
