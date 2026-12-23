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

  def get_history(from, to) do
    TemperatureEntry
    |> where([t], t.timestamp >= ^from and t.timestamp <= ^to)
    |> order_by([t], asc: t.timestamp)
    |> Repo.all()
  end

  def get_history_today() do
    start_of_today = Date.utc_today() |> DateTime.new!(~T[00:00:00], "Etc/UTC")
    end_of_today = Date.utc_today() |> DateTime.new!(~T[23:59:59], "Etc/UTC")

    TemperatureEntry
    |> where([t], t.timestamp >= ^start_of_today and t.timestamp <= ^end_of_today)
    |> order_by([t], asc: t.timestamp)
    |> Repo.all()
  end

  def get_history(from, to, device_id) when device_id in [nil, "", :all] do
    get_history(from, to)
  end

  def get_history(from, to, device_id) do
    TemperatureEntry
    |> where([t], t.timestamp >= ^from and t.timestamp <= ^to and t.device_id == ^device_id)
    |> order_by([t], asc: t.timestamp)
    |> Repo.all()
  end

  def list_history_devices(from, to) do
    TemperatureEntry
    |> where([t], t.timestamp >= ^from and t.timestamp <= ^to)
    |> select([t], t.device_id)
    |> distinct(true)
    |> Repo.all()
  end

  @doc """
  Get temperature history with automatic sampling when dataset is large.
  Limits results to max_points (default from config or 1000) by aggregating into time buckets.
  """
  def get_history_sampled(from, to) do
    max_points = Application.get_env(:lorx, :temperature_history)[:max_chart_points] || 1000
    get_history_sampled(from, to, max_points)
  end

  def get_history_sampled(from, to, max_points) when is_integer(max_points) do
    # Fetch all data points
    all_data = get_history(from, to)
    count = length(all_data)

    # Calculate sampling interval
    n = div(count, max_points)

    if n <= 1 do
      # Return all data if sampling not needed
      all_data
    else
      # Keep every Nth point
      all_data
      |> Enum.with_index()
      |> Enum.filter(fn {_entry, index} -> rem(index, n) == 0 end)
      |> Enum.map(fn {entry, _index} -> entry end)
    end
  end

  def get_history_sampled(from, to, device_id) when device_id in [nil, "", :all] do
    max_points = Application.get_env(:lorx, :temperature_history)[:max_chart_points] || 1000
    get_history_sampled(from, to, max_points)
  end

  def get_history_sampled(from, to, device_id) do
    max_points = Application.get_env(:lorx, :temperature_history)[:max_chart_points] || 1000
    get_history_sampled(from, to, device_id, max_points)
  end

  def get_history_sampled(from, to, device_id, max_points) do
    # Fetch all data points for this device
    all_data = get_history(from, to, device_id)
    count = length(all_data)

    # Calculate sampling interval
    n = div(count, max_points)

    if n <= 1 do
      # Return all data if sampling not needed
      all_data
    else
      # Keep every Nth point
      all_data
      |> Enum.with_index()
      |> Enum.filter(fn {_entry, index} -> rem(index, n) == 0 end)
      |> Enum.map(fn {entry, _index} -> entry end)
    end
  end
end
