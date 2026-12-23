defmodule Lorx.Management.ScheduleTest do
  use ExUnit.Case, async: true

  alias Lorx.Management.Schedule

  # 2026-12-21 is a Monday.
  @monday ~D[2026-12-21]
  @tuesday ~D[2026-12-22]
  @sunday ~D[2026-12-27]
  @next_monday ~D[2026-12-28]

  describe "active_at?/2 with a daytime window" do
    setup do
      %{schedule: schedule(~T[08:00:00], ~T[12:00:00], [1])}
    end

    test "includes the start and excludes the end", %{schedule: schedule} do
      refute active?(schedule, @monday, ~T[07:59:59])
      assert active?(schedule, @monday, ~T[08:00:00])
      assert active?(schedule, @monday, ~T[11:59:59])
      refute active?(schedule, @monday, ~T[12:00:00])
    end

    test "is inactive on a disabled day", %{schedule: schedule} do
      refute active?(schedule, @tuesday, ~T[09:00:00])
    end
  end

  describe "active_at?/2 with an overnight window" do
    test "belongs to the day it starts on" do
      schedule = schedule(~T[22:00:00], ~T[06:00:00], [1])

      refute active?(schedule, @monday, ~T[02:00:00])
      assert active?(schedule, @monday, ~T[22:00:00])
      assert active?(schedule, @tuesday, ~T[00:00:00])
      assert active?(schedule, @tuesday, ~T[05:59:59])
      refute active?(schedule, @tuesday, ~T[06:00:00])
      refute active?(schedule, @tuesday, ~T[23:00:00])
    end

    test "continues from Sunday into Monday" do
      schedule = schedule(~T[22:00:00], ~T[06:00:00], [7])

      assert active?(schedule, @sunday, ~T[23:00:00])
      assert active?(schedule, @next_monday, ~T[02:00:00])
    end
  end

  test "active_at?/2 treats equal start and end as a 24-hour window" do
    schedule = schedule(~T[14:00:00], ~T[14:00:00], [1])

    refute active?(schedule, @monday, ~T[13:59:59])
    assert active?(schedule, @monday, ~T[14:00:00])
    assert active?(schedule, @tuesday, ~T[13:59:59])
    refute active?(schedule, @tuesday, ~T[14:00:00])
  end

  describe "find_active/2" do
    test "returns the first active schedule when windows overlap" do
      inactive = schedule(~T[00:00:00], ~T[01:00:00], [1])
      first = schedule(~T[08:00:00], ~T[12:00:00], [1])
      second = schedule(~T[09:00:00], ~T[10:00:00], [1])
      now = NaiveDateTime.new!(@monday, ~T[09:30:00])

      assert Schedule.find_active([inactive, first, second], now) == first
    end

    test "returns nil when no schedule is active" do
      assert Schedule.find_active([], NaiveDateTime.new!(@monday, ~T[09:30:00])) == nil
    end
  end

  defp active?(schedule, date, time),
    do: Schedule.active_at?(schedule, NaiveDateTime.new!(date, time))

  # `weekdays` uses ISO numbers: 1 is Monday, 7 is Sunday.
  defp schedule(start_time, end_time, weekdays) do
    %Schedule{
      start_time: start_time,
      end_time: end_time,
      days: Enum.map(1..7, &(&1 in weekdays))
    }
  end
end
