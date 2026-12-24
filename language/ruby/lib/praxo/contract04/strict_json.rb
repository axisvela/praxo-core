require 'strscan'

module Praxo
  module Contract04
    module StrictJson
      MAX_BYTES = 1 << 20
      MAX_DEPTH = 1000

      class ParseError < StandardError
        attr_reader :code

        def initialize(code, message)
          super(message)
          @code = code
        end
      end

      class Parser
        def initialize(text)
          @scanner = StringScanner.new(text)
        end

        def parse_root
          value = parse_value(0)
          skip_ws
          raise ParseError.new('CONFIG_JSON_TRAILING', 'trailing data after JSON value') unless @scanner.eos?

          value
        end

        private

        def skip_ws
          @scanner.skip(/[ \t\n\r]*/)
        end

        def fail_invalid(message = 'configuration is not valid JSON')
          raise ParseError.new('CONFIG_JSON_INVALID', message)
        end

        def parse_value(depth)
          fail_invalid('maximum nesting exceeded') if depth > MAX_DEPTH

          skip_ws
          char = @scanner.peek(1)
          case char
          when '{' then parse_object(depth + 1)
          when '[' then parse_array(depth + 1)
          when '"' then parse_string
          when 't'
            @scanner.scan(/true/) || fail_invalid
            true
          when 'f'
            @scanner.scan(/false/) || fail_invalid
            false
          when 'n'
            @scanner.scan(/null/) || fail_invalid
            nil
          else
            if char == '-' || char =~ /[0-9]/
              parse_number
            else
              fail_invalid
            end
          end
        end

        def parse_object(depth)
          @scanner.getch
          object = {}
          skip_ws
          return object if @scanner.scan(/\}/)

          loop do
            skip_ws
            fail_invalid('object key must be a string') unless @scanner.peek(1) == '"'

            key = parse_string
            if object.key?(key)
              raise ParseError.new('CONFIG_JSON_DUPLICATE_KEY', "duplicate JSON key #{key.inspect}")
            end
            skip_ws
            @scanner.scan(/:/) || fail_invalid
            object[key] = parse_value(depth)
            skip_ws
            separator = @scanner.getch
            return object if separator == '}'

            fail_invalid unless separator == ','
          end
        end

        def parse_array(depth)
          @scanner.getch
          array = []
          skip_ws
          return array if @scanner.scan(/\]/)

          loop do
            array << parse_value(depth)
            skip_ws
            separator = @scanner.getch
            return array if separator == ']'

            fail_invalid unless separator == ','
          end
        end

        def parse_number
          raw = @scanner.scan(/-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/)
          fail_invalid('invalid JSON number') unless raw

          if raw.include?('.') || raw.include?('e') || raw.include?('E')
            number = Float(raw, exception: false)
            fail_invalid('non-finite numbers are not allowed') unless number&.finite?

            number
          else
            Integer(raw, 10)
          end
        end

        def parse_string
          @scanner.getch
          out = String.new(encoding: Encoding::UTF_8)
          until @scanner.eos?
            chunk = @scanner.scan(/[^"\\]+/)
            if chunk
              chunk.each_byte { |byte| fail_invalid('unescaped control character') if byte < 0x20 }
              out << chunk
              next
            end

            marker = @scanner.getch
            return out if marker == '"'
            fail_invalid unless marker == '\\'

            escape = @scanner.getch
            fail_invalid unless escape

            case escape
            when '"' then out << '"'
            when '\\' then out << '\\'
            when '/' then out << '/'
            when 'b' then out << "\b"
            when 'f' then out << "\f"
            when 'n' then out << "\n"
            when 'r' then out << "\r"
            when 't' then out << "\t"
            when 'u' then append_unicode(out)
            else fail_invalid('invalid escape sequence')
            end
          end
          fail_invalid('unterminated string')
        end

        def append_unicode(out)
          code = read_hex4
          if code.between?(0xD800, 0xDBFF)
            fail_invalid('unpaired surrogate') unless @scanner.scan(/\\u/)

            low = read_hex4
            fail_invalid('unpaired surrogate') unless low.between?(0xDC00, 0xDFFF)

            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
          elsif code.between?(0xDC00, 0xDFFF)
            fail_invalid('unpaired surrogate')
          end
          out << [code].pack('U')
        end

        def read_hex4
          hex = @scanner.scan(/[0-9a-fA-F]{4}/)
          fail_invalid('invalid unicode escape') unless hex

          hex.to_i(16)
        end
      end

      module_function

      def parse_bytes(bytes)
        raw = bytes.dup.force_encoding(Encoding::BINARY)
        raise ParseError.new('CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit') if raw.bytesize > MAX_BYTES

        text = raw.force_encoding(Encoding::UTF_8)
        raise ParseError.new('CONFIG_JSON_INVALID_UTF8', 'configuration is not valid UTF-8') unless text.valid_encoding?

        Parser.new(text).parse_root
      end

      def load_document_bytes(bytes)
        value = parse_bytes(bytes)
        raise ParseError.new('CONFIG_JSON_NOT_OBJECT', 'configuration must be a JSON object') unless value.is_a?(Hash)

        value
      end

      def parse_text(text)
        parse_bytes(text.to_s)
      end

      def load_document_file(path)
        File.open(path, 'rb') do |file|
          data = file.read(MAX_BYTES + 1) || ''.dup
          raise ParseError.new('CONFIG_JSON_TOO_LARGE', 'configuration exceeds the input limit') if data.bytesize > MAX_BYTES

          load_document_bytes(data)
        end
      end

      def finite?(value)
        case value
        when Float then value.finite?
        when Array then value.all? { |item| finite?(item) }
        when Hash then value.each_value.all? { |item| finite?(item) }
        else true
        end
      end
    end
  end
end
