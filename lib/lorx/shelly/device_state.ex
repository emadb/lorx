defmodule Lorx.DeviceState do
  @moduledoc """
  State of a device and the control step executed at every poll.
  """

  require Logger

  alias Lorx.Management.Schedule

  @threshold 0.5
  @away_temp 16.0
  @default_temp 16.0

  defstruct [:id, :device, :temp, :status, :target_temp, :error, mode: :auto]

  def init(id), do: %__MODULE__{id: id}

  @doc """
  Loads the persisted data. It does not contact the device.
  """
  def load(%__MODULE__{} = state) do
    case Lorx.Management.get_device(state.id) do
      nil -> {:error, :not_found}
      device -> {:ok, %__MODULE__{state | device: device, target_temp: scheduled_temp(device)}}
    end
  end

  @doc """
  Reads the device and switches the relay when needed.

  A failed read sets `error` and keeps the last known values. Without a valid
  temperature the relay follows the manual modes only.
  """
  def update_state(%__MODULE__{device: %{ip: ip}} = state) do
    target_temp = target_temp(state)

    # The status comes first: if the device is unreachable, one timeout is enough.
    case DeviceClient.get_status(ip) do
      {:ok, status} ->
        {reading, error} = read_temp(ip)
        new_status = state.mode |> command(status, reading, target_temp) |> execute(ip, status)

        %__MODULE__{
          state
          | temp: reading || state.temp,
            status: new_status,
            target_temp: target_temp,
            error: error
        }

      {:error, reason} ->
        %__MODULE__{state | target_temp: target_temp, error: reason}
    end
  end

  defp read_temp(ip) do
    case DeviceClient.get_temp(ip) do
      {:ok, temp} -> {temp, nil}
      {:error, reason} -> {nil, reason}
    end
  end

  defp target_temp(%__MODULE__{mode: :auto, device: device}), do: scheduled_temp(device)
  defp target_temp(%__MODULE__{mode: :away}), do: @away_temp
  defp target_temp(%__MODULE__{target_temp: target_temp}), do: target_temp

  defp scheduled_temp(device) do
    device.id
    |> Lorx.Management.list_schedules()
    |> Schedule.find_active(NaiveDateTime.local_now())
    |> case do
      nil -> @default_temp
      schedule -> schedule.temp
    end
  end

  defp command(:on, :idle, _temp, _target), do: :switch_on
  defp command(:off, :heating, _temp, _target), do: :switch_off
  defp command(mode, _status, _temp, _target) when mode in [:on, :off], do: :keep
  defp command(_mode, _status, nil, _target), do: :keep
  defp command(_mode, :idle, temp, target) when temp + @threshold < target, do: :switch_on
  defp command(_mode, :heating, temp, target) when temp - @threshold > target, do: :switch_off
  defp command(_mode, _status, _temp, _target), do: :keep

  defp execute(:keep, _ip, status), do: status
  defp execute(:switch_on, ip, status), do: ip |> DeviceClient.switch_on() |> switched(ip, status)

  defp execute(:switch_off, ip, status),
    do: ip |> DeviceClient.switch_off() |> switched(ip, status)

  defp switched({:ok, new_status}, _ip, _status), do: new_status

  # The relay did not change. The next poll computes the command again.
  defp switched({:error, reason}, ip, status) do
    Logger.error("Relay command failed on #{ip}: #{inspect(reason)}")
    status
  end
end
