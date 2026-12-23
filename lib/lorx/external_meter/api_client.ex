defmodule Lorx.ExternalMeter.ApiClient do
  alias Lorx.JsonClient

  def get_temp(ip) do
    case JsonClient.get("http://#{ip}/temp") do
      {:ok, %{"temp" => temp}} when is_number(temp) -> {:ok, temp * 1.0}
      {:ok, _} -> {:error, :invalid_payload}
      {:error, reason} -> {:error, reason}
    end
  end
end
