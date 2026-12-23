defmodule Lorx.FakeDeviceAdapter do
  @moduledoc """
  Tesla adapter that simulates devices without using the network.

  The host selects the behaviour; any host not listed here is a healthy device.
  Unknown paths raise, so a new endpoint has to be stubbed explicitly.
  """

  @behaviour Tesla.Adapter

  @impl true
  def call(env, _opts) do
    %URI{host: host, path: path} = URI.parse(env.url)
    respond(host, path, env)
  end

  defp respond("refused.test", _path, _env), do: {:error, :econnrefused}
  defp respond("timeout.test", _path, _env), do: {:error, :timeout}
  defp respond("http-500.test", _path, env), do: reply(env, 500, "{}")
  defp respond("invalid-json.test", _path, env), do: reply(env, 200, "<html>")
  defp respond("not-an-object.test", _path, env), do: reply(env, 200, "[]")

  defp respond("null-temp.test", "/rpc/Temperature.GetStatus", env),
    do: reply(env, 200, ~s({"id":100,"tC":null}))

  defp respond("slow.test", path, env) do
    Process.sleep(700)
    respond("healthy.test", path, env)
  end

  defp respond(_host, path, env), do: reply(env, 200, Jason.encode!(body(path)))

  defp reply(env, status, body), do: {:ok, %{env | status: status, body: body}}

  defp body("/rpc/Temperature.GetStatus"), do: %{id: 100, tC: 20.5}
  defp body("/rpc/Switch.GetStatus"), do: %{id: 0, output: false}
  defp body("/rpc/Switch.Set"), do: %{was_on: false}

  defp body("/rpc/EM1.GetStatus"),
    do: %{pf: 1.0, act_power: 500.0, voltage: 230.0, current: 2.2}
end
