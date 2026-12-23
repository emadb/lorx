defmodule Lorx.DevicesSupervisor do
  @moduledoc """
  Keeps the registry, the device processes and their initial loading together.

  With `:rest_for_one`, a restart of `Lorx.DeviceSupervisor` also runs the loader
  again, so the devices never disappear after a crash.
  """

  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    children = [
      {Registry, keys: :unique, name: Lorx.Device.Registry},
      Lorx.DeviceSupervisor,
      %{id: :device_loader, start: {__MODULE__, :load_devices, []}}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end

  @doc false
  # Not a process: `:ignore` tells the supervisor that there is nothing to monitor.
  def load_devices do
    Lorx.DeviceSupervisor.spawn_children()
    :ignore
  end
end
