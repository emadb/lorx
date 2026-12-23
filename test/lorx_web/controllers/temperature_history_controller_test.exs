defmodule LorxWeb.TemperatureHistoryControllerTest do
  use LorxWeb.ConnCase

  alias Lorx.Collector.TemperatureEntry
  alias Lorx.Management.Device
  alias Lorx.Repo

  @range %{"from" => "2026-12-01T00:00", "to" => "2026-12-01T23:59"}

  setup do
    [kitchen, attic] =
      for {name, temp} <- [{"Kitchen", 11.1}, {"Attic", 22.2}] do
        device = Repo.insert!(%Device{name: name, ip: "healthy.test"})

        # More rows than the device id, which used to be read as the maximum number of points.
        for minute <- 0..9 do
          Repo.insert!(%TemperatureEntry{
            device_id: device.id,
            temp: temp,
            device_status: :idle,
            target_temp: 16.0,
            timestamp: DateTime.new!(~D[2026-12-01], Time.new!(10, minute, 0))
          })
        end

        device
      end

    %{kitchen: kitchen, attic: attic}
  end

  test "shows only the selected device, with all its readings", %{conn: conn, kitchen: kitchen} do
    html = history(conn, to_string(kitchen.id))

    assert count(html, "11.1°C") == 10
    assert count(html, "22.2°C") == 0
    assert html =~ ~r/<option value="#{kitchen.id}" selected/
  end

  for device_id <- ["", "all", "abc", "-1", "99999999999999999999999"] do
    test "shows every device when device_id is #{inspect(device_id)}", %{conn: conn} do
      html = history(conn, unquote(device_id))

      assert count(html, "11.1°C") == 10
      assert count(html, "22.2°C") == 10
      assert html =~ ~r/<option value="" selected/
    end
  end

  test "sends the thermostat status to the chart of a single device", %{
    conn: conn,
    kitchen: kitchen
  } do
    Repo.insert!(%TemperatureEntry{
      device_id: kitchen.id,
      temp: 11.1,
      device_status: :heating,
      target_temp: 16.0,
      timestamp: ~U[2026-12-01 11:00:00Z]
    })

    html = history(conn, to_string(kitchen.id))

    assert count(html, "h: 0 }") == 10
    assert count(html, "h: 1 }") == 1
    assert html =~ "const heating = true"
    refute html =~ "Seleziona un dispositivo"
  end

  test "disables the thermostat bands when several devices are shown", %{conn: conn} do
    html = history(conn, "")

    assert html =~ "const heating = false"
    assert html =~ "Seleziona un dispositivo"
  end

  defp history(conn, device_id) do
    conn
    |> get(~p"/temperature_history", Map.put(@range, "device_id", device_id))
    |> html_response(200)
  end

  defp count(html, text), do: length(String.split(html, text)) - 1
end
