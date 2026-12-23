defmodule Lorx.Management do
  import Ecto.Query, warn: false
  alias Lorx.Collector.TemperatureEntry
  alias Lorx.Management.Schedule
  alias Lorx.Repo

  alias Lorx.Management.Device

  def list_devices do
    Device
    |> where([d], d.enabled)
    |> Repo.all()
  end

  def get_device!(id), do: Repo.get!(Device, id)

  def get_device(id), do: Repo.get(Device, id)

  def create_device(attrs \\ %{}) do
    result =
      %Device{}
      |> Device.changeset(attrs)
      |> Repo.insert()

    case result do
      {:ok, d} -> Lorx.DeviceSupervisor.start_child(d)
      {:error, e} -> {:error, e}
    end

    result
  end

  def update_device(%Device{} = device, attrs) do
    result =
      device
      |> Device.changeset(attrs)
      |> Repo.update()

    case result do
      {:ok, d} -> Lorx.DeviceSupervisor.restart_child(d)
      {:error, e} -> {:error, e}
    end

    result
  end

  def delete_device(%Device{} = device) do
    res = Repo.delete(device)
    Lorx.DeviceSupervisor.stop_child(device)
    res
  end

  def change_device(%Device{} = device, attrs \\ %{}) do
    Device.changeset(device, attrs)
  end

  def list_schedules do
    Schedule
    |> preload(:device)
    |> Repo.all()
  end

  def list_schedules(device_id) do
    Schedule
    |> where([d], d.device_id == ^device_id)
    # When windows overlap, the first schedule wins: keep the order stable.
    |> order_by([d], asc: d.id)
    |> preload(:device)
    |> Repo.all()
  end

  def get_schedule!(id), do: Repo.get!(Schedule, id)

  def create_schedule(attrs \\ %{}) do
    %Schedule{}
    |> Schedule.changeset(attrs)
    |> Repo.insert()
  end

  def update_schedule(%Schedule{} = schedule, attrs) do
    schedule
    |> Schedule.changeset(attrs)
    |> Repo.update()
  end

  def delete_schedule(%Schedule{} = schedule) do
    Repo.delete(schedule)
  end

  def change_schedule(%Schedule{} = schedule, attrs \\ %{}) do
    Schedule.changeset(schedule, attrs)
  end

  @doc """
  Lists the temperature history between two instants, oldest first.

  ## Options

    * `:device_id` - only the readings of this device. Defaults to every device.
    * `:max_points` - upper limit of returned readings. Longer histories are thinned
      out evenly. Defaults to the configured `:max_chart_points`.
  """
  def list_history(from, to, opts \\ []) do
    device_id = Keyword.get(opts, :device_id)
    max_points = Keyword.get_lazy(opts, :max_points, &max_chart_points/0)

    TemperatureEntry
    |> where([t], t.timestamp >= ^from and t.timestamp <= ^to)
    |> filter_by_device(device_id)
    |> order_by([t], asc: t.timestamp)
    |> Repo.all()
    |> thin_out(max_points)
  end

  defp filter_by_device(query, nil), do: query
  defp filter_by_device(query, device_id), do: where(query, [t], t.device_id == ^device_id)

  defp thin_out(entries, max_points) do
    Enum.take_every(entries, ceil(length(entries) / max_points))
  end

  defp max_chart_points do
    Application.get_env(:lorx, :temperature_history)[:max_chart_points] || 1000
  end
end
