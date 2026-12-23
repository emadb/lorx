defmodule Lorx.DeviceFaultsTest do
  use Lorx.DataCase

  import Lorx.ManagementFixtures

  alias Lorx.Device
  alias Lorx.DeviceSupervisor
  alias Lorx.NotifyTemp

  @faulty_hosts ~w(null-temp.test invalid-json.test http-500.test refused.test timeout.test)

  setup do
    Phoenix.PubSub.subscribe(Lorx.PubSub, "temperature_notification")
  end

  test "faulty devices report an error and do not affect the others" do
    supervisor = Process.whereis(DeviceSupervisor)

    faulty = Enum.map(["not a host" | @faulty_hosts], &device_fixture(%{ip: &1}).id)
    healthy = device_fixture(%{ip: "healthy.test"}).id

    for id <- faulty do
      assert_receive %NotifyTemp{device_id: ^id, error: error, temp: nil}, 1_000
      assert error != nil
    end

    assert_receive %NotifyTemp{device_id: ^healthy, error: nil, temp: 20.5}, 1_000

    assert Enum.map(Device.list_snapshots(), & &1.device_id) == faulty ++ [healthy]
    assert Process.whereis(DeviceSupervisor) == supervisor
  end

  test "devices are loaded again when their supervisor restarts" do
    id = device_fixture(%{ip: "healthy.test"}).id
    assert_receive %NotifyTemp{device_id: ^id}, 1_000

    supervisor = Process.whereis(DeviceSupervisor)
    ref = Process.monitor(supervisor)
    Process.exit(supervisor, :kill)
    assert_receive {:DOWN, ^ref, :process, ^supervisor, :killed}, 1_000

    assert_receive %NotifyTemp{device_id: ^id, temp: 20.5}, 1_000
    assert Process.whereis(DeviceSupervisor) != supervisor
  end

  test "the dashboard is notified of changes in manual mode, and only of changes" do
    Phoenix.PubSub.subscribe(Lorx.PubSub, "status_updated")

    state = %Lorx.DeviceState{
      id: -1,
      device: %Lorx.Management.Device{id: -1, name: "manual", ip: "healthy.test"},
      temp: 18.0,
      status: :idle,
      target_temp: 16.0,
      mode: :off
    }

    {:noreply, new_state} = Device.handle_info(:check_temp, state)
    assert_received %NotifyTemp{device_id: -1, temp: 20.5, mode: :off}
    assert_received %NotifyTemp{device_id: -1, temp: 20.5, mode: :off}

    # Unchanged: only the message for the history is sent.
    {:noreply, _} = Device.handle_info(:check_temp, new_state)
    assert_received %NotifyTemp{device_id: -1}
    refute_received %NotifyTemp{device_id: -1}
  end
end
