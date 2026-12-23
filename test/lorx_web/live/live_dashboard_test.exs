defmodule LorxWeb.LiveDashboardTest do
  use LorxWeb.ConnCase

  import Lorx.ManagementFixtures

  test "GET / shows the meters and every running device", %{conn: conn} do
    device_fixture(%{name: "Living room"})

    html = conn |> get(~p"/") |> html_response(200)

    assert html =~ "Temperatura Esterna"
    assert html =~ "Living room"
    assert html =~ "20.5°C"
  end
end
