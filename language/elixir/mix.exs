defmodule Praxo.MixProject do
  use Mix.Project

  def project do
    [
      app: :praxo_core,
      version: "0.25.0",
      elixir: "~> 1.14",
      start_permanent: Mix.env() == :prod,
      description: "PRAXO-CORE (praxocore): embeddable native Elixir AI agent framework with tool calling, policy hooks, approvals, checkpoints, and events",
      package: package(),
      docs: docs(),
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:inets, :ssl]]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => "https://github.com/axisvela/praxo-core"},
      files: ~w(lib api tool tests/spec04_*.exs tests/run_spec04.exs README.md REGISTRY.md llms.txt llms.md CHANGELOG.md PUBLISHING.md LICENSE mix.exs)
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: [
        "README.md",
        "CHANGELOG.md",
        "PUBLISHING.md",
        "SETUP.md",
        "LICENSE",
        "api/0.7.0.txt"
      ],
      skip_undefined_reference_warnings_on: ["README.md"]
    ]
  end

  defp deps do
    [
      {:ex_doc, "~> 0.34", only: :docs, runtime: false}
    ]
  end
end
