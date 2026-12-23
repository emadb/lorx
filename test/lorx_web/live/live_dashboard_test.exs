defmodule LorxWeb.LiveDashboardTest do
  use LorxWeb.ConnCase

  import Lorx.ManagementFixtures

  alias Lorx.NotifyTemp

  setup do
    Phoenix.PubSub.subscribe(Lorx.PubSub, "temperature_notification")
  end

  test "GET / shows the meters and every device, readable or not", %{conn: conn} do
    healthy = device_fixture(%{name: "Living room", ip: "healthy.test"}).id
    offline = device_fixture(%{name: "Attic", ip: "timeout.test"}).id
    assert_receive %NotifyTemp{device_id: ^healthy}, 1_000
    assert_receive %NotifyTemp{device_id: ^offline}, 1_000

    html = conn |> get(~p"/") |> html_response(200)

    assert html =~ "Temperatura Esterna"
    assert html =~ "Living room"
    assert html =~ "20.5°C"
    assert html =~ "Attic"
    assert html =~ "Non raggiungibile"

    assert conn |> get(~p"/api/current") |> json_response(200) == [
             %{"room_name" => "Living room", "temp" => 20.5, "status" => "idle"},
             %{"room_name" => "Attic", "temp" => nil, "status" => "error"}
           ]
  end

  test "GET / does not wait for a device that is still answering", %{conn: conn} do
    id = device_fixture(%{name: "Slow room", ip: "slow.test"}).id
    wait_for_snapshot(id)

    html = conn |> get(~p"/") |> html_response(200)

    refute_received %NotifyTemp{device_id: ^id}
    assert html =~ "Slow room"
  end

  defp wait_for_snapshot(id, attempts \\ 50) do
    cond do
      Enum.any?(Lorx.Device.list_snapshots(), &(&1.device_id == id)) -> :ok
      attempts == 0 -> flunk("device #{id} never published a snapshot")
      true -> Process.sleep(10) && wait_for_snapshot(id, attempts - 1)
    end
  end
end
