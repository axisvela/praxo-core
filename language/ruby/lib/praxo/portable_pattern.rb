require_relative 'portable_pattern_state'

module Praxo
  module PortablePattern
    MAX_REPEAT = 1000
    MAX_DEPTH = 32
    CLASS_PUNCTUATION = '[]\\^-'
    OUTSIDE_PUNCTUATION = '.[]{}()*+?^$|\\'
    WORD_CHARS = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_'
    SPACE_CHARS = " \t\n\f\r"
    WORD_BOUNDARY = '(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))'
    NON_WORD_BOUNDARY = '(?:(?<![A-Za-z0-9_])(?![A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?=[A-Za-z0-9_]))'

    def self.compile(pattern)
      Regexp.new(translate(pattern))
    end

    def self.translate(pattern)
      Translator.new(pattern).run
    end

    def self.is_escape_alnum(code)
      return false if code.nil?
      if code < 128
        (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
          (code >= 97 && code <= 122)
      else
        (code >= 0x00C0 && code <= 0x02FF) ||
          (code >= 0x0370 && code <= 0x1FFF) ||
          (code >= 0x2C00 && code <= 0x2FFF) ||
          (code >= 0x3040 && code <= 0x30FF) ||
          (code >= 0x3400 && code <= 0x9FFF) ||
          (code >= 0xAC00 && code <= 0xD7AF) ||
          (code >= 0xF900 && code <= 0xFAFF) ||
          (code >= 0x20000 && code <= 0x2FA1F)
      end
    end

    def self.hex_value(code)
      return code - 48 if code >= 48 && code <= 57
      return code - 97 + 10 if code >= 97 && code <= 102
      return code - 65 + 10 if code >= 65 && code <= 70
      -1
    end

    class Translator
      def initialize(pattern)
        @chars = pattern.codepoints
        @output = +''
        @stack = [GroupState.new]
        @last_atom = nil
        @index = 0
      end

      def run
        while @index < @chars.length
          ch = @chars[@index]
          if ch == 92
            flush_atom
            escaped = translate_escape(@index, false)
            @output << escaped.text
            @index = escaped.next
            @last_atom = AtomInfo.new(escaped.charset, escaped.charset,
                                      escaped.boundary ? true : false)
          elsif ch == 91
            flush_atom
            translated = translate_class(@index)
            @output << translated.text
            @index = translated.next
            @last_atom = AtomInfo.new(translated.charset)
          elsif ch == 40
            flush_atom
            if @stack.length >= MAX_DEPTH
              raise ArgumentError, 'group nesting exceeds 32'
            end
            if starts_with(@index, '(?:')
              @output << '(?:'
              @index += 3
            elsif @chars[@index + 1] == 63
              raise ArgumentError, "unsupported regex syntax: '(?' construct"
            else
              @output << '('
              @index += 1
            end
            @stack << GroupState.new
          elsif ch == 41
            raise ArgumentError, "unbalanced ')'" if @stack.length == 1
            flush_atom
            group_state = @stack.pop
            @output << ')'
            @index += 1
            @last_atom = group_state.finish
          elsif ch == 124
            flush_atom
            group_state = @stack.last
            group_state.end_branch
            group_state.has_alternation = true
            group_state.ambiguous = true if group_state.nullable
            group_state.branch_first = CharSet.empty
            group_state.nullable = true
            group_state.active = CharSet.empty
            group_state.overlap_count = 0
            @output << '|'
            @index += 1
          elsif ch == 42 || ch == 43 || ch == 63
            raise ArgumentError, 'quantifier has no target' unless @last_atom
            @output << ch.chr(Encoding::UTF_8)
            @index += 1
            @index = consume_lazy(@index)
            atom = @last_atom
            @last_atom = nil
            if ch == 63
              @stack.last.add_unquantified(atom.copy_with(nullable: true))
            else
              @stack.last.add_variable(atom)
            end
          elsif ch == 123
            raise ArgumentError, 'quantifier has no target' unless @last_atom
            quantifier = translate_quantifier(@index)
            @output << quantifier.text
            @index = quantifier.next
            @index = consume_lazy(@index)
            atom = @last_atom
            @last_atom = nil
            if !quantifier.maximum.nil? && quantifier.maximum <= 1
              if quantifier.minimum.zero?
                @stack.last.add_unquantified(atom.copy_with(nullable: true))
              else
                @stack.last.add_unquantified(atom)
              end
            else
              @stack.last.add_variable(atom)
            end
          elsif ch == 94
            flush_atom
            @output << %q{\A}
            @index += 1
          elsif ch == 36
            flush_atom
            @output << %q{\z}
            @index += 1
          elsif ch == 46
            flush_atom
            @output << %q{[^\n]}
            @index += 1
            @last_atom = AtomInfo.new(CharSet.dot)
          elsif ch == 93
            raise ArgumentError, "unmatched ']'"
          else
            flush_atom
            @output << ch.chr(Encoding::UTF_8)
            @index += 1
            @last_atom = AtomInfo.new(CharSet.single(ch))
          end
        end
        flush_atom
        raise ArgumentError, "unbalanced '('" if @stack.length != 1
        @output
      end

      private

      def flush_atom
        return unless @last_atom
        atom = @last_atom
        @last_atom = nil
        @stack.last.add_unquantified(atom)
      end

      def starts_with(index, prefix)
        prefix.codepoints.each_with_index.all? do |code, offset|
          @chars[index + offset] == code
        end
      end

      def consume_lazy(index)
        if @chars[index] == 63
          @output << '?'
          return index + 1
        end
        if @chars[index] == 43
          raise ArgumentError, 'possessive quantifiers are unsupported'
        end
        index
      end

      def parse_repeat(start, finish)
        value = 0
        (start...finish).each do |cursor|
          value = value * 10 + (@chars[cursor] - 48)
          value = MAX_REPEAT + 1 if value > MAX_REPEAT
        end
        value
      end

      def translate_quantifier(start)
        cursor = start + 1
        start_min = cursor
        cursor += 1 while cursor < @chars.length && ascii_digit?(@chars[cursor])
        raise ArgumentError, "invalid '{' quantifier" if cursor == start_min
        minimum = parse_repeat(start_min, cursor)
        maximum = minimum
        if @chars[cursor] == 44
          cursor += 1
          start_max = cursor
          cursor += 1 while cursor < @chars.length && ascii_digit?(@chars[cursor])
          maximum = cursor > start_max ? parse_repeat(start_max, cursor) : nil
        end
        if cursor >= @chars.length || @chars[cursor] != 125
          raise ArgumentError, "unterminated '{' quantifier"
        end
        if minimum > MAX_REPEAT || (!maximum.nil? && maximum > MAX_REPEAT)
          raise ArgumentError, 'repeat count exceeds 1000'
        end
        if !maximum.nil? && maximum < minimum
          raise ArgumentError, 'invalid repeat range'
        end
        text = @chars[start..cursor].map { |code| code.chr(Encoding::UTF_8) }.join
        Quantifier.new(text: text, next: cursor + 1, minimum: minimum,
                       maximum: maximum)
      end

      def ascii_digit?(code)
        code >= 48 && code <= 57
      end

      def single_translation(code, text, next_index)
        Translation.new(text: text, next: next_index,
                        charset: CharSet.single(code), single: code,
                        boundary: false)
      end

      def translate_escape(start, in_class)
        next_code = @chars[start + 1]
        raise ArgumentError, 'trailing backslash' if next_code.nil?
        case next_code
        when 100
          Translation.new(text: in_class ? '0-9' : '[0-9]', next: start + 2,
                          charset: CharSet.predicate('0123456789'))
        when 68
          if in_class
            raise ArgumentError, 'unsupported negated shorthand inside class'
          end
          Translation.new(text: '[^0-9]', next: start + 2,
                          charset: CharSet.predicate('0123456789', true))
        when 119
          Translation.new(text: in_class ? 'A-Za-z0-9_' : '[A-Za-z0-9_]',
                          next: start + 2, charset: CharSet.predicate(WORD_CHARS))
        when 87
          if in_class
            raise ArgumentError, 'unsupported negated shorthand inside class'
          end
          Translation.new(text: '[^A-Za-z0-9_]', next: start + 2,
                          charset: CharSet.predicate(WORD_CHARS, true))
        when 115
          Translation.new(text: in_class ? ' \\t\\n\\f\\r' : '[ \\t\\n\\f\\r]',
                          next: start + 2, charset: CharSet.predicate(SPACE_CHARS))
        when 83
          if in_class
            raise ArgumentError, 'unsupported negated shorthand inside class'
          end
          Translation.new(text: '[^ \\t\\n\\f\\r]', next: start + 2,
                          charset: CharSet.predicate(SPACE_CHARS, true))
        when 98, 66
          if in_class
            raise ArgumentError, 'word boundary inside class unsupported'
          end
          Translation.new(
            text: next_code == 98 ? WORD_BOUNDARY : NON_WORD_BOUNDARY,
            next: start + 2, charset: CharSet.empty, boundary: true
          )
        when 110
          single_translation(10, %q{\n}, start + 2)
        when 114
          single_translation(13, %q{\r}, start + 2)
        when 116
          single_translation(9, %q{\t}, start + 2)
        when 102
          single_translation(12, %q{\f}, start + 2)
        when 120
          raise ArgumentError, 'invalid hex escape' if start + 4 > @chars.length
          high = PortablePattern.hex_value(@chars[start + 2])
          low = PortablePattern.hex_value(@chars[start + 3])
          raise ArgumentError, 'invalid hex escape' if high.negative? || low.negative?
          value = (high << 4) | low
          text = %q{\x} + @chars[start + 2, 2].map { |code| code.chr(Encoding::UTF_8) }.join
          single_translation(value, text, start + 4)
        else
          if PortablePattern.is_escape_alnum(next_code) || next_code == 95
            raise ArgumentError, 'unsupported regex escape'
          end
          char = next_code.chr(Encoding::UTF_8)
          text =
            if in_class
              CLASS_PUNCTUATION.include?(char) ? "\\#{char}" : char
            elsif OUTSIDE_PUNCTUATION.include?(char)
              "\\#{char}"
            else
              char
            end
          single_translation(next_code, text, start + 2)
        end
      end

      def translate_class(start)
        text = +'['
        cursor = start + 1
        negated = @chars[cursor] == 94
        if negated
          text << '^'
          cursor += 1
        end
        content = false
        accumulated = CharSet.empty
        previous = nil
        while cursor < @chars.length
          ch = @chars[cursor]
          if ch == 93
            raise ArgumentError, 'empty character class' unless content
            text << ']'
            accumulated.negate! if negated
            return Translation.new(text: text, next: cursor + 1,
                                   charset: accumulated)
          end
          if ch == 45 && previous && cursor + 1 < @chars.length &&
             @chars[cursor + 1] != 93
            next_ch = @chars[cursor + 1]
            if next_ch == 92
              escaped = translate_escape(cursor + 1, true)
              raise ArgumentError, 'unsupported character class range' if escaped.single.nil?
              high = escaped.single
              high_text = escaped.text
              cursor = escaped.next
            else
              high = next_ch
              high_text = next_ch.chr(Encoding::UTF_8)
              cursor += 2
            end
            if previous.single.nil?
              raise ArgumentError, 'unsupported character class range'
            end
            low = previous.single
            raise ArgumentError, 'invalid character class range' if high < low
            text << '-' << high_text
            accumulated.add_range(low, high)
            previous = nil
            content = true
            next
          end
          atom =
            if ch == 92
              translated = translate_escape(cursor, true)
              cursor = translated.next
              translated
            elsif ch == 91
              cursor += 1
              Translation.new(text: '\\[', next: cursor,
                              charset: CharSet.single(91), single: 91)
            else
              cursor += 1
              Translation.new(text: ch.chr(Encoding::UTF_8), next: cursor,
                              charset: CharSet.single(ch), single: ch)
            end
          text << atom.text
          accumulated.union!(atom.charset)
          previous = atom
          content = true
        end
        raise ArgumentError, 'unterminated character class'
      end
    end
  end
end
