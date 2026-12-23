defmodule LorxWeb.LiveDashboard do
  use LorxWeb, :live_view
  alias Lorx.Device

  def mount(_params, _session, socket) do
    Phoenix.PubSub.subscribe(Lorx.PubSub, "status_updated")
    Phoenix.PubSub.subscribe(Lorx.PubSub, "power_consumption")
    Phoenix.PubSub.subscribe(Lorx.PubSub, "external_temperature")

    {:ok, external_meter} = Lorx.ExternalMeter.Server.get_status()

    {:ok, assign(socket, devices: Device.list_snapshots(), external_meter: external_meter)}
  end

  def handle_info(%Lorx.NotifyTemp{} = data, socket) do
    send_update(LorxWeb.DeviceComponent,
      id: data.device_id,
      temp: data.temp,
      status: data.status,
      target_temp: data.target_temp,
      mode: data.mode,
      error: data.error
    )

    {:noreply, socket}
  end

  def handle_info({:external_temperature, value}, socket) do
    send_update(LorxWeb.PowerConsumptionComponent,
      id: "power-consumption",
      external_temp: value
    )

    {:noreply, socket}
  end

  def handle_info({:power_consumption, result}, socket) do
    send_update(LorxWeb.PowerConsumptionComponent, id: "power-consumption", power: result)

    {:noreply, socket}
  end
end
