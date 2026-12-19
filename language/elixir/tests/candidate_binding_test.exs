defmodule Praxo.CandidateBindingTests do
  alias Praxo.{Agent, Models}
  alias Praxo.Candidate.{Options, Runner}

  def run do
    test_assembly_binds_tool_instances()
    IO.puts("elixir candidate binding tests passed")
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: raise(message)

  defp allow_policy, do: fn _action -> Models.decision(true) end

  defp test_assembly_binds_tool_instances do
    parent = self()

    for mode <- [:named, :all_registered] do
      original_ref = :atomics.new(1, [])
      replacement_ref = :atomics.new(1, [])

      original =
        Agent.new_tool("echo", "original", fn _arguments ->
          :atomics.add(original_ref, 1, 1)
          "original"
        end)

      replacement =
        Agent.new_tool("echo", "replacement", fn _arguments ->
          :atomics.add(replacement_ref, 1, 1)
          "replacement"
        end)

      steps = :atomics.new(1, [])

      model = fn request ->
        advertised =
          Enum.map(request.tools, fn spec -> {spec.name, spec.description} end)

        send(parent, {:advertised, mode, advertised})

        if :atomics.add_get(steps, 1, 1) == 1 do
          {:ok,
           Models.response(
             Models.message_assistant("", [Models.tool_call("c1", "echo", %{})])
           )}
        else
          {:ok, Models.response(Models.message_assistant("done"))}
        end
      end

      options = %Options{
        model: model,
        policy: allow_policy(),
        tools: [original],
        allowed_tools: nil
      }

      options = Options.all_registered_tools(options)

      options =
        case mode do
          :named -> %{options | allowed_tools: ["echo"]}
          :all_registered -> options
        end

      options = %{options | tools: [replacement]}

      {:ok, result, _} = Runner.run(options, Models.session("binding"), "go")
      check(result.output == "done", "#{mode} binding output")

      receive do
        {:advertised, ^mode, advertised} ->
          check(advertised == [{"echo", "original"}], "#{mode} binding specs original")
      after
        1000 -> raise("#{mode} missing advertised specs")
      end

      check(:atomics.get(original_ref, 1) == 1, "#{mode} invokes original tool")
      check(:atomics.get(replacement_ref, 1) == 0, "#{mode} replacement not invoked")
    end
  end
end
