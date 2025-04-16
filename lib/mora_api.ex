defmodule MoraApi do
  def controller do
    quote do
      use Phoenix.Controller, namespace: MoraApi

      import Plug.Conn
      import Phoenix.Controller
    end
  end

  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
