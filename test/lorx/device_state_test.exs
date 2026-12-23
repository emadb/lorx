defmodule Lorx.DeviceStateTest do
  alias Lorx.Management.Device
  alias Lorx.DeviceState
  alias Lorx.Management.Schedule
  use ExUnit.Case
  import ExUnit.CaptureLog
  import Mock

  defp stub(
         temp,
         target_temp,
         status,
         days \\ [true, true, true, true, true, true, true]
       ) do
    [
      {DeviceClient, [],
       [
         get_temp: fn _ip -> {:ok, temp} end,
         get_status: fn _ip -> {:ok, status} end,
         switch_on: fn _ip -> {:ok, :heating} end,
         switch_off: fn _ip -> {:ok, :idle} end
       ]},
      {Lorx.Management, [],
       [
         list_schedules: fn _id ->
           [
             %Schedule{
               temp: target_temp,
               start_time: ~T[00:00:00],
               end_time: ~T[00:00:00],
               device_id: 1,
               days: days
             }
           ]
         end
       ]}
    ]
  end

  def initial_state(temp, status) do
    %DeviceState{
      id: 1,
      device: %Device{id: 1, ip: "0.0.0.0"},
      temp: temp,
      status: status,
      mode: :auto
    }
  end

  test "current_temp=18 target_temp=20 status=:idle => should switch on" do
    with_mocks stub(18, 20, :idle) do
      new_state =
        DeviceState.update_state(initial_state(0, :idle))

      assert new_state.status == :heating
      assert new_state.temp == 18
      assert_called(DeviceClient.switch_on("0.0.0.0"))
    end
  end

  test "current_temp=18 target_temp=20 status=:heating => should do nothing" do
    with_mocks stub(18, 20, :heating) do
      new_state =
        DeviceState.update_state(initial_state(18, :heating))

      assert new_state.status == :heating

      assert_not_called(DeviceClient.switch_on("0.0.0.0"))
    end
  end

  test "current_temp=18 target_temp=17 status=:heating => should switch off" do
    with_mocks stub(18, 17, :heating) do
      new_state =
        DeviceState.update_state(initial_state(17, :heating))

      assert new_state.status == :idle

      assert_called(DeviceClient.switch_off("0.0.0.0"))
    end
  end

  test "current_temp=18 target_temp=20 only for today status=:idle => should switch on" do
    today = NaiveDateTime.local_now() |> NaiveDateTime.to_date() |> Date.day_of_week()
    days = Enum.map(1..7, &(&1 == today))

    with_mocks stub(18, 20, :idle, days) do
      new_state =
        DeviceState.update_state(initial_state(0, :idle))

      assert new_state.status == :heating
      assert new_state.temp == 18
      assert_called(DeviceClient.switch_on("0.0.0.0"))
    end
  end

  test "always off current_temp=18 target_temp=20 status=:idle => should remain idle" do
    days = [false, false, false, false, false, false, false]

    with_mocks stub(18, 20, :idle, days) do
      new_state =
        DeviceState.update_state(initial_state(0, :idle))

      assert new_state.status == :idle
      assert new_state.temp == 18
      assert_not_called(DeviceClient.switch_on("0.0.0.0"))
    end
  end

  test "manual on forces heating regardless of schedule/temperature" do
    with_mocks stub(25, 10, :idle) do
      state = %{initial_state(0, :idle) | mode: :on}
      new_state = DeviceState.update_state(state)
      assert new_state.status == :heating
      assert_called(DeviceClient.switch_on("0.0.0.0"))
    end
  end

  test "manual off forces idle regardless of schedule/temperature" do
    with_mocks stub(10, 30, :heating) do
      state = %{initial_state(0, :heating) | mode: :off}
      new_state = DeviceState.update_state(state)
      assert new_state.status == :idle
      assert_called(DeviceClient.switch_off("0.0.0.0"))
    end
  end

  describe "with a faulty device" do
    test "a relay that rejects the command keeps its real status" do
      with_mocks stub_faults(switch_on: {:error, {:http_status, 500}}) do
        state = %{initial_state(18.0, :idle) | mode: :on}

        assert capture_log(fn ->
                 assert %{status: :idle, temp: 18.0, error: nil} = DeviceState.update_state(state)
               end) =~ "Relay command failed"
      end
    end

    test "an unreadable sensor never moves the relay in auto mode" do
      with_mocks stub_faults(get_temp: {:error, :invalid_payload}) do
        new_state = DeviceState.update_state(initial_state(18.0, :idle))

        assert %{status: :idle, temp: 18.0, error: :invalid_payload} = new_state
        assert_not_called(DeviceClient.switch_on(:_))
      end
    end

    test "manual off works even if the sensor is unreadable" do
      with_mocks stub_faults(get_temp: {:error, :invalid_payload}, get_status: {:ok, :heating}) do
        state = %{initial_state(18.0, :heating) | mode: :off}

        assert %{status: :idle, error: :invalid_payload} = DeviceState.update_state(state)
      end
    end

    test "an unreachable device keeps the last known values" do
      with_mocks stub_faults(get_status: {:error, :timeout}) do
        new_state = DeviceState.update_state(initial_state(18.0, :heating))

        assert %{status: :heating, temp: 18.0, error: :timeout} = new_state
        assert_not_called(DeviceClient.get_temp(:_))
      end
    end
  end

  # Healthy answers, with the given functions replaced.
  defp stub_faults(faults) do
    [{DeviceClient, [], functions} | other_mocks] = stub(18.0, 25.0, :idle)
    replaced = Enum.map(faults, fn {name, result} -> {name, fn _ip -> result end} end)

    [{DeviceClient, [], Keyword.merge(functions, replaced)} | other_mocks]
  end
end
