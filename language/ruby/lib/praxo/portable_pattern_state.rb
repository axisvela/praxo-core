module Praxo
  module PortablePattern
    class CharSet
      attr_reader :bits, :non_ascii

      def initialize(bits = Array.new(256, false), non_ascii = false)
        @bits = bits
        @non_ascii = non_ascii
      end

      def self.empty
        new
      end

      def self.single(code)
        set = new
        if code < 256
          set.bits[code] = true
        else
          set.non_ascii = true
        end
        set
      end

      def self.predicate(chars, negated = false)
        bits = Array.new(256, false)
        chars.each_codepoint { |code| bits[code] = true if code < 256 }
        bits.map! { |bit| !bit } if negated
        new(bits, negated)
      end

      def self.dot
        bits = Array.new(256) { |index| index != 10 }
        new(bits, true)
      end

      def non_ascii=(value)
        @non_ascii = value
      end

      def copy
        self.class.new(@bits.dup, @non_ascii)
      end

      def union!(other)
        256.times { |index| @bits[index] = true if other.bits[index] }
        @non_ascii ||= other.non_ascii
        self
      end

      def overlaps?(other)
        return true if @non_ascii && other.non_ascii
        256.times { |index| return true if @bits[index] && other.bits[index] }
        false
      end

      def add_range(low, high)
        raise ArgumentError, 'invalid character class range' if high < low
        if low < 256
          finish = [high, 255].min
          (low..finish).each { |code| @bits[code] = true }
        end
        @non_ascii = true if high >= 256
        self
      end

      def negate!
        256.times { |index| @bits[index] = !@bits[index] }
        @non_ascii = true
        self
      end
    end

    class AtomInfo
      attr_accessor :charset, :first, :nullable, :has_variable,
                    :inner_overlap, :ambiguous, :active, :overlap_count, :group

      def initialize(charset, first = charset, nullable = false,
                     has_variable = false, inner_overlap = false,
                     ambiguous = false, active = nil, overlap_count = 0,
                     group = false)
        @charset = charset
        @first = first
        @nullable = nullable
        @has_variable = has_variable
        @inner_overlap = inner_overlap
        @ambiguous = ambiguous
        @active = active
        @overlap_count = overlap_count
        @group = group
      end

      def copy_with(nullable: nil)
        self.class.new(charset, first, nullable.nil? ? @nullable : nullable,
                       @has_variable, @inner_overlap, @ambiguous, @active,
                       @overlap_count, @group)
      end
    end

    class GroupState
      MAX_OVERLAPPING_QUANTIFIERS = 3

      attr_accessor :first, :branch_first, :all_chars, :nullable, :any_nullable,
                    :has_alternation, :ambiguous, :has_variable, :inner_overlap,
                    :active, :overlap_count

      def initialize
        @first = CharSet.empty
        @branch_first = CharSet.empty
        @all_chars = CharSet.empty
        @nullable = true
        @any_nullable = false
        @has_alternation = false
        @ambiguous = false
        @has_variable = false
        @inner_overlap = false
        @active = CharSet.empty
        @overlap_count = 0
      end

      def note_branch_first(chars)
        return unless @nullable
        @ambiguous = true if @has_alternation && @first.overlaps?(chars)
        @branch_first.union!(chars)
      end

      def end_branch
        @any_nullable = true if @nullable
        @first.union!(@branch_first)
      end

      def add_unquantified(atom)
        note_branch_first(atom.first)
        @all_chars.union!(atom.charset)
        @has_variable = true if atom.has_variable
        if atom.active
          if !atom.nullable && !@active.overlaps?(atom.first)
            @active = atom.active.copy
            @overlap_count = atom.overlap_count
          elsif @active.overlaps?(atom.active)
            @active.union!(atom.active)
            @overlap_count = [@overlap_count, atom.overlap_count].max
          else
            @active = atom.active.copy
            @overlap_count = atom.overlap_count
          end
          if @overlap_count > MAX_OVERLAPPING_QUANTIFIERS
            raise ArgumentError, 'excessive overlapping variable quantifiers'
          end
        end
        @nullable = atom.nullable
      end

      def add_variable(atom)
        if atom.group
          raise ArgumentError, 'quantified group can match empty' if atom.nullable
          if atom.has_variable && atom.inner_overlap
            raise ArgumentError, 'nested overlapping variable quantifiers are unsupported'
          end
          raise ArgumentError, 'ambiguous quantified alternation is unsupported' if atom.ambiguous
        end
        chars = atom.group && atom.has_variable ? atom.first : atom.charset
        note_branch_first(chars)
        @all_chars.union!(atom.charset)
        @has_variable = true
        @inner_overlap ||= @branch_first.overlaps?(chars)
        if atom.group && atom.has_variable && !@active.overlaps?(chars)
          @active = CharSet.empty
          @overlap_count = 0
        end
        if @active.overlaps?(chars)
          @active.union!(chars)
          @overlap_count += 1
        else
          @active = chars.copy
          @overlap_count = 1
        end
        if @overlap_count > MAX_OVERLAPPING_QUANTIFIERS
          raise ArgumentError, 'excessive overlapping variable quantifiers'
        end
        @nullable = false
      end

      def finish
        end_branch
        AtomInfo.new(@all_chars, @first, @any_nullable, @has_variable,
                     @inner_overlap, @ambiguous, @active.copy,
                     @overlap_count, true)
      end
    end

    Translation = Struct.new(:text, :next, :charset, :single, :boundary,
                             keyword_init: true)
    Quantifier = Struct.new(:text, :next, :minimum, :maximum,
                            keyword_init: true)
  end
end
