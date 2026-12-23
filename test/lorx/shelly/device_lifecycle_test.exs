defmodule Lorx.DeviceLifecycleTest do
  use Lorx.DataCase

  alias Lorx.Device
  alias Lorx.DeviceState

  @missing_id -1

  test "a process whose device was deleted stops normally, so it is not restarted" do
    state = DeviceState.init(@missing_id)

    assert {:stop, :normal, ^state} = Device.handle_continue(:setup, state)
    assert Device.child_spec([@missing_id]).restart == :transient
  end

  test "stopping a device that is not running succeeds" do
    assert Device.stop(@missing_id) == :ok
  end
end
