defmodule Lorx.NotifyTemp do
  @moduledoc """
  Public snapshot of a device, broadcast after every poll.

  When `error` is set the last poll failed: `temp` and `status` are the last known
  values, or `nil` if the device never answered.
  """

  defstruct [:device_id, :name, :temp, :status, :target_temp, :mode, :error]
end
