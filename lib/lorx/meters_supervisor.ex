defmodule Lorx.MetersSupervisor do
  @moduledoc """
  Isolates the optional meters from the heating control.
  """

  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Supervisor.init([{Lorx.PowerMeter.Server, []}, {Lorx.ExternalMeter.Server, []}],
      strategy: :one_for_one
    )
  end
end
