defmodule Praxo.Conformance.Contract do
  @spec_version "0.3.0"

  def spec_version, do: @spec_version

  def vectors(root \\ ".") do
    spec = Path.join(root, "spec")
    catalog = File.read!(Path.join(spec, "contract-versions.json")) |> Praxo.Json.parse!()

    if catalog["schema"] != 1 do
      raise "unsupported contract catalog schema"
    end

    versions = catalog["versions"]

    if not is_map(versions) do
      raise "missing contract versions"
    end

    active = File.read!(Path.join(spec, "SPEC_VERSION")) |> String.trim()

    selected =
      versions
      |> Enum.filter(fn {_key, entry} -> is_map(entry) and entry["status"] == "active" end)
      |> Enum.map(fn {key, _entry} -> key end)
      |> Enum.sort()

    if selected != [active] do
      raise "contract catalog does not match SPEC_VERSION"
    end

    entry = versions[@spec_version]

    if not is_map(entry) or entry["status"] not in ["active", "supported"] do
      raise "SDK contract is not active or supported"
    end

    directory = entry["vectors"]

    if not is_binary(directory) or directory == "" or
         Path.type(directory) != :relative or String.contains?(directory, "..") do
      raise "invalid contract vector directory"
    end

    base = Path.expand(spec)
    vectors = Path.expand(Path.join(spec, directory))

    separator =
      if vectors != base and String.starts_with?(vectors, base) do
        String.at(vectors, String.length(base))
      end

    if vectors != base and separator not in ["/", "\\"] do
      raise "invalid contract vector directory"
    end

    if not File.dir?(vectors) do
      raise "invalid contract vector directory"
    end

    vectors
  end
end
