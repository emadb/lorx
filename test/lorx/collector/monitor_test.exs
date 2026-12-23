defmodule Lorx.Collector.MonitorTest do
  use Lorx.DataCase, async: true

  alias Lorx.Collector.Monitor
  alias Lorx.Collector.TemperatureEntry
  alias Lorx.Management.Device
  alias Lorx.NotifyTemp

  @saving_interval 900_000

  setup do
    [first, second] =
      for n <- 1..2, do: Repo.insert!(%Device{ip: "test-#{n}", name: "device #{n}"}).id

    %{first: first, second: second}
  end

  test "saves every device when the interval has elapsed", %{first: first, second: second} do
    state_started(seconds_ago: 901) |> notify(first) |> notify(second)

    assert saved_device_ids() == [first, second]
  end

  test "saves a device only once per interval", %{first: first} do
    state_started(seconds_ago: 901) |> notify(first) |> notify(first)

    assert saved_device_ids() == [first]
  end

  test "throttles each device from its own last save", %{first: first, second: second} do
    now = DateTime.utc_now()

    state = %{
      state_started(seconds_ago: 5000)
      | last_saved: %{first => DateTime.add(now, -10), second => DateTime.add(now, -901)}
    }

    state |> notify(first) |> notify(second)

    assert saved_device_ids() == [second]
  end

  test "does not save before the first interval has elapsed", %{first: first} do
    state_started(seconds_ago: 10) |> notify(first)

    assert saved_device_ids() == []
  end

  test "does not save the old values carried by a failed poll", %{first: first} do
    message = %NotifyTemp{device_id: first, temp: 20.5, status: :idle, error: :timeout}
    state = state_started(seconds_ago: 901)

    assert Monitor.handle_info(message, state) == {:noreply, state}
    assert saved_device_ids() == []
  end

  defp state_started(seconds_ago: seconds) do
    {:ok, state, _} = Monitor.init([])

    %{
      state
      | started_at: DateTime.add(DateTime.utc_now(), -seconds),
        saving_interval: @saving_interval
    }
  end

  defp notify(state, device_id) do
    message = %NotifyTemp{
      device_id: device_id,
      temp: 20.5,
      status: :idle,
      target_temp: 20.0,
      mode: :auto
    }

    {:noreply, new_state} = Monitor.handle_info(message, state)
    new_state
  end

  defp saved_device_ids do
    TemperatureEntry |> order_by(:id) |> select([t], t.device_id) |> Repo.all()
  end
end
