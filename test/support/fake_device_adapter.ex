defmodule Lorx.FakeDeviceAdapter do
  @moduledoc """
  Tesla adapter that answers like healthy devices without using the network.

  Unknown paths raise, so a new endpoint has to be stubbed explicitly.
  """

  @behaviour Tesla.Adapter

  @impl true
  def call(env, _opts) do
    body = env.url |> URI.parse() |> Map.fetch!(:path) |> body()
    {:ok, %{env | status: 200, body: Jason.encode!(body)}}
  end

  defp body("/rpc/Temperature.GetStatus"), do: %{id: 100, tC: 20.5}
  defp body("/rpc/Switch.GetStatus"), do: %{id: 0, output: false}
  defp body("/rpc/Switch.Set"), do: %{was_on: false}

  defp body("/rpc/EM1.GetStatus"),
    do: %{pf: 1.0, act_power: 500.0, voltage: 230.0, current: 2.2}
end
