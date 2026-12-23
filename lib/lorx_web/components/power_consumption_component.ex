defmodule LorxWeb.PowerConsumptionComponent do
  use LorxWeb, :live_component

  def mount(socket) do
    {:ok,
     assign(socket,
       current_consumption: nil,
       external_temp: nil,
       external_configured?: false,
       current: nil
     )}
  end

  def update(%{power: {:ok, reading}}, socket) do
    {:ok, assign(socket, current_consumption: reading.act_power / 1000, current: reading.current)}
  end

  def update(%{power: {:error, _reason}}, socket) do
    {:ok, assign(socket, current_consumption: :error, current: :error)}
  end

  def update(assigns, socket) do
    {:ok, assign(socket, Map.take(assigns, [:external_temp, :external_configured?]))}
  end

  def render(assigns) do
    ~H"""
    <div class="card bg-base-100 shadow-xl">
      <div class="card-body flex flex-row">
        <div class="grid grid-cols-3 gap-4 w-full">
          <div class="text-center">
            <div class="text-sm text-gray-500 mb-1">Potenza</div>
            <%= case @current_consumption do %>
              <% nil -> %>
                <div class="text-gray-500">--</div>
              <% :error -> %>
                <div class="text-red-600">Errore</div>
              <% kilowatt -> %>
                <div class="text-xl font-bold">
                  {:erlang.float_to_binary(kilowatt, decimals: 3)} kW
                </div>
            <% end %>
          </div>

          <div class="text-center">
            <div class="text-sm text-gray-500 mb-1">Temperatura Esterna</div>
            <%= cond do %>
              <% @external_temp == :error -> %>
                <div class="text-red-600">Errore</div>
              <% is_number(@external_temp) -> %>
                <div class="text-xl font-bold">{Float.round(@external_temp * 1.0, 1)} °C</div>
              <% true -> %>
                <div class="text-gray-500">--</div>
            <% end %>
            <%= unless @external_configured? do %>
              <div class="text-sm text-gray-500">Non configurato</div>
            <% end %>
          </div>

          <div class="text-center">
            <div class="text-sm text-gray-500 mb-1">Corrente</div>
            <%= case @current do %>
              <% nil -> %>
                <div class="text-gray-500">--</div>
              <% :error -> %>
                <div class="text-red-600">Errore</div>
              <% ampere -> %>
                <div class="text-xl font-bold">{Float.round(ampere, 2)} A</div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
