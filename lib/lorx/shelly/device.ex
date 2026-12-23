defmodule Lorx.Device do
  @moduledoc """
  Polls one device and publishes its snapshot.

  The snapshot is stored in the registry, so readers never wait for the network
  requests made by this process.
  """

  use GenServer, restart: :transient

  require Logger

  alias Lorx.DeviceState
  alias Lorx.NotifyTemp

  @registry Lorx.Device.Registry

  defp via_tuple(id), do: {:via, Registry, {@registry, id}}

  def start_link([id]) do
    GenServer.start_link(__MODULE__, [id], name: via_tuple(id))
  end

  @doc """
  Returns the last snapshot of every running device, ordered by id.
  """
  @spec list_snapshots() :: [%NotifyTemp{}]
  def list_snapshots do
    @registry
    |> Registry.select([{{:_, :_, :"$1"}, [{:is_map, :"$1"}], [:"$1"]}])
    |> Enum.sort_by(& &1.device_id)
  end

  def set_mode(id, mode) when mode in [:auto, :on, :off] do
    GenServer.cast(via_tuple(id), {:set_mode, mode})
  end

  def stop(id) do
    GenServer.stop(via_tuple(id), :normal)
  catch
    # The process was not running, or stopped on its own in the meantime.
    :exit, {:noproc, _} -> :ok
    :exit, {{:normal, _}, _} -> :ok
  end

  @impl true
  def init([id]) do
    {:ok, DeviceState.init(id), {:continue, :setup}}
  end

  @impl true
  def handle_continue(:setup, state) do
    case DeviceState.load(state) do
      {:ok, new_state} ->
        publish(new_state)
        send(self(), :check_temp)
        {:noreply, new_state}

      # Deleted before the process could load it: a normal stop avoids restarts.
      {:error, :not_found} ->
        {:stop, :normal, state}
    end
  end

  @impl true
  def handle_info(:check_temp, state) do
    polling_interval = Application.get_env(:lorx, :device)[:polling_interval]
    Process.send_after(self(), :check_temp, polling_interval)

    new_state = DeviceState.update_state(state)
    log_transition(state, new_state)
    snapshot = publish(new_state)

    Phoenix.PubSub.broadcast(Lorx.PubSub, "temperature_notification", snapshot)

    if snapshot != snapshot(state) do
      Phoenix.PubSub.broadcast(Lorx.PubSub, "status_updated", snapshot)
    end

    {:noreply, new_state}
  end

  @impl true
  def handle_cast({:set_mode, mode}, state) do
    new_state = DeviceState.update_state(%{state | mode: mode})
    log_transition(state, new_state)

    Phoenix.PubSub.broadcast(Lorx.PubSub, "status_updated", publish(new_state))
    {:noreply, new_state}
  end

  defp publish(state) do
    snapshot = snapshot(state)
    Registry.update_value(@registry, state.id, fn _ -> snapshot end)
    snapshot
  end

  defp snapshot(state) do
    %NotifyTemp{
      device_id: state.id,
      name: state.device.name,
      temp: state.temp,
      status: state.status,
      target_temp: state.target_temp,
      mode: state.mode,
      error: state.error
    }
  end

  # Logged once per change: a device can stay offline for days.
  defp log_transition(%{error: nil}, %{error: reason} = state) when reason != nil,
    do: Logger.warning("Device #{state.device.name} is not readable: #{inspect(reason)}")

  defp log_transition(%{error: reason}, %{error: nil} = state) when reason != nil,
    do: Logger.info("Device #{state.device.name} is readable again")

  defp log_transition(_old_state, _new_state), do: :ok
end
