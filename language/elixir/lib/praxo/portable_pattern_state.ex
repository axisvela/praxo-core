defmodule Praxo.PortablePattern.CharSet do
  defstruct codes: MapSet.new(), non_ascii: false

  def empty, do: %__MODULE__{}

  def single(code) when code < 256, do: %__MODULE__{codes: MapSet.new([code])}
  def single(_code), do: %__MODULE__{non_ascii: true}

  def predicate(chars, negated \\ false) do
    codes = chars |> String.to_charlist() |> MapSet.new()

    codes =
      if negated do
        MapSet.difference(MapSet.new(0..255), codes)
      else
        codes
      end

    %__MODULE__{codes: codes, non_ascii: negated}
  end

  def dot do
    %__MODULE__{codes: MapSet.difference(MapSet.new(0..255), MapSet.new([10])), non_ascii: true}
  end

  def union(left, right) do
    %__MODULE__{
      codes: MapSet.union(left.codes, right.codes),
      non_ascii: left.non_ascii or right.non_ascii
    }
  end

  def overlaps?(left, right) do
    (left.non_ascii and right.non_ascii) or
      Enum.any?(left.codes, &MapSet.member?(right.codes, &1))
  end

  def add_range(set, low, high) do
    if high < low do
      raise ArgumentError, "invalid character class range"
    end

    codes =
      if low < 256 do
        last = min(high, 255)
        MapSet.union(set.codes, MapSet.new(low..last))
      else
        set.codes
      end

    %__MODULE__{codes: codes, non_ascii: set.non_ascii or high >= 256}
  end

  def negate(set) do
    %__MODULE__{
      codes: MapSet.difference(MapSet.new(0..255), set.codes),
      non_ascii: true
    }
  end
end

defmodule Praxo.PortablePattern.AtomInfo do
  defstruct charset: nil,
            first: nil,
            nullable: false,
            has_variable: false,
            inner_overlap: false,
            ambiguous: false,
            active: nil,
            overlap_count: 0,
            group: false

  def new(charset) do
    %__MODULE__{charset: charset, first: charset}
  end
end

defmodule Praxo.PortablePattern.GroupState do
  alias Praxo.PortablePattern.CharSet

  defstruct first: nil,
            branch_first: nil,
            all_chars: nil,
            nullable: true,
            any_nullable: false,
            has_alternation: false,
            ambiguous: false,
            has_variable: false,
            inner_overlap: false,
            active: nil,
            overlap_count: 0

  def new do
    empty = CharSet.empty()
    %__MODULE__{first: empty, branch_first: empty, all_chars: empty, active: empty}
  end

  defp note_branch_first(%{nullable: false} = state, _chars), do: state

  defp note_branch_first(state, chars) do
    ambiguous = state.ambiguous or (state.has_alternation and CharSet.overlaps?(state.first, chars))

    %{
      state
      | ambiguous: ambiguous,
        branch_first: CharSet.union(state.branch_first, chars)
    }
  end

  def end_branch(state) do
    %{
      state
      | any_nullable: state.any_nullable or state.nullable,
        first: CharSet.union(state.first, state.branch_first)
    }
  end

  def add_unquantified(state, atom) do
    state = note_branch_first(state, atom.first)

    state = %{
      state
      | all_chars: CharSet.union(state.all_chars, atom.charset),
        has_variable: state.has_variable or atom.has_variable
    }

    state =
      if atom.active != nil do
        atom_active = atom.active

        state =
          cond do
            not atom.nullable and not CharSet.overlaps?(state.active, atom.first) ->
              %{state | active: atom_active, overlap_count: atom.overlap_count}

            CharSet.overlaps?(state.active, atom_active) ->
              %{
                state
                | active: CharSet.union(state.active, atom_active),
                  overlap_count: max(state.overlap_count, atom.overlap_count)
              }

            true ->
              %{state | active: atom_active, overlap_count: atom.overlap_count}
          end

        if state.overlap_count > 3 do
          raise ArgumentError, "excessive overlapping variable quantifiers"
        end

        state
      else
        state
      end

    %{state | nullable: atom.nullable}
  end

  def add_variable(state, atom) do
    if atom.group do
      if atom.nullable do
        raise ArgumentError, "quantified group can match empty"
      end

      if atom.has_variable and atom.inner_overlap do
        raise ArgumentError, "nested overlapping variable quantifiers are unsupported"
      end

      if atom.ambiguous do
        raise ArgumentError, "ambiguous quantified alternation is unsupported"
      end
    end

    chars =
      if atom.group and atom.has_variable do
        atom.first
      else
        atom.charset
      end

    state = note_branch_first(state, chars)

    state = %{
      state
      | all_chars: CharSet.union(state.all_chars, atom.charset),
        has_variable: true,
        inner_overlap: state.inner_overlap or CharSet.overlaps?(state.branch_first, chars)
    }

    state =
      if atom.group and atom.has_variable and not CharSet.overlaps?(state.active, chars) do
        %{state | active: CharSet.empty(), overlap_count: 0}
      else
        state
      end

    state =
      if CharSet.overlaps?(state.active, chars) do
        %{state | active: CharSet.union(state.active, chars), overlap_count: state.overlap_count + 1}
      else
        %{state | active: chars, overlap_count: 1}
      end

    if state.overlap_count > 3 do
      raise ArgumentError, "excessive overlapping variable quantifiers"
    end

    %{state | nullable: false}
  end

  def finish(state) do
    state = end_branch(state)

    %Praxo.PortablePattern.AtomInfo{
      charset: state.all_chars,
      first: state.first,
      nullable: state.any_nullable,
      has_variable: state.has_variable,
      inner_overlap: state.inner_overlap,
      ambiguous: state.ambiguous,
      active: state.active,
      overlap_count: state.overlap_count,
      group: true
    }
  end
end

defmodule Praxo.PortablePattern.Translation do
  defstruct text: "", next: 0, charset: nil, single: nil, boundary: false
end

defmodule Praxo.PortablePattern.Quantifier do
  defstruct text: "", next: 0, minimum: 0, maximum: 0
end
