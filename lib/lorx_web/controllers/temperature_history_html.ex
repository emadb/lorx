defmodule LorxWeb.TemperatureHistoryHTML do
  use LorxWeb, :html

  embed_templates "temperature_entry_html/*"

  def format_timestamp(dt) do
    Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S")
  end

  # The on/off bands are meaningful only when all the readings share one relay.
  def single_device?(entries) do
    entries |> Enum.uniq_by(& &1.device_id) |> length() == 1
  end

  # JavaScript literal for the chart: an unknown status leaves a gap.
  def heating_value(:heating), do: "1"
  def heating_value(:idle), do: "0"
  def heating_value(_status), do: "null"
end
