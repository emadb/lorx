defmodule LorxWeb.ScheduleControllerTest do
  use LorxWeb.ConnCase

  import Lorx.ManagementFixtures

  @create_attrs %{
    temp: 120.5,
    start_time: ~T[14:00:00],
    end_time: ~T[14:00:00]
  }
  @update_attrs %{
    temp: 456.7,
    start_time: ~T[15:01:01],
    end_time: ~T[15:01:01]
  }
  @invalid_attrs %{
    temp: nil,
    start_time: nil,
    end_time: nil
  }

  # The form always submits one top-level checkbox parameter per day.
  @days Map.new(
          ~w(monday tuesday wednesday thursday friday saturday sunday),
          &{&1, "true"}
        )

  describe "index" do
    test "lists all schedules", %{conn: conn} do
      conn = get(conn, ~p"/schedules")
      assert html_response(conn, 200) =~ "Listing Schedules"
    end
  end

  describe "new schedule" do
    test "renders form", %{conn: conn} do
      conn = get(conn, ~p"/schedules/new")
      assert html_response(conn, 200) =~ "New Schedule"
    end
  end

  describe "create schedule" do
    test "redirects to show when data is valid", %{conn: conn} do
      device = device_fixture()

      conn =
        post(
          conn,
          ~p"/schedules",
          with_days(Map.merge(@create_attrs, %{device_id: device.id}))
        )

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == ~p"/schedules/#{id}"

      conn = get(conn, ~p"/schedules/#{id}")
      assert html_response(conn, 200) =~ "Schedule #{id}"
    end

    test "renders errors when data is invalid", %{conn: conn} do
      conn = post(conn, ~p"/schedules", with_days(@invalid_attrs))
      assert html_response(conn, 200) =~ "New Schedule"
    end
  end

  describe "edit schedule" do
    setup [:create_schedule]

    test "renders form for editing chosen schedule", %{conn: conn, schedule: schedule} do
      conn = get(conn, ~p"/schedules/#{schedule}/edit")
      assert html_response(conn, 200) =~ "Edit Schedule"
    end
  end

  describe "update schedule" do
    setup [:create_schedule]

    test "redirects when data is valid", %{conn: conn, schedule: schedule} do
      conn = put(conn, ~p"/schedules/#{schedule}", with_days(@update_attrs))
      assert redirected_to(conn) == ~p"/schedules/#{schedule}"

      conn = get(conn, ~p"/schedules/#{schedule}")
      assert html_response(conn, 200)
    end

    test "renders errors when data is invalid", %{conn: conn, schedule: schedule} do
      conn = put(conn, ~p"/schedules/#{schedule}", with_days(@invalid_attrs))
      assert html_response(conn, 200) =~ "Edit Schedule"
    end
  end

  describe "delete schedule" do
    setup [:create_device, :create_schedule]

    test "deletes chosen schedule", %{conn: conn, schedule: schedule} do
      conn = delete(conn, ~p"/schedules/#{schedule}")
      assert redirected_to(conn) == ~p"/schedules"

      assert_error_sent 404, fn ->
        get(conn, ~p"/schedules/#{schedule}")
      end
    end
  end

  defp with_days(attrs), do: Map.put(@days, "schedule", attrs)

  defp create_device(_) do
    device = device_fixture()
    %{device: device}
  end

  defp create_schedule(_) do
    device = device_fixture()
    schedule = schedule_fixture(%{device_id: device.id})
    %{schedule: schedule, device: device}
  end
end
