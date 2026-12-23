defmodule Lorx.PowerMeter.Server do
  @moduledoc """
  Polls the power meter, raises the overload alarm and stores the consumption.
  """

  use GenServer

  require Logger

  alias Lorx.PowerMeter.ApiClient
  alias Lorx.PowerMeter.PowerEntry
  alias Lorx.Repo

  @polling_interval 5_000
  @saving_interval_seconds 900
  @alarm_duration 1_500
  @overload_count_max 3

  def start_link([]) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  @impl true
  def init([]) do
    send(self(), :check_consumption)

    {:ok, %{values: [], last_saved: DateTime.utc_now(), overload_counter: 0, error: nil}}
  end

  @impl true
  def handle_info(:check_consumption, state) do
    Process.send_after(self(), :check_consumption, @polling_interval)
    result = ApiClient.get_consumption(settings()[:pm_ip])

    Phoenix.PubSub.broadcast(Lorx.PubSub, "power_consumption", {:power_consumption, result})

    {:noreply, handle_reading(result, state)}
  end

  def handle_info(:unset_alarm, state) do
    log_failure(ApiClient.unset_alarm(settings()[:pm_ip]), "alarm off")
    {:noreply, state}
  end

  @doc false
  def handle_reading({:ok, %{act_power: watt}}, state) do
    if state.error, do: Logger.info("Power meter is readable again")

    state = %{
      state
      | values: [watt | state.values],
        overload_counter: check_overload(watt, state.overload_counter),
        error: nil
    }

    if DateTime.diff(DateTime.utc_now(), state.last_saved) >= @saving_interval_seconds,
      do: save(state),
      else: state
  end

  # A missing reading is neither an overload nor a consumption of zero.
  def handle_reading({:error, reason}, state) do
    if state.error == nil, do: Logger.warning("Power meter is not readable: #{inspect(reason)}")
    %{state | error: reason}
  end

  defp save(state) do
    now = DateTime.utc_now()

    Repo.insert!(%PowerEntry{
      timestamp: DateTime.truncate(now, :second),
      w: average(state.values),
      wh: energy(state.values)
    })

    %{state | values: [], last_saved: now}
  end

  defp average(values), do: Float.round(Enum.sum(values) / length(values), 3)

  # Each reading covers one polling interval, so time without readings is not counted.
  defp energy(values), do: Float.round(Enum.sum(values) * @polling_interval / 3_600_000, 3)

  defp check_overload(watt, count) do
    cond do
      watt <= settings()[:max_power] ->
        0

      count < @overload_count_max ->
        count + 1

      true ->
        log_failure(ApiClient.set_alarm(settings()[:pm_ip]), "alarm on")
        Process.send_after(self(), :unset_alarm, @alarm_duration)
        0
    end
  end

  defp log_failure(:ok, _command), do: :ok

  defp log_failure({:error, reason}, command),
    do: Logger.error("Power meter command failed (#{command}): #{inspect(reason)}")

  defp settings, do: Application.get_env(:lorx, :device)
end
