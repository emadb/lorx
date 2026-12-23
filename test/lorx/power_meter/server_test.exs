defmodule Lorx.PowerMeter.ServerTest do
  use Lorx.DataCase, async: true

  alias Lorx.PowerMeter.PowerEntry
  alias Lorx.PowerMeter.Server

  # Must match the threshold in config/config.exs.
  @overload 6_000.0

  test "a failed reading keeps the samples and does not count as an overload" do
    state = state(values: [500.0], overload_counter: 3)

    assert Server.handle_reading({:error, :timeout}, state) == %{state | error: :timeout}
  end

  test "counts consecutive overloads and resets on a normal reading" do
    state = Enum.reduce(1..3, state([]), fn _, state -> read(state, @overload) end)

    assert state.overload_counter == 3
    assert read(state, 500.0).overload_counter == 0
  end

  test "saves average and energy, including the reading that closes the interval" do
    old = DateTime.add(DateTime.utc_now(), -901)

    state = read(state(values: [1_000.0, 2_000.0], last_saved: old), 3_000.0)

    # Three readings of 5 seconds each: 6000 W * 5 s / 3600.
    assert [%PowerEntry{w: 2_000.0, wh: 8.333}] = Repo.all(PowerEntry)
    assert state.values == []
  end

  defp read(state, watt), do: Server.handle_reading({:ok, %{act_power: watt}}, state)

  defp state(attrs) do
    Map.merge(
      %{values: [], last_saved: DateTime.utc_now(), overload_counter: 0, error: nil},
      Map.new(attrs)
    )
  end
end
