defmodule LorxWeb.Api.CurrentController do
  use LorxWeb, :controller
  alias Lorx.Device

  def index(conn, _params) do
    devices =
      Enum.map(Device.list_snapshots(), fn device ->
        %{room_name: device.name, temp: device.temp, status: status(device)}
      end)

    json(conn, devices)
  end

  defp status(%{error: nil, status: status}), do: to_string(status)
  defp status(_unreadable_device), do: "error"
end
