defmodule Lorx.Collector.Monitor do
  use GenServer
  alias Lorx.Repo
  alias Lorx.Collector.TemperatureEntry

  def start_link([]) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  def init([]) do
    saving_interval = Application.get_env(:lorx, :device)[:saving_interval]

    initial_state = %{
      started_at: DateTime.utc_now(),
      last_saved: %{},
      saving_interval: saving_interval
    }

    {:ok, initial_state, {:continue, :setup}}
  end

  def handle_continue(:setup, state) do
    Phoenix.PubSub.subscribe(Lorx.PubSub, "temperature_notification")
    {:noreply, state}
  end

  # The snapshot carries old values when the last poll failed.
  def handle_info(%Lorx.NotifyTemp{error: error}, state) when error != nil do
    {:noreply, state}
  end

  def handle_info(%Lorx.NotifyTemp{} = data, state) do
    # Devices never saved so far are throttled from the collector start time.
    last_saved = Map.get(state.last_saved, data.device_id, state.started_at)

    if interval_elapsed?(last_saved, state.saving_interval) do
      target_temp =
        if is_integer(data.target_temp), do: data.target_temp * 1.0, else: data.target_temp

      t = %TemperatureEntry{
        device_id: data.device_id,
        temp: data.temp,
        device_status: data.status,
        target_temp: target_temp,
        timestamp: DateTime.utc_now() |> DateTime.truncate(:second)
      }

      Repo.insert!(t)
      {:noreply, put_in(state.last_saved[data.device_id], DateTime.utc_now())}
    else
      {:noreply, state}
    end
  end

  defp interval_elapsed?(last_saved, saving_interval) do
    delta = DateTime.add(last_saved, div(saving_interval, 1000), :second)
    DateTime.before?(delta, DateTime.utc_now())
  end
end
