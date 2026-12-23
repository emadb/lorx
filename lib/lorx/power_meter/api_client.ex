defmodule Lorx.PowerMeter.ApiClient do
  @moduledoc """
  Reads the Shelly power meter and drives its alarm relay.
  """

  alias Lorx.JsonClient

  def get_consumption(ip) do
    case JsonClient.get("http://#{ip}/rpc/EM1.GetStatus?id=0") do
      {:ok, %{"act_power" => power, "current" => current}}
      when is_number(power) and is_number(current) ->
        {:ok, %{act_power: power * 1.0, current: current * 1.0}}

      {:ok, _} ->
        {:error, :invalid_payload}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def set_alarm(ip), do: switch(ip, true)
  def unset_alarm(ip), do: switch(ip, false)

  defp switch(ip, on?) do
    with {:ok, _} <- JsonClient.get("http://#{ip}/rpc/Switch.Set?id=0&on=#{on?}"), do: :ok
  end
end
