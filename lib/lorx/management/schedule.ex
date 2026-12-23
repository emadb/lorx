defmodule Lorx.Management.Schedule do
  use Ecto.Schema
  import Ecto.Changeset
  alias Lorx.Management.Device

  schema "schedules" do
    field :temp, :float
    field :start_time, :time
    field :end_time, :time
    belongs_to :device, Device
    field :days, {:array, :boolean}

    timestamps(type: :utc_datetime)
  end

  def changeset(schedule, attrs) do
    schedule
    |> cast(attrs, [:start_time, :end_time, :temp, :device_id, :days])
    |> validate_required([:start_time, :end_time, :temp, :device_id])
    |> validate_change(:days, fn :days, days ->
      if length(days || []) == 7, do: [], else: [days: "must have exactly 7 elements"]
    end)
  end

  @doc """
  Returns the first schedule active at the given local time, or `nil`.
  """
  def find_active(schedules, %NaiveDateTime{} = now) do
    Enum.find(schedules, &active_at?(&1, now))
  end

  @doc """
  Tells whether the schedule is active at the given local time.

  The start is included and the end is excluded. A window whose end is not after
  its start continues into the next day and belongs to the day it starts on.
  """
  def active_at?(%{start_time: start_time, end_time: end_time, days: days}, now) do
    time = NaiveDateTime.to_time(now)
    today = now |> NaiveDateTime.to_date() |> Date.day_of_week()
    yesterday = if today == 1, do: 7, else: today - 1

    started? = not Time.before?(time, start_time)
    before_end? = Time.before?(time, end_time)

    if Time.before?(start_time, end_time) do
      enabled_on?(days, today) and started? and before_end?
    else
      (enabled_on?(days, today) and started?) or (enabled_on?(days, yesterday) and before_end?)
    end
  end

  defp enabled_on?(days, weekday), do: Enum.at(days, weekday - 1) == true
end
