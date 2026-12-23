defmodule DeviceClient do
  @moduledoc """
  Reads the sensor and drives the relay of a Shelly device.
  """

  alias Lorx.JsonClient

  @spec get_temp(String.t()) :: {:ok, float()} | {:error, term()}
  def get_temp(ip) do
    case JsonClient.get("http://#{ip}/rpc/Temperature.GetStatus?id=100") do
      {:ok, %{"tC" => temp}} when is_number(temp) -> {:ok, temp * 1.0}
      {:ok, _} -> {:error, :invalid_payload}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec get_status(String.t()) :: {:ok, :idle | :heating} | {:error, term()}
  def get_status(ip) do
    case JsonClient.get("http://#{ip}/rpc/Switch.GetStatus?id=0") do
      {:ok, %{"output" => true}} -> {:ok, :heating}
      {:ok, %{"output" => false}} -> {:ok, :idle}
      {:ok, _} -> {:error, :invalid_payload}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec switch_on(String.t()) :: {:ok, :heating} | {:error, term()}
  def switch_on(ip) do
    with {:ok, _} <- JsonClient.get("http://#{ip}/rpc/Switch.Set?id=0&on=true"),
         do: {:ok, :heating}
  end

  @spec switch_off(String.t()) :: {:ok, :idle} | {:error, term()}
  def switch_off(ip) do
    with {:ok, _} <- JsonClient.get("http://#{ip}/rpc/Switch.Set?id=0&on=false"),
         do: {:ok, :idle}
  end
end
