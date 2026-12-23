defmodule Lorx.JsonClientTest do
  use ExUnit.Case, async: true

  alias Lorx.JsonClient

  @path "/rpc/Switch.GetStatus"

  test "returns the decoded object" do
    assert JsonClient.get("http://healthy.test" <> @path) ==
             {:ok, %{"id" => 0, "output" => false}}
  end

  for {host, reason} <- [
        {"refused.test", :econnrefused},
        {"timeout.test", :timeout},
        {"http-500.test", {:http_status, 500}},
        {"invalid-json.test", :invalid_json},
        {"not-an-object.test", :invalid_payload},
        {"not a host", :invalid_address},
        {"", :invalid_address},
        {"host:port", :invalid_address}
      ] do
    test "returns an error for #{inspect(host)}" do
      assert JsonClient.get("http://" <> unquote(host) <> @path) ==
               {:error, unquote(Macro.escape(reason))}
    end
  end
end
