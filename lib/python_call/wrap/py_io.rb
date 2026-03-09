# frozen_string_literal: true

module PythonCall
  module Wrap
    class PyIO
      attr_reader :py, :own, :text, :line_buffering, :buflen, :ibuflen, :obuflen

      def self.finalizer(py, own)
        proc do
          next unless PythonCall::C::Context.instance.initialized?

          begin
            PythonCall::GIL.with_gil do
              method_name = own ? "close" : "flush"
              PythonCall::Core.pycall(PythonCall::Core.pygetattr(py, method_name))
            end
          rescue StandardError
            # Finalizers must never raise.
          end
        end
      end

      def self.open(py, **opts)
        io = new(py, **opts)
        return io unless block_given?

        begin
          yield io
        ensure
          io.own ? io.close : io.flush
          PythonCall::Core.pydel!(io.py) unless io.py.null?
        end
      end

      def initialize(py, own: false, text: nil, buflen: 4096, ibuflen: buflen, obuflen: buflen, line_buffering: false)
        @py = py.is_a?(Core::Py) ? py : Core.py(py)
        @own = own
        @text = text.nil? ? Core.pyhasattr?(@py, "encoding") : !!text
        @line_buffering = line_buffering
        @buflen = Integer(buflen)
        @ibuflen = Integer(ibuflen)
        @obuflen = Integer(obuflen)
        raise ArgumentError, "buflen must be positive" if @buflen <= 0
        raise ArgumentError, "ibuflen must be positive" if @ibuflen <= 0
        raise ArgumentError, "obuflen must be positive" if @obuflen <= 0

        @eof = false
        @ibuf = empty_buffer
        @obuf = empty_buffer

        ObjectSpace.define_finalizer(self, self.class.finalizer(@py, @own))
      end

      def read(size = nil)
        return read_all if size.nil?

        size = Integer(size)
        return empty_buffer if size.zero?
        return read_all if size.negative?

        fill_input_until(size)
        return empty_buffer if @ibuf.empty?

        consume_input(size)
      end

      def readline(size = -1)
        size = Integer(size) unless size.nil?
        size = -1 if size.nil?

        out = empty_buffer
        newline = text ? "\n" : "\n".b

        while size.negative? || buffer_length(out) < size
          chunk = read(1)
          break if chunk.nil? || chunk.empty?

          out << chunk
          break if chunk == newline
        end

        out
      end

      def gets(limit = nil)
        line = readline(limit.nil? ? -1 : limit)
        return nil if line.empty? && eof?

        line
      end

      def each_line(limit = nil)
        return enum_for(:each_line, limit) unless block_given?

        loop do
          line = gets(limit)
          break if line.nil?

          yield line
        end
        self
      end

      def readpartial(maxlen, outbuf = nil)
        maxlen = Integer(maxlen)
        raise ArgumentError, "maxlen must be positive" unless maxlen.positive?

        fill_input_buffer if @ibuf.empty? && !@eof
        raise EOFError if @ibuf.empty?

        assign_outbuf(outbuf, consume_input_partial(maxlen))
      end

      def sysread(maxlen, outbuf = nil)
        readpartial(maxlen, outbuf)
      end

      def readlines(hint = -1)
        hint = Integer(hint) unless hint.nil?
        hint = -1 if hint.nil?

        lines = []
        total = 0
        loop do
          line = readline
          break if line.empty?

          lines << line
          total += buffer_length(line)
          break if hint >= 0 && total >= hint
        end
        lines
      end

      def write(data)
        payload = normalize_output(data)
        return 0 if payload.empty?

        append_output_payload(payload)
        payload.bytesize
      end

      def writelines(lines)
        lines.each { |line| write(line) }
        nil
      end

      def syswrite(data)
        write(data)
      end

      def flush
        flush_output_buffer
        Core.pycall(Core.pygetattr(@py, "flush"))
        nil
      end

      def close
        flush
        Core.pycall(Core.pygetattr(@py, "close"))
        nil
      end

      def fileno
        PythonCall.pyconvert(Integer, Core.pycall(Core.pygetattr(@py, "fileno")))
      end
      alias fd fileno

      def readable?
        PythonCall.pyconvert(Object, Core.pycall(Core.pygetattr(@py, "readable")))
      end

      def writable?
        PythonCall.pyconvert(Object, Core.pycall(Core.pygetattr(@py, "writable")))
      end

      def isatty?
        PythonCall.pyconvert(Object, Core.pycall(Core.pygetattr(@py, "isatty")))
      rescue PythonCall::PythonError
        false
      end

      def open?
        !closed?
      end

      def closed?
        PythonCall.pyconvert(Object, Core.pygetattr(@py, "closed"))
      end

      def eof?
        return true if @eof
        return false unless @ibuf.empty?

        fill_input_buffer
        @eof && @ibuf.empty?
      end

      def tell
        flush_output_buffer
        if text
          raise IOError, "tell on text PyIO requires an empty input buffer" unless @ibuf.empty?

          PythonCall.pyconvert(Integer, Core.pycall(Core.pygetattr(@py, "tell")))
        else
          PythonCall.pyconvert(Integer, Core.pycall(Core.pygetattr(@py, "tell"))) - @ibuf.bytesize
        end
      end
      alias pos tell
      alias position tell

      def pos=(value)
        seek(value)
      end

      def seek(offset, whence = IO::SEEK_SET)
        flush_output_buffer
        clear_input_buffer
        @eof = false
        Core.pycall(Core.pygetattr(@py, "seek"), Integer(offset), Integer(whence))
        self
      end

      def seekstart
        seek(0, IO::SEEK_SET)
      end

      def rewind
        seekstart
      end

      def seekend
        seek(0, IO::SEEK_END)
      end

      def skip(count)
        count = Integer(count)
        flush_output_buffer

        if text
          raise IOError, "skip on text PyIO only supports non-negative counts" if count.negative?

          read(count)
        elsif count >= 0 && count <= @ibuflen
          read(count)
        else
          Core.pycall(Core.pygetattr(@py, "seek"), count - @ibuf.bytesize, IO::SEEK_CUR)
          clear_input_buffer
          @eof = false
        end
        self
      end

      def truncate(position = nil)
        position = tell if position.nil?
        seek(tell)
        Core.pycall(Core.pygetattr(@py, "truncate"), Integer(position))
        self
      end

      def readbyte
        data = read(1)
        raise EOFError if data.nil? || data.empty?

        text ? data.ord : data.getbyte(0)
      end

      def getc
        data = read(1)
        return nil if data.nil? || data.empty?

        data
      end

      def getbyte
        data = read(1)
        return nil if data.nil? || data.empty?

        data.getbyte(0)
      end

      def writebyte(byte)
        value = text ? Integer(byte).chr(Encoding::UTF_8) : Integer(byte).chr(Encoding::BINARY)
        write(value)
      end

      def ungetc(value)
        payload =
          if text
            value.is_a?(Integer) ? value.chr(Encoding::UTF_8) : value.to_s
          else
            value.is_a?(Integer) ? value.chr(Encoding::BINARY) : value.to_s.b
          end
        @ibuf = payload + @ibuf
        @eof = false
        nil
      end

      def ungetbyte(byte)
        ungetc(Integer(byte).chr(Encoding::BINARY))
      end

      def inspect
        "PyIO(text=#{text}, own=#{own}, open=#{open?})"
      end

      private

      def read_all
        out = @ibuf.dup
        clear_input_buffer

        loop do
          chunk = python_read(@ibuflen)
          break if chunk.empty?

          out << chunk
        end

        @eof = true
        out
      end

      def fill_input_until(size)
        while buffer_length(@ibuf) < size && !@eof
          fill_input_buffer
          break if @eof
        end
      end

      def fill_input_buffer
        return if @eof

        chunk = python_read(@ibuflen)
        if chunk.empty?
          @eof = true
        else
          @ibuf << chunk
        end
      end

      def consume_input(size)
        if text
          @ibuf.slice!(0, size) || empty_buffer
        else
          chunk = @ibuf.byteslice(0, size) || "".b
          @ibuf = @ibuf.byteslice(size..) || "".b
          chunk
        end
      end

      def consume_input_partial(size)
        if text
          available = @ibuf.length
          consume_input([size, available].min)
        else
          available = @ibuf.bytesize
          consume_input([size, available].min)
        end
      end

      def clear_input_buffer
        @ibuf = empty_buffer
      end

      def assign_outbuf(outbuf, value)
        return value if outbuf.nil?

        outbuf.replace(value)
        outbuf
      end

      def append_output_payload(payload)
        if text
          append_text_output(payload)
        else
          append_binary_output(payload)
        end
      end

      def append_binary_output(payload)
        remaining = payload.b

        until remaining.empty?
          flush_output_buffer if @obuf.bytesize >= @obuflen
          room = @obuflen - @obuf.bytesize
          chunk = remaining.byteslice(0, room) || "".b
          remaining = remaining.byteslice(chunk.bytesize..) || "".b

          if line_buffering
            split = last_newline_byte_index(chunk)
            unless split.nil?
              prefix = chunk.byteslice(0, split + 1) || "".b
              suffix = chunk.byteslice(split + 1..) || "".b
              @obuf << prefix
              flush_output_buffer
              remaining = suffix + remaining
              next
            end
          end

          @obuf << chunk
          flush_output_buffer if @obuf.bytesize >= @obuflen
        end
      end

      def append_text_output(payload)
        remaining = payload.dup

        until remaining.empty?
          flush_output_buffer if @obuf.bytesize >= @obuflen
          room = @obuflen - @obuf.bytesize
          chunk, remaining = take_text_prefix_by_bytes(remaining, room)

          if line_buffering
            split = last_newline_character_index(chunk)
            unless split.nil?
              prefix = chunk[0..split]
              suffix = chunk[(split + 1)..] || +""
              @obuf << prefix
              flush_output_buffer
              remaining = suffix + remaining
              next
            end
          end

          @obuf << chunk
          flush_output_buffer if @obuf.bytesize >= @obuflen
        end
      end

      def take_text_prefix_by_bytes(text_value, byte_limit)
        return [+"", text_value] if byte_limit <= 0
        return [text_value.dup, +""] if text_value.bytesize <= byte_limit

        bytes = 0
        characters = 0
        text_value.each_char do |char|
          char_bytes = char.bytesize
          break if bytes + char_bytes > byte_limit

          bytes += char_bytes
          characters += 1
        end

        if characters.zero?
          first = text_value.each_char.first
          return [first.dup, text_value.each_char.drop(1).join]
        end

        prefix = text_value.each_char.take(characters).join
        suffix = text_value.each_char.drop(characters).join
        [prefix, suffix]
      end

      def last_newline_byte_index(binary)
        cr = binary.rindex("\r".b)
        lf = binary.rindex("\n".b)
        [cr, lf].compact.max
      end

      def last_newline_character_index(text_value)
        cr = text_value.rindex("\r")
        lf = text_value.rindex("\n")
        [cr, lf].compact.max
      end

      def flush_output_buffer
        return if @obuf.empty?

        write_method = Core.pygetattr(@py, "write")
        payload = text ? @obuf : PythonCall.pybytes(@obuf.bytes)
        Core.pycall(write_method, payload)
        @obuf = empty_buffer
      end

      def python_read(size)
        value = Core.pycall(Core.pygetattr(@py, "read"), size)
        chunk = PythonCall.pyconvert(String, value)
        text ? chunk.to_s : chunk.b
      end

      def normalize_output(data)
        if text
          data.is_a?(Core::Py) ? PythonCall.pyconvert(String, data) : data.to_s
        elsif data.is_a?(Core::Py)
          PythonCall.pyconvert(String, data).b
        elsif data.is_a?(String)
          data.b
        elsif data.respond_to?(:pack)
          data.pack("C*").b
        else
          data.to_s.b
        end
      end

      def empty_buffer
        text ? +"" : +"".b
      end

      def buffer_length(buffer)
        text ? buffer.length : buffer.bytesize
      end
    end
  end
end
