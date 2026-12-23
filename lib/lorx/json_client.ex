defmodule Lorx.JsonClient do
  @moduledoc """
  Reads JSON objects from the devices on the local network.

  Every expected failure is returned as `{:error, reason}`, so callers never have
  to deal with exceptions caused by a faulty device.
  """

  @timeout 2_000

  # In passive mode late TCP messages cannot reach the mailbox of the calling process.
  @adapter_opts [timeout: @timeout, transport_opts: [timeout: @timeout], mode: :passive]

  @spec get(String.t()) :: {:ok, map()} | {:error, term()}
  def get(url) do
    with {:ok, _uri} <- validate(url),
         {:ok, %Tesla.Env{status: 200, body: body}} <-
           Tesla.get(url, opts: [adapter: @adapter_opts]),
         {:ok, %{} = json} <- Jason.decode(body) do
      {:ok, json}
    else
      {:ok, %Tesla.Env{status: status}} -> {:error, {:http_status, status}}
      {:ok, _not_an_object} -> {:error, :invalid_payload}
      {:error, %Jason.DecodeError{}} -> {:error, :invalid_json}
      {:error, reason} -> {:error, reason}
    end
  end

  # Device addresses are typed by the user and may not form a valid URL.
  defp validate(url) do
    case URI.new(url) do
      {:ok, %URI{host: host} = uri} when host not in [nil, ""] -> {:ok, uri}
      _ -> {:error, :invalid_address}
    end
  end
end
