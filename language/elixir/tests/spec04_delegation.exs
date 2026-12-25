defmodule Praxo.Spec04.Delegation do
  import Praxo.Spec04.Support
  alias Praxo.Contract04.Delegation, as: D

  def run do
    f = fixture("delegation.json")
    check(length(f["cases"]) == 17, "delegation cardinality")

    for c <- f["cases"] do
      root = Map.merge(f["root"], c["root"] || %{})
      {:ok, manager} = D.start(root, paused: true)
      handles = %{"root" => D.root(manager)}

      Enum.reduce(c["steps"], handles, fn step, handles ->
        id = step["id"]
        parent = Map.get(handles, step["parent"], make_ref())
        node = Map.get(handles, id, make_ref())

        {result, handles} =
          case step["op"] do
            "launch" ->
              case D.launch(manager, parent, step) do
                {"admitted", h} -> {"admitted", Map.put(handles, id, h)}
                reason -> {reason, handles}
              end

            "reserve" ->
              case D.reserve(manager, node, step["unit"], step["tool"], %{}, step["reservation"]) do
                {"reserved", _} -> {"reserved", handles}
                reason -> {reason, handles}
              end

            "dispatch" ->
              {D.dispatch(manager, step["reservation"]), handles}

            "release" ->
              {D.release(manager, step["reservation"]), handles}

            "cancel" ->
              {D.cancel(manager, node), handles}

            "call" ->
              {D.call(manager, node, step["unit"], step["tool"]), handles}
          end

        check(result == step["expect"], "#{c["id"]} #{inspect(step)} got #{inspect(result)}")
        handles
      end)

      actual = D.snapshot(manager)
      check(actual.consumed == c["expect"]["consumed"], "#{c["id"]} consumed #{inspect(actual)}")
      check(actual.effects == c["expect"]["effects"], "#{c["id"]} effects")
      D.stop(manager)
    end

    IO.puts("spec04 delegation traces=17 passed")
  end
end
