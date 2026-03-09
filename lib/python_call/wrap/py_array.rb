# frozen_string_literal: true

module PythonCall
  module Wrap
    class PyArray
      include Enumerable

      DEFAULT_ELEMENT_TYPE = Object.new.freeze

      attr_reader :element_type, :py, :raw_type, :view

      def self.try_convert(
        py,
        array: true,
        buffer: true,
        copy: true,
        element_type: DEFAULT_ELEMENT_TYPE,
        ndim: nil,
        mutable: nil,
        linear: nil,
        raw_type: nil
      )
        new(
          py,
          array: array,
          buffer: buffer,
          copy: copy,
          element_type: element_type,
          ndim: ndim,
          mutable: mutable,
          linear: linear,
          raw_type: raw_type
        )
      rescue PythonCall::PythonError, TypeError
        Convert::UNCONVERTED
      end

      def initialize(
        py,
        array: true,
        buffer: true,
        copy: true,
        element_type: DEFAULT_ELEMENT_TYPE,
        ndim: nil,
        mutable: nil,
        linear: nil,
        raw_type: nil
      )
        @py = py.is_a?(Core::Py) ? py : Core.py(py)
        @view, @buffer = resolve_source(@py, array: array, buffer: buffer, copy: copy)
        @shape = nil
        @strides = nil
        @raw_type = infer_raw_type
        @element_type = resolve_element_type(element_type)
        validate_constraints!(ndim: ndim, mutable: mutable, linear: linear, raw_type: raw_type)
      end

      def length
        return 1 if ndim.zero?

        shape.reduce(1, :*)
      end

      def ndim
        @buffer.ndim
      end

      def shape
        @shape ||= @buffer.shape
      end

      def strides
        @strides ||= @buffer.strides
      end

      def itemsize
        @buffer.itemsize
      end

      def format
        @buffer.format
      end

      def readonly?
        @buffer.readonly?
      end

      def bytesize
        @buffer.bytesize
      end

      def size
        shape
      end

      def empty?
        length.zero?
      end

      def mutable?
        !readonly?
      end

      def pointer
        @buffer.ptr
      end

      def element_strides
        strides.map do |stride|
          remainder = stride % itemsize
          raise TypeError, "strides are not a multiple of itemsize" unless remainder.zero?

          stride / itemsize
        end
      end

      def c_contiguous?
        strides == default_c_strides(shape, itemsize)
      end

      def f_contiguous?
        strides == default_f_strides(shape, itemsize)
      end

      def contiguous?
        c_contiguous? || f_contiguous?
      end

      def linear?
        ndim <= 1 || strides == linear_strides(shape, strides.fetch(0))
      end

      def [](*indices)
        scalar_indices = normalize_scalar_indices(indices)
        unless scalar_indices.nil?
          value = @buffer.try_read(scalar_indices)
          return coerce_loaded_value(value) unless value.equal?(Convert::UNCONVERTED)
        end

        subview = try_subview(indices)
        return subview unless subview.equal?(Convert::UNCONVERTED)

        key = normalize_index_key(indices)
        materialize_item(Core.pygetitem(@view, key))
      end

      def []=(*indices_and_value)
        raise ArgumentError, "wrong number of arguments (expected at least 2)" if indices_and_value.length < 2

        value = indices_and_value.pop
        scalar_indices = normalize_scalar_indices(indices_and_value)
        coerced_value = scalar_indices.nil? ? value : typed_value(value)
        if !scalar_indices.nil? && @buffer.try_write(scalar_indices, coerced_value)
          return value
        end

        key = normalize_index_key(indices_and_value)
        Core.pysetitem(@view, key, coerced_value)
        value
      end

      def each
        return enum_for(:each) unless block_given?

        if ndim <= 1
          shape.fetch(0, 0).times { |index| yield self[index] }
        else
          shape.first.times { |index| yield self[index] }
        end
        self
      end

      def copy(element_type: @element_type)
        target = normalize_target(element_type)
        return materialize_default if target == @element_type

        PythonCall::Convert.send(:materialize_wrapped_array, self, target)
      end

      def to_a
        materialize_default
      end

      def ==(other)
        left = materialize_default
        right = other.is_a?(self.class) ? other.to_a : other
        left == right
      end

      def inspect
        "PyArray(shape=#{shape.inspect}, format=#{format.inspect})"
      end

      def matches_target?(target)
        return false unless target.is_a?(Convert::PyArrayType)
        return false unless target.ndim.nil? || ndim == target.ndim
        return false if target.mutable == true && !mutable?
        return false if target.linear == true && !linear?
        return false unless target.raw_type.nil? || (!@raw_type.nil? && Convert.send(:target_narrower_or_equal?, @raw_type, target.raw_type))
        return false unless Convert.send(:target_narrower_or_equal?, @element_type, target.element_type)

        true
      end

      def self.from_handle(py:, view:, buffer:, element_type: Object, raw_type: nil)
        instance = allocate
        instance.instance_variable_set(:@py, py)
        instance.instance_variable_set(:@view, view)
        instance.instance_variable_set(:@buffer, buffer)
        instance.instance_variable_set(:@shape, nil)
        instance.instance_variable_set(:@strides, nil)
        instance.instance_variable_set(:@element_type, element_type)
        instance.instance_variable_set(:@raw_type, raw_type)
        instance
      end

      private

      SliceSpec = Struct.new(:start, :stop, :step, keyword_init: true)

      def materialize_default
        return [] if ndim == 1 && shape.first.to_i.zero?
        return [] if ndim.positive? && shape.include?(0)
        return materialize_nested(0, []) unless ndim.zero?

        materialize_scalar
      end

      def resolve_source(py, array:, buffer:, copy:)
        memoryview_ctor = Core.pygetattr(Core.builtins, "memoryview")

        if array && Core.pyhasattr?(py, "__array_struct__")
          begin
            return [py, ArrayStructHandle.new(py)]
          rescue PythonCall::PythonError, TypeError
            # Fall through to other array-based coercions below.
          end
        end

        if array && Core.pyhasattr?(py, "__array_interface__")
          begin
            return [py, ArrayInterfaceHandle.new(py)]
          rescue PythonCall::PythonError, TypeError
            # Fall through to buffer-based coercions below.
          end
        end

        if buffer
          begin
            view = Core.pycall(memoryview_ctor, py)
            return [view, BufferHandle.new(view)]
          rescue PythonCall::PythonError, TypeError
            # Fall through to array-based coercions below.
          end
        end

        if array && copy && Core.pyhasattr?(py, "__array__")
          coerced = Core.pycall(Core.pygetattr(py, "__array__"))
          begin
            return resolve_source(coerced, array: array, buffer: buffer, copy: false)
          rescue PythonCall::PythonError, TypeError
            # Fall through to the final failure below.
          end
        end

        raise TypeError, "cannot wrap #{Core.pytype_name(py)} as PyArray"
      end

      def materialize_item(item)
        wrapped = self.class.try_convert(item, element_type: @element_type, raw_type: @raw_type)
        return wrapped unless wrapped.equal?(Convert::UNCONVERTED)

        PythonCall.pyconvert(@element_type, item)
      end

      def materialize_nested(axis, prefix)
        Array.new(shape.fetch(axis)) do |offset|
          indices = prefix + [offset]
          if axis == ndim - 1
            self[*indices]
          else
            materialize_nested(axis + 1, indices)
          end
        end
      end

      def materialize_scalar
        value = @buffer.try_read([])
        return coerce_loaded_value(value) unless value.equal?(Convert::UNCONVERTED)

        begin
          return materialize_item(Core.pygetitem(@view, PythonCall.pytuple()))
        rescue PythonCall::PythonError
          PythonCall.pyconvert(@element_type, Core.pycall(Core.pygetattr(@view, "tolist")))
        end
      end

      def normalize_index_key(indices)
        raise ArgumentError, "wrong number of arguments (expected at least 1)" if indices.empty?

        converted = indices.map { |index| normalize_index_component(index) }
        return converted.first if converted.length == 1

        PythonCall.pytuple(*converted)
      end

      def normalize_index_component(index)
        return range_to_slice(index) if index.is_a?(Range)

        index
      end

      def try_subview(indices)
        return Convert::UNCONVERTED if indices.empty?
        return Convert::UNCONVERTED if @buffer.is_a?(BufferHandle) && @buffer.send(:indirect?)

        spec = normalize_subview_spec(indices)
        return Convert::UNCONVERTED if spec.nil?
        return Convert::UNCONVERTED if spec.all? { |item| item.is_a?(Integer) }

        offset = 0
        new_shape = []
        new_strides = []

        spec.each_with_index do |item, axis|
          stride = strides.fetch(axis)
          axis_size = shape.fetch(axis)

          if item.is_a?(Integer)
            offset += item * stride
            next
          end

          normalized = normalize_slice_spec(item, axis_size)
          offset += normalized.fetch(:start) * stride
          new_shape << normalized.fetch(:length)
          new_strides << stride * normalized.fetch(:step)
        end

        handle = SliceHandle.new(@buffer, ptr: pointer + offset, shape: new_shape, strides: new_strides)
        self.class.from_handle(
          py: @py,
          view: @view,
          buffer: handle,
          element_type: @element_type,
          raw_type: @raw_type
        )
      end

      def normalize_subview_spec(indices)
        return nil if indices.length > ndim

        spec = []
        indices.each_with_index do |index, axis|
          case index
          when Integer
            spec << normalize_axis_index(index, axis)
          when Range
            spec << range_slice_spec(index)
          when PythonCall::Slice
            spec << SliceSpec.new(start: index.start, stop: index.stop, step: index.step)
          else
            if py_slice?(index)
              spec << python_slice_spec(index)
            else
              return nil
            end
          end
        end

        (indices.length...ndim).each do |axis|
          spec << SliceSpec.new(start: 0, stop: shape.fetch(axis), step: 1)
        end

        spec
      end

      def range_slice_spec(range)
        start = range.begin
        stop = range.end

        if !stop.nil? && !range.exclude_end?
          raise TypeError, "inclusive Range slice endpoints must be Integer" unless stop.is_a?(Integer)

          stop += 1
        end

        SliceSpec.new(start: start, stop: stop, step: 1)
      end

      def py_slice?(value)
        value.is_a?(Core::Py) && Core.pyisinstance?(value, builtins_slice_type)
      end

      def builtins_slice_type
        @builtins_slice_type ||= Core.pygetattr(Core.builtins, "slice")
      end

      def python_slice_spec(value)
        SliceSpec.new(
          start: py_slice_part(value, "start"),
          stop: py_slice_part(value, "stop"),
          step: py_slice_part(value, "step")
        )
      end

      def py_slice_part(value, name)
        part = Core.pygetattr(value, name)
        return nil if PythonCall.pyis(part, PythonCall.pybuiltins.None)

        PythonCall.pyconvert(Integer, part)
      ensure
        Core.pydel!(part) if defined?(part) && part.is_a?(Core::Py)
      end

      def normalize_slice_spec(spec, axis_size)
        step = spec.step.nil? ? 1 : Integer(spec.step)
        raise IndexError, "slice step cannot be zero" if step.zero?

        if step.positive?
          start = spec.start.nil? ? 0 : normalize_slice_bound(spec.start, axis_size, inclusive_end: false)
          stop = spec.stop.nil? ? axis_size : normalize_slice_bound(spec.stop, axis_size, inclusive_end: false)
          length = stop <= start ? 0 : ((stop - start - 1) / step) + 1
        else
          start = spec.start.nil? ? axis_size - 1 : normalize_slice_bound(spec.start, axis_size, inclusive_end: true)
          stop = spec.stop.nil? ? -1 : normalize_slice_bound(spec.stop, axis_size, inclusive_end: true)
          length = start <= stop ? 0 : ((start - stop - 1) / (-step)) + 1
        end

        {start: start, step: step, length: length}
      end

      def normalize_slice_bound(bound, axis_size, inclusive_end:)
        normalized = Integer(bound)
        normalized += axis_size if normalized.negative?

        lower = inclusive_end ? -1 : 0
        upper = inclusive_end ? axis_size - 1 : axis_size
        [[normalized, lower].max, upper].min
      end

      def normalize_scalar_indices(indices)
        return [] if ndim.zero? && indices.empty?
        return nil if indices.empty?
        return nil unless indices.all? { |index| index.is_a?(Integer) }

        if ndim == 1
          return [normalize_axis_index(indices.fetch(0), 0)] if indices.length == 1

          return nil
        end

        return nil unless indices.length == ndim

        indices.each_with_index.map { |index, axis| normalize_axis_index(index, axis) }
      rescue IndexError
        nil
      end

      def normalize_axis_index(index, axis)
        axis_size = shape.fetch(axis)
        normalized = index.negative? ? axis_size + index : index
        raise IndexError, "index #{index} out of bounds for axis #{axis}" if normalized.negative? || normalized >= axis_size

        normalized
      end

      def range_to_slice(range)
        start = range.begin
        stop = range.end

        if !stop.nil? && !range.exclude_end?
          unless stop.is_a?(Integer)
            raise TypeError, "inclusive Range slice endpoints must be Integer"
          end
          stop += 1
        end

        PythonCall.pyslice(start, stop, nil)
      end

      def default_c_strides(shape, itemsize)
        stride = itemsize
        Array.new(shape.length).tap do |out|
          (shape.length - 1).downto(0) do |index|
            out[index] = stride
            stride *= shape[index]
          end
        end
      end

      def default_f_strides(shape, itemsize)
        stride = itemsize
        Array.new(shape.length).tap do |out|
          0.upto(shape.length - 1) do |index|
            out[index] = stride
            stride *= shape[index]
          end
        end
      end

      def linear_strides(shape, first_stride)
        stride = first_stride
        Array.new(shape.length).tap do |out|
          0.upto(shape.length - 1) do |index|
            out[index] = stride
            stride *= shape[index]
          end
        end
      end

      def normalize_target(target)
        PythonCall::Convert.send(:normalize_requested_type, target)
      end

      def resolve_element_type(requested)
        return normalize_target(requested.nil? ? Object : requested) unless requested.equal?(DEFAULT_ELEMENT_TYPE)

        return Object if @raw_type.nil?

        normalize_target(@raw_type)
      end

      def typed_value(value)
        return value if @element_type == Object

        typed = PythonCall::Convert.coerce_ruby_value(@element_type, value)
        return typed if @raw_type.nil? || @raw_type == Object

        PythonCall::Convert.coerce_ruby_value(@raw_type, typed)
      end

      def coerce_loaded_value(value)
        return value if @element_type == Object

        if value.is_a?(Core::Py)
          PythonCall.pyconvert(@element_type, value)
        else
          PythonCall::Convert.coerce_ruby_value(@element_type, value)
        end
      end

      def infer_raw_type
        descriptor = @buffer.send(:scalar_descriptor)
        raw_type_for_descriptor(descriptor)
      rescue NoMethodError
        nil
      end

      def raw_type_for_descriptor(descriptor)
        return nil if descriptor.nil?

        case descriptor.fetch(:kind)
        when :bool
          :boolean
        when :integer, :pointer
          Integer
        when :float16, :float
          Float
        when :complex
          Complex
        when :bytes_string, :unicode_string
          String
        when :numpy_datetime64
          temporal_inline_raw_type(PythonCall::NumpyDates::InlineDateTime64, descriptor)
        when :numpy_timedelta64
          temporal_inline_raw_type(PythonCall::NumpyDates::InlineTimeDelta64, descriptor)
        when :object
          Core::Py
        when :structured
          structured_raw_type(descriptor)
        when :array
          element_raw_type = raw_type_for_descriptor(descriptor.fetch(:element_descriptor)) || Object
          PythonCall::Convert.array_of(element_raw_type)
        else
          nil
        end
      end

      def structured_raw_type(descriptor)
        fields = descriptor.fetch(:fields)
        if descriptor.fetch(:tuple_like)
          PythonCall::Convert.tuple_of(
            fields.map { |field| raw_type_for_descriptor(field.fetch(:descriptor)) || Object }
          )
        else
          schema = {}
          fields.each do |field|
            schema[field.fetch(:name)] = raw_type_for_descriptor(field.fetch(:descriptor)) || Object
          end
          PythonCall::Convert.named_tuple_of(schema)
        end
      end

      def temporal_inline_raw_type(base, descriptor)
        base[
          descriptor.fetch(:unit),
          descriptor.fetch(:step)
        ]
      end

      def validate_constraints!(ndim:, mutable:, linear:, raw_type:)
        requested_raw_type = raw_type.nil? ? nil : normalize_target(raw_type)

        raise TypeError, "incorrect ndim, got #{ndim}, should be #{self.ndim}" unless ndim.nil? || Integer(ndim) == self.ndim
        raise TypeError, "incorrect mutable flag, got true, should be false" if mutable == true && !mutable?
        raise TypeError, "incorrect linear flag, got true, should be false" if linear == true && !linear?
        if !requested_raw_type.nil? && (@raw_type.nil? || !Convert.send(:target_narrower_or_equal?, @raw_type, requested_raw_type))
          raise TypeError, "incorrect raw type, got #{requested_raw_type.inspect}, should be #{@raw_type.inspect}"
        end

        validate_element_type!
      end

      def validate_element_type!
        return if @element_type == Object
        return if @raw_type.nil? || @raw_type == Core::Py
        return if @element_type == @raw_type
        return if numericish_target?(@element_type) && numericish_target?(@raw_type)
        return if stringish_target?(@element_type) && stringish_target?(@raw_type)
        return if temporal_inline_target?(@element_type, @raw_type)
        return if Convert.send(:target_narrower_or_equal?, @raw_type, @element_type)

        raise TypeError, "invalid element type #{@element_type.inspect} for raw PyArray type #{@raw_type.inspect}"
      end

      def numericish_target?(target)
        return true if target == :boolean
        return false unless target.is_a?(Class) || target.is_a?(Module)

        [0, 0.0, Complex(0, 0)].any? { |value| value.is_a?(target) }
      end

      def stringish_target?(target)
        return false unless target.is_a?(Class) || target.is_a?(Module)

        "".is_a?(target)
      end

      def temporal_inline_target?(target, raw_type)
        if raw_type.is_a?(Class) && raw_type <= PythonCall::NumpyDates::InlineDateTime64
          return target.is_a?(Class) && target <= PythonCall::NumpyDates::DateTime64
        end
        if raw_type.is_a?(Class) && raw_type <= PythonCall::NumpyDates::InlineTimeDelta64
          return target.is_a?(Class) && target <= PythonCall::NumpyDates::TimeDelta64
        end

        false
      end

      class BufferHandle
        INTEGER_PACK_TEMPLATES = {
          [true, 1] => "c",
          [false, 1] => "C",
          [true, 2] => {little: "s<", big: "s>"},
          [false, 2] => {little: "S<", big: "S>"},
          [true, 4] => {little: "l<", big: "l>"},
          [false, 4] => {little: "L<", big: "L>"},
          [true, 8] => {little: "q<", big: "q>"},
          [false, 8] => {little: "Q<", big: "Q>"}
        }.freeze
        FLOAT_PACK_TEMPLATES = {
          4 => {little: "e", big: "g"},
          8 => {little: "E", big: "G"}
        }.freeze

        def self.finalizer(buffer)
          proc do
            next unless PythonCall::C::Context.instance.initialized?

            begin
              PythonCall::GIL.with_gil do
                PythonCall::C::API.call(:PyBuffer_Release, buffer.to_ptr)
              end
            rescue StandardError
              # Finalizers must not raise.
            end
          end
        end

        def initialize(view)
          @buffer = C::API::Types::PyBuffer.malloc
          status = C::API.call(:PyObject_GetBuffer, view.ptr, @buffer.to_ptr, C::API::PyBUF_RECORDS_RO)
          Core.send(:check_status_zero, status, "PyObject_GetBuffer")
          ObjectSpace.define_finalizer(self, self.class.finalizer(@buffer))
          raise TypeError, "unsupported Py_buffer format #{format.inspect}" if scalar_descriptor.nil?
        end

        def ndim
          @buffer.ndim
        end

        def shape
          return [] if ndim.zero?

          if null_pointer?(@buffer.shape)
            [bytesize / itemsize]
          else
            read_ssize_array(@buffer.shape, ndim)
          end
        end

        def strides
          return [] if ndim.zero?

          if null_pointer?(@buffer.strides)
            default_c_strides(shape, itemsize)
          else
            read_ssize_array(@buffer.strides, ndim)
          end
        end

        def itemsize
          size = @buffer.itemsize.to_i
          size.zero? ? 1 : size
        end

        def format
          return "B" if null_pointer?(@buffer.format)

          @buffer.format.to_s
        end

        def readonly?
          @buffer.readonly != 0
        end

        def bytesize
          @buffer.len.to_i
        end

        def ptr
          @buffer.buf.to_i
        end

        def try_read(indices)
          return Convert::UNCONVERTED if indirect?

          descriptor = scalar_descriptor
          return Convert::UNCONVERTED if descriptor.nil?

          offset = byte_offset(indices)
          bytes = read_bytes(offset, itemsize)
          decode_scalar(descriptor, bytes)
        end

        def try_write(indices, value)
          return false if readonly? || indirect?

          descriptor = scalar_descriptor
          return false if descriptor.nil?

          offset = byte_offset(indices)
          write_scalar(offset, descriptor, value)
          true
        end

        private

        def indirect?
          !null_pointer?(@buffer.suboffsets)
        end

        def byte_offset(indices)
          return 0 if indices.empty?

          indices.zip(strides).sum { |index, stride| index * stride }
        end

        def read_bytes(offset, size)
          Fiddle::Pointer.new(@buffer.buf.to_i + offset)[0, size]
        end

        def write_bytes(offset, data)
          Fiddle::Pointer.new(@buffer.buf.to_i + offset)[0, data.bytesize] = data
        end

        def decode_scalar(descriptor, bytes)
          kind = descriptor.fetch(:kind)
          case kind
          when :bool
            bytes.unpack1("C") != 0
          when :integer
            decode_integer(bytes, descriptor)
          when :float16
            decode_float16(bytes, descriptor.fetch(:endian))
          when :float
            bytes.unpack1(descriptor.fetch(:template))
          when :complex
            component_size = descriptor.fetch(:component_size)
            if descriptor.fetch(:component_kind) == :float16
              endian = descriptor.fetch(:endian)
              real = decode_float16(bytes[0, component_size], endian)
              imag = decode_float16(bytes[component_size, component_size], endian)
            else
              component_template = descriptor.fetch(:component_template)
              real = bytes[0, component_size].unpack1(component_template)
              imag = bytes[component_size, component_size].unpack1(component_template)
            end
            Complex(real, imag)
          when :bytes_string
            decode_fixed_bytes(bytes)
          when :unicode_string
            decode_fixed_unicode(bytes, descriptor.fetch(:template))
          when :numpy_datetime64
            inline_datetime_value(bytes.unpack1(descriptor.fetch(:template)), descriptor)
          when :numpy_timedelta64
            inline_timedelta_value(bytes.unpack1(descriptor.fetch(:template)), descriptor)
          when :object
            ptr = bytes.unpack1(Core::PTR_PACK)
            return PythonCall.py(nil) if ptr.to_i.zero?

            C::API.call(:Py_IncRef, ptr)
            Core::Py.new(ptr)
          when :pointer
            bytes.unpack1(Core::PTR_PACK)
          else
            Convert::UNCONVERTED
          end
        end

        def write_scalar(offset, descriptor, value)
          kind = descriptor.fetch(:kind)
          case kind
          when :bool
            write_bytes(offset, [value ? 1 : 0].pack("C"))
          when :integer
            write_bytes(offset, encode_integer(value, descriptor))
          when :float16
            write_bytes(offset, encode_float16(Float(value), descriptor.fetch(:endian)))
          when :float
            write_bytes(offset, [Float(value)].pack(descriptor.fetch(:template)))
          when :complex
            complex = value.is_a?(Complex) ? value : Complex(value, 0)
            payload =
              if descriptor.fetch(:component_kind) == :float16
                endian = descriptor.fetch(:endian)
                encode_float16(Float(complex.real), endian) + encode_float16(Float(complex.imag), endian)
              else
                component_template = descriptor.fetch(:component_template)
                [complex.real].pack(component_template) + [complex.imag].pack(component_template)
              end
            write_bytes(offset, payload)
          when :bytes_string
            write_bytes(offset, encode_fixed_bytes(value, descriptor.fetch(:byte_length)))
          when :unicode_string
            write_bytes(
              offset,
              encode_fixed_unicode(value, descriptor.fetch(:char_length), descriptor.fetch(:template))
            )
          when :numpy_datetime64
            raw = PythonCall::NumpyDates.encode_datetime_value(
              value,
              descriptor.fetch(:unit),
              descriptor.fetch(:step)
            )
            write_bytes(offset, [raw].pack(descriptor.fetch(:template)))
          when :numpy_timedelta64
            raw = PythonCall::NumpyDates.encode_timedelta_value(
              value,
              descriptor.fetch(:unit),
              descriptor.fetch(:step)
            )
            write_bytes(offset, [raw].pack(descriptor.fetch(:template)))
          when :object
            incoming = Core.send(:to_python_ptr, value)
            begin
              previous = read_bytes(offset, Fiddle::SIZEOF_VOIDP).unpack1(Core::PTR_PACK)
              write_bytes(offset, [incoming].pack(Core::PTR_PACK))
              C::API.call(:Py_DecRef, previous) unless previous.to_i.zero?
            rescue StandardError
              C::API.call(:Py_DecRef, incoming) unless incoming.to_i.zero?
              raise
            end
          when :pointer
            write_bytes(offset, [Integer(value)].pack(Core::PTR_PACK))
          else
            raise TypeError, "unsupported PyArray scalar format #{format.inspect}"
          end
        end

        def scalar_descriptor
          @scalar_descriptor ||= begin
            endian, code = parse_format(format)
            temporal = temporal_descriptor(code, endian)
            return temporal unless temporal.nil?

            string = string_descriptor(code, endian)
            return string unless string.nil?

            case code
            when "?"
              {kind: :bool}
            when "b", "h", "i", "l", "q", "r"
              integer_descriptor(true, itemsize, endian)
            when "B", "H", "I", "L", "Q", "R"
              integer_descriptor(false, itemsize, endian)
            when "e"
              {kind: :float16, endian: resolve_endian(endian)}
            when "f", "d"
              {kind: :float, template: float_template(itemsize, endian)}
            when "Ze"
              complex_descriptor(2, endian)
            when "Zf"
              complex_descriptor(4, endian)
            when "Zd"
              complex_descriptor(8, endian)
            when "O"
              {kind: :object}
            when "P"
              {kind: :pointer}
            else
              nil
            end
          end
        end

        def parse_format(raw)
          fmt = raw.to_s
          return [:native, "B"] if fmt.empty?

          prefix = case fmt[0]
                   when "<" then :little
                   when ">" then :big
                   when "=" then :native
                   when "@" then :native
                   when "!" then :native
                   else
                     nil
                   end

          return [prefix || :native, fmt[1..]] unless prefix.nil?

          [:native, fmt]
        end

        def integer_template(signed, size, endian)
          template = INTEGER_PACK_TEMPLATES[[signed, size]]
          return nil if template.nil? && size == 16
          raise TypeError, "unsupported integer PyArray itemsize #{size}" if template.nil?
          return template if template.is_a?(String)

          template.fetch(resolve_endian(endian))
        end

        def integer_descriptor(signed, size, endian)
          descriptor = {
            kind: :integer,
            signed: signed,
            byte_length: size,
            endian: resolve_endian(endian)
          }
          template = integer_template(signed, size, endian)
          descriptor[:template] = template unless template.nil?
          descriptor
        end

        def float_template(size, endian)
          FLOAT_PACK_TEMPLATES.fetch(size) do
            raise TypeError, "unsupported float PyArray itemsize #{size}"
          end.fetch(resolve_endian(endian))
        end

        def string_descriptor(code, endian)
          match = /\A(\d+)([sw])\z/.match(code)
          return nil if match.nil?

          length = Integer(match[1])
          case match[2]
          when "w"
            {
              kind: :unicode_string,
              char_length: length,
              template: uint32_template(endian)
            }
          end
        end

        def complex_descriptor(component_size, endian)
          descriptor = {
            kind: :complex,
            component_size: component_size
          }
          if component_size == 2
            descriptor[:component_kind] = :float16
            descriptor[:endian] = resolve_endian(endian)
          else
            descriptor[:component_kind] = :float
            descriptor[:component_template] = float_template(component_size, endian)
          end
          descriptor
        end

        def temporal_descriptor(code, endian)
          match = /\A([Mm])8(?:\[(\d+)?([A-Za-z]+)\])?\z/.match(code)
          return nil if match.nil?

          kind = match[1] == "M" ? :numpy_datetime64 : :numpy_timedelta64
          {
            kind: kind,
            unit: PythonCall::NumpyDates.normalize_unit(match[3]),
            step: Integer(match[2] || 1),
            template: integer_template(true, 8, endian)
          }
        end

        def decode_integer(bytes, descriptor)
          template = descriptor[:template]
          return bytes.unpack1(template) unless template.nil?

          decode_big_integer(bytes, descriptor.fetch(:signed), descriptor.fetch(:endian))
        end

        def encode_integer(value, descriptor)
          template = descriptor[:template]
          return [Integer(value)].pack(template) unless template.nil?

          encode_big_integer(
            Integer(value),
            descriptor.fetch(:byte_length),
            descriptor.fetch(:signed),
            descriptor.fetch(:endian)
          )
        end

        def decode_big_integer(bytes, signed, endian)
          ordered = endian == :little ? bytes.bytes : bytes.bytes.reverse
          value = ordered.each_with_index.reduce(0) do |out, (byte, index)|
            out | (byte << (index * 8))
          end

          if signed && !ordered.empty? && (ordered[-1] & 0x80) != 0
            value -= 1 << (ordered.length * 8)
          end

          value
        end

        def encode_big_integer(value, byte_length, signed, endian)
          bits = byte_length * 8
          min = signed ? -(1 << (bits - 1)) : 0
          max = signed ? (1 << (bits - 1)) - 1 : (1 << bits) - 1
          raise RangeError, "integer #{value} does not fit in #{byte_length} bytes" if value < min || value > max

          encoded = value
          encoded += 1 << bits if signed && value.negative?
          bytes = Array.new(byte_length) { |index| (encoded >> (index * 8)) & 0xff }
          bytes.reverse! unless endian == :little
          bytes.pack("C*")
        end

        def resolve_endian(endian)
          return endian unless endian == :native

          little_endian_host? ? :little : :big
        end

        def uint32_template(endian)
          resolve_endian(endian) == :little ? "L<" : "L>"
        end

        def decode_float16(bytes, endian)
          bits = bytes.unpack1(resolve_endian(endian) == :little ? "S<" : "S>")
          sign = (bits & 0x8000).zero? ? 1.0 : -1.0
          exponent = (bits >> 10) & 0x1f
          fraction = bits & 0x03ff

          if exponent.zero?
            return sign.negative? ? -0.0 : 0.0 if fraction.zero?

            sign * (fraction / 1024.0) * (2**-14)
          elsif exponent == 0x1f
            fraction.zero? ? sign * Float::INFINITY : Float::NAN
          else
            sign * (1.0 + fraction / 1024.0) * (2**(exponent - 15))
          end
        end

        def encode_float16(value, endian)
          template = resolve_endian(endian) == :little ? "S<" : "S>"
          [encode_float16_bits(value)].pack(template)
        end

        def encode_float16_bits(value)
          sign = negative_float_sign_bit(value)
          magnitude = value.abs
          return sign | 0x7e00 if magnitude.nan?
          return sign | 0x7c00 if magnitude.infinite?
          return sign if magnitude.zero?

          if magnitude >= 2**-14
            fraction, exponent = Math.frexp(magnitude)
            encoded_exponent = exponent + 14
            mantissa = ((fraction * 2.0 - 1.0) * 1024.0).round(half: :even)
            if mantissa == 1024
              encoded_exponent += 1
              mantissa = 0
            end
            return sign | 0x7c00 if encoded_exponent >= 0x1f

            sign | (encoded_exponent << 10) | mantissa
          else
            mantissa = (magnitude * (2**24)).round(half: :even)
            return sign if mantissa.zero?
            return sign | 0x0400 if mantissa >= 1024

            sign | mantissa
          end
        end

        def negative_float_sign_bit(value)
          return 0 unless value.negative? || (value.zero? && (1.0 / value) == -Float::INFINITY)

          0x8000
        end

        def decode_fixed_bytes(bytes)
          bytes.dup.force_encoding(Encoding::BINARY).sub(/\x00+\z/, "")
        end

        def encode_fixed_bytes(value, byte_length)
          bytes = String(value).b.byteslice(0, byte_length) || +""
          bytes.force_encoding(Encoding::BINARY)
          bytes.ljust(byte_length, "\x00")
        end

        def decode_fixed_unicode(bytes, template)
          codepoints = bytes.unpack("#{template}*")
          codepoints.pop while !codepoints.empty? && codepoints[-1].zero?
          codepoints.pack("U*")
        end

        def inline_datetime_value(raw, descriptor)
          PythonCall::NumpyDates::InlineDateTime64[
            descriptor.fetch(:unit),
            descriptor.fetch(:step)
          ].new(raw)
        end

        def inline_timedelta_value(raw, descriptor)
          PythonCall::NumpyDates::InlineTimeDelta64[
            descriptor.fetch(:unit),
            descriptor.fetch(:step)
          ].new(raw)
        end

        def encode_fixed_unicode(value, char_length, template)
          codepoints = String(value).codepoints.first(char_length)
          codepoints.concat([0] * (char_length - codepoints.length))
          codepoints.pack("#{template}*")
        end

        def little_endian_host?
          [1].pack("S").bytes.first == 1
        end

        def default_c_strides(shape, itemsize)
          stride = itemsize
          Array.new(shape.length).tap do |out|
            (shape.length - 1).downto(0) do |index|
              out[index] = stride
              stride *= shape[index]
            end
          end
        end

        def read_ssize_array(pointer, count)
          base = Fiddle::Pointer.new(pointer.to_i)
          Array.new(count) do |index|
            base[index * Fiddle::SIZEOF_SSIZE_T, Fiddle::SIZEOF_SSIZE_T].unpack1(ssize_pack_template)
          end
        end

        def ssize_pack_template
          @ssize_pack_template ||= begin
            case Fiddle::SIZEOF_SSIZE_T
            when 4 then "l!"
            when 8 then "q"
            else raise TypeError, "unsupported ssize_t size #{Fiddle::SIZEOF_SSIZE_T}"
            end
          end
        end

        def null_pointer?(pointer)
          pointer.nil? || pointer.to_i.zero?
        end
      end

      class ArrayInterfaceHandle
        INTEGER_PACK_TEMPLATES = BufferHandle::INTEGER_PACK_TEMPLATES
        FLOAT_PACK_TEMPLATES = BufferHandle::FLOAT_PACK_TEMPLATES

        def initialize(py)
          @py = py
          @dict = Core.pygetattr(py, "__array_interface__")
          @scalar_descriptor_override = nil
          @shape = fetch_shape
          @format, @itemsize = fetch_format_and_itemsize
          @strides = fetch_strides
          @ptr, @readonly = fetch_pointer_and_readonly
          @bytesize = compute_bytesize
        end

        def ndim
          @shape.length
        end

        def shape
          @shape
        end

        def strides
          @strides
        end

        def itemsize
          @itemsize
        end

        def format
          @format
        end

        def readonly?
          @readonly
        end

        def bytesize
          @bytesize
        end

        def ptr
          @ptr
        end

        def try_read(indices)
          descriptor = scalar_descriptor
          return Convert::UNCONVERTED if descriptor.nil?

          offset = byte_offset(indices)
          bytes = read_bytes(offset, itemsize)
          decode_scalar(descriptor, bytes)
        end

        def try_write(indices, value)
          return false if readonly?

          descriptor = scalar_descriptor
          return false if descriptor.nil?

          offset = byte_offset(indices)
          write_scalar(offset, descriptor, value)
          true
        end

        private

        def fetch_shape
          shape = PythonCall.pyconvert(Array, fetch_optional("shape", []))
          Array(shape).map { |value| Integer(value) }
        end

        def fetch_strides
          raw = fetch_optional("strides", nil)
          if raw.nil? || (raw.is_a?(Core::Py) && PythonCall.pyis(raw, PythonCall.pybuiltins.None))
            default_c_strides(shape, itemsize)
          else
            PythonCall.pyconvert(Array, raw).map { |value| Integer(value) }
          end
        end

        def fetch_format_and_itemsize
          typestr = PythonCall.pyconvert(String, fetch_required("typestr"))
          format, itemsize, descriptor = parse_typestr(typestr, fetch_optional_descr)
          @scalar_descriptor_override = descriptor unless descriptor.nil?
          [format, itemsize]
        end

        def fetch_optional_descr
          raw = fetch_optional("descr", nil)
          return nil if raw.nil? || (raw.is_a?(Core::Py) && PythonCall.pyis(raw, PythonCall.pybuiltins.None))

          normalize_structured_spec(raw)
        end

        def normalize_structured_spec(value)
          if value.is_a?(Core::Py)
            return PythonCall.pyconvert(String, value) if Core.pyisinstance?(value, builtins_str_type)

            return PythonCall.pyconvert(Array, value).map { |entry| normalize_structured_spec(entry) }
          end

          return value.map { |entry| normalize_structured_spec(entry) } if value.is_a?(Array)

          value
        end

        def normalize_structured_list(value)
          if value.is_a?(Core::Py)
            PythonCall.pyconvert(Array, value).map { |entry| normalize_structured_spec(entry) }
          elsif value.is_a?(Array)
            value.map { |entry| normalize_structured_spec(entry) }
          else
            Array(value)
          end
        end

        def builtins_str_type
          @builtins_str_type ||= Core.pygetattr(Core.builtins, "str")
        end

        def fetch_pointer_and_readonly
          raise TypeError, "array interface mask is unsupported" if Core.pycontains?(@dict, "mask")

          offset_obj = fetch_optional("offset", 0)
          offset = offset_obj.is_a?(Core::Py) ? PythonCall.pyconvert(Integer, offset_obj) : Integer(offset_obj)
          raise TypeError, "array interface offset is unsupported" unless offset.zero?

          data = fetch_optional("data", nil)

          if PythonCall.pyisinstance(data, builtins_tuple_type)
            pair = PythonCall.pyconvert(Array, data)
            ptr = Integer(pair.fetch(0))
            readonly = !!pair.fetch(1, false)
            raise TypeError, "array interface data pointer is null" if ptr.zero?

            [ptr, readonly]
          else
            target =
              if data.nil? || (data.is_a?(Core::Py) && PythonCall.pyis(data, PythonCall.pybuiltins.None))
                @py
              else
                data
              end
            memoryview = Core.pycall(memoryview_ctor, target)
            buffer = BufferHandle.new(memoryview)
            ptr = buffer.ptr
            raise TypeError, "array interface data pointer is null" if ptr.zero?

            @data_memoryview = memoryview
            @data_buffer = buffer
            [ptr, buffer.readonly?]
          end
        end

        def builtins_tuple_type
          @builtins_tuple_type ||= Core.pygetattr(Core.builtins, "tuple")
        end

        def memoryview_ctor
          @memoryview_ctor ||= Core.pygetattr(Core.builtins, "memoryview")
        end

        def compute_bytesize
          return itemsize if ndim.zero?
          return 0 if shape.include?(0)

          span = shape.zip(strides).sum { |size, stride| (size - 1) * stride.abs }
          span + itemsize
        end

        def fetch_required(name)
          value = fetch_optional(name, nil)
          if value.nil? || (value.is_a?(Core::Py) && PythonCall.pyis(value, PythonCall.pybuiltins.None))
            raise TypeError, "array interface field #{name.inspect} is missing"
          end

          value
        end

        def fetch_optional(name, default)
          getter = Core.pygetattr(@dict, "get")
          Core.pycall(getter, name, default)
        end

        def parse_typestr(typestr, descr = nil)
          match = /\A([<>=@|]?)([A-Za-z])(\d*)(?:\[([^\]]+)\])?\z/.match(typestr)
          raise TypeError, "unsupported __array_interface__ typestr #{typestr.inspect}" if match.nil?

          prefix = match[1]
          ensure_supported_typestr_prefix(prefix, typestr)
          kind = match[2]
          size_text = match[3]
          suffix = match[4]
          size = size_text.empty? ? nil : Integer(size_text)

          format =
            case kind
            when "b"
              raise TypeError, "unsupported __array_interface__ bool size #{size}" unless size == 1

              "?"
            when "i"
              code_for_integer(size, signed: true)
            when "u"
              code_for_integer(size, signed: false)
            when "f"
              code_for_float(size)
            when "c"
              code_for_complex(size)
            when "S"
              raise TypeError, "__array_interface__ byte-string dtypes are unsupported"
            when "U"
              raise TypeError, "missing unicode itemsize in __array_interface__ typestr #{typestr.inspect}" if size.nil?

              "#{size}w"
            when "V"
              raise TypeError, "missing itemsize in __array_interface__ typestr #{typestr.inspect}" if size.nil?

              "V#{size}"
            when "M", "m"
              raise TypeError, "unsupported temporal __array_interface__ itemsize #{size}" unless size == 8

              suffix.nil? || suffix.empty? ? "#{kind}#{size}" : "#{kind}#{size}[#{suffix}]"
            when "O"
              "O"
            when "P"
              raise TypeError, "__array_interface__ pointer dtypes are unsupported"
            else
              "#{prefix == "|" ? "" : prefix}#{kind}"
            end

          itemsize =
            if kind == "O" || kind == "P"
              Fiddle::SIZEOF_VOIDP
            elsif kind == "U"
              raise TypeError, "missing unicode itemsize in __array_interface__ typestr #{typestr.inspect}" if size.nil?

              size * 4
            elsif size.nil?
              raise TypeError, "missing itemsize in __array_interface__ typestr #{typestr.inspect}"
            else
              size
            end

          descriptor =
            if kind == "V"
              build_structured_descriptor(descr, itemsize, typestr)
            else
              nil
            end

          [prefix == "|" ? format : "#{prefix}#{format}", itemsize, descriptor]
        end

        def ensure_supported_typestr_prefix(prefix, typestr)
          return if prefix == "|"
          raise TypeError, "unsupported __array_interface__ endianness prefix #{typestr.inspect}" unless prefix == "<" || prefix == ">"

          little = little_endian_host?
          swapped = (prefix == "<" && !little) || (prefix == ">" && little)
          raise TypeError, "byte-swapped __array_interface__ dtypes are unsupported" if swapped
        end

        def code_for_integer(size, signed:)
          table =
            if signed
              {1 => "b", 2 => "h", 4 => "i", 8 => "q", 16 => "r"}
            else
              {1 => "B", 2 => "H", 4 => "I", 8 => "Q", 16 => "R"}
            end

          table.fetch(size) do
            raise TypeError, "unsupported integer __array_interface__ itemsize #{size}"
          end
        end

        def code_for_float(size)
          {2 => "e", 4 => "f", 8 => "d"}.fetch(size) do
            raise TypeError, "unsupported float __array_interface__ itemsize #{size}"
          end
        end

        def code_for_complex(size)
          {4 => "Ze", 8 => "Zf", 16 => "Zd"}.fetch(size) do
            raise TypeError, "unsupported complex __array_interface__ itemsize #{size}"
          end
        end

        def byte_offset(indices)
          return 0 if indices.empty?

          indices.zip(strides).sum { |index, stride| index * stride }
        end

        def read_bytes(offset, size)
          Fiddle::Pointer.new(@ptr + offset)[0, size]
        end

        def write_bytes(offset, data)
          Fiddle::Pointer.new(@ptr + offset)[0, data.bytesize] = data
        end

        def decode_scalar(descriptor, bytes)
          kind = descriptor.fetch(:kind)
          case kind
          when :bool
            bytes.unpack1("C") != 0
          when :integer
            decode_integer(bytes, descriptor)
          when :float16
            decode_float16(bytes, descriptor.fetch(:endian))
          when :float
            bytes.unpack1(descriptor.fetch(:template))
          when :complex
            component_size = descriptor.fetch(:component_size)
            if descriptor.fetch(:component_kind) == :float16
              endian = descriptor.fetch(:endian)
              real = decode_float16(bytes[0, component_size], endian)
              imag = decode_float16(bytes[component_size, component_size], endian)
            else
              component_template = descriptor.fetch(:component_template)
              real = bytes[0, component_size].unpack1(component_template)
              imag = bytes[component_size, component_size].unpack1(component_template)
            end
            Complex(real, imag)
          when :bytes_string
            decode_fixed_bytes(bytes)
          when :unicode_string
            decode_fixed_unicode(bytes, descriptor.fetch(:template))
          when :structured
            decode_structured(bytes, descriptor)
          when :array
            decode_shaped(bytes, descriptor)
          when :numpy_datetime64
            inline_datetime_value(bytes.unpack1(descriptor.fetch(:template)), descriptor)
          when :numpy_timedelta64
            inline_timedelta_value(bytes.unpack1(descriptor.fetch(:template)), descriptor)
          when :object
            ptr = bytes.unpack1(Core::PTR_PACK)
            return PythonCall.py(nil) if ptr.to_i.zero?

            C::API.call(:Py_IncRef, ptr)
            Core::Py.new(ptr)
          when :pointer
            bytes.unpack1(Core::PTR_PACK)
          else
            Convert::UNCONVERTED
          end
        end

        def write_scalar(offset, descriptor, value)
          kind = descriptor.fetch(:kind)
          case kind
          when :bool
            write_bytes(offset, [value ? 1 : 0].pack("C"))
          when :integer
            write_bytes(offset, encode_integer(value, descriptor))
          when :float16
            write_bytes(offset, encode_float16(Float(value), descriptor.fetch(:endian)))
          when :float
            write_bytes(offset, [Float(value)].pack(descriptor.fetch(:template)))
          when :complex
            complex = value.is_a?(Complex) ? value : Complex(value, 0)
            payload =
              if descriptor.fetch(:component_kind) == :float16
                endian = descriptor.fetch(:endian)
                encode_float16(Float(complex.real), endian) + encode_float16(Float(complex.imag), endian)
              else
                component_template = descriptor.fetch(:component_template)
                [complex.real].pack(component_template) + [complex.imag].pack(component_template)
              end
            write_bytes(offset, payload)
          when :bytes_string
            write_bytes(offset, encode_fixed_bytes(value, descriptor.fetch(:byte_length)))
          when :unicode_string
            write_bytes(
              offset,
              encode_fixed_unicode(value, descriptor.fetch(:char_length), descriptor.fetch(:template))
            )
          when :structured
            write_bytes(offset, encode_descriptor_value(descriptor, value))
          when :array
            write_bytes(offset, encode_descriptor_value(descriptor, value))
          when :numpy_datetime64
            raw = PythonCall::NumpyDates.encode_datetime_value(
              value,
              descriptor.fetch(:unit),
              descriptor.fetch(:step)
            )
            write_bytes(offset, [raw].pack(descriptor.fetch(:template)))
          when :numpy_timedelta64
            raw = PythonCall::NumpyDates.encode_timedelta_value(
              value,
              descriptor.fetch(:unit),
              descriptor.fetch(:step)
            )
            write_bytes(offset, [raw].pack(descriptor.fetch(:template)))
          when :object
            incoming = Core.send(:to_python_ptr, value)
            begin
              previous = read_bytes(offset, Fiddle::SIZEOF_VOIDP).unpack1(Core::PTR_PACK)
              write_bytes(offset, [incoming].pack(Core::PTR_PACK))
              C::API.call(:Py_DecRef, previous) unless previous.to_i.zero?
            rescue StandardError
              C::API.call(:Py_DecRef, incoming) unless incoming.to_i.zero?
              raise
            end
          when :pointer
            write_bytes(offset, [Integer(value)].pack(Core::PTR_PACK))
          else
            raise TypeError, "unsupported PyArray scalar format #{format.inspect}"
          end
        end

        def scalar_descriptor
          return @scalar_descriptor_override unless @scalar_descriptor_override.nil?

          @scalar_descriptor ||= descriptor_for_format(format, itemsize)
        end

        def parse_format(raw)
          fmt = raw.to_s
          return [:native, "B"] if fmt.empty?

          prefix = case fmt[0]
                   when "<" then :little
                   when ">" then :big
                   when "=" then :native
                   when "@" then :native
                   when "!" then :native
                   else
                     nil
                   end

          return [prefix || :native, fmt[1..]] unless prefix.nil?

          [:native, fmt]
        end

        def integer_template(signed, size, endian)
          template = INTEGER_PACK_TEMPLATES[[signed, size]]
          return nil if template.nil? && size == 16
          raise TypeError, "unsupported integer PyArray itemsize #{size}" if template.nil?
          return template if template.is_a?(String)

          template.fetch(resolve_endian(endian))
        end

        def integer_descriptor(signed, size, endian)
          descriptor = {
            kind: :integer,
            signed: signed,
            byte_length: size,
            endian: resolve_endian(endian)
          }
          template = integer_template(signed, size, endian)
          descriptor[:template] = template unless template.nil?
          descriptor
        end

        def float_template(size, endian)
          FLOAT_PACK_TEMPLATES.fetch(size) do
            raise TypeError, "unsupported float PyArray itemsize #{size}"
          end.fetch(resolve_endian(endian))
        end

        def descriptor_for_format(format, itemsize)
          endian, code = parse_format(format)
          temporal = temporal_descriptor(code, endian)
          return temporal unless temporal.nil?

          string = string_descriptor(code, endian)
          return string unless string.nil?

          case code
          when "?"
            {kind: :bool, byte_length: 1}
          when "b", "h", "i", "l", "q", "r"
            integer_descriptor(true, itemsize, endian)
          when "B", "H", "I", "L", "Q", "R"
            integer_descriptor(false, itemsize, endian)
          when "e"
            {kind: :float16, endian: resolve_endian(endian), byte_length: itemsize}
          when "f", "d"
            {kind: :float, template: float_template(itemsize, endian), byte_length: itemsize}
          when "Ze"
            complex_descriptor(2, endian)
          when "Zf"
            complex_descriptor(4, endian)
          when "Zd"
            complex_descriptor(8, endian)
          when "O"
            {kind: :object, byte_length: Fiddle::SIZEOF_VOIDP}
          when "P"
            {kind: :pointer, byte_length: Fiddle::SIZEOF_VOIDP}
          else
            nil
          end
        end

        def string_descriptor(code, endian)
          match = /\A(\d+)([sw])\z/.match(code)
          return nil if match.nil?

          length = Integer(match[1])
          case match[2]
          when "s"
            {kind: :bytes_string, byte_length: length}
          when "w"
            {
              kind: :unicode_string,
              char_length: length,
              template: uint32_template(endian),
              byte_length: length * 4
            }
          end
        end

        def complex_descriptor(component_size, endian)
          descriptor = {
            kind: :complex,
            component_size: component_size,
            byte_length: component_size * 2
          }
          if component_size == 2
            descriptor[:component_kind] = :float16
            descriptor[:endian] = resolve_endian(endian)
          else
            descriptor[:component_kind] = :float
            descriptor[:component_template] = float_template(component_size, endian)
          end
          descriptor
        end

        def temporal_descriptor(code, endian)
          match = /\A([Mm])8(?:\[(\d+)?([A-Za-z]+)\])?\z/.match(code)
          return nil if match.nil?

          kind = match[1] == "M" ? :numpy_datetime64 : :numpy_timedelta64
          {
            kind: kind,
            unit: PythonCall::NumpyDates.normalize_unit(match[3]),
            step: Integer(match[2] || 1),
            template: integer_template(true, 8, endian),
            byte_length: 8
          }
        end

        def decode_integer(bytes, descriptor)
          template = descriptor[:template]
          return bytes.unpack1(template) unless template.nil?

          decode_big_integer(bytes, descriptor.fetch(:signed), descriptor.fetch(:endian))
        end

        def encode_integer(value, descriptor)
          template = descriptor[:template]
          return [Integer(value)].pack(template) unless template.nil?

          encode_big_integer(
            Integer(value),
            descriptor.fetch(:byte_length),
            descriptor.fetch(:signed),
            descriptor.fetch(:endian)
          )
        end

        def decode_big_integer(bytes, signed, endian)
          ordered = endian == :little ? bytes.bytes : bytes.bytes.reverse
          value = ordered.each_with_index.reduce(0) do |out, (byte, index)|
            out | (byte << (index * 8))
          end

          if signed && !ordered.empty? && (ordered[-1] & 0x80) != 0
            value -= 1 << (ordered.length * 8)
          end

          value
        end

        def encode_big_integer(value, byte_length, signed, endian)
          bits = byte_length * 8
          min = signed ? -(1 << (bits - 1)) : 0
          max = signed ? (1 << (bits - 1)) - 1 : (1 << bits) - 1
          raise RangeError, "integer #{value} does not fit in #{byte_length} bytes" if value < min || value > max

          encoded = value
          encoded += 1 << bits if signed && value.negative?
          bytes = Array.new(byte_length) { |index| (encoded >> (index * 8)) & 0xff }
          bytes.reverse! unless endian == :little
          bytes.pack("C*")
        end

        def build_structured_descriptor(descr, expected_size, typestr)
          raise TypeError, "void dtype requires descr metadata: #{typestr.inspect}" if descr.nil?

          descriptor = structured_descriptor_from_array(normalize_structured_list(descr), typestr)
          actual_size = descriptor.fetch(:byte_length)
          raise TypeError, "size mismatch: itemsize=#{expected_size} but descr size=#{actual_size}" unless actual_size == expected_size

          descriptor
        end

        def structured_descriptor_from_array(descr, context)
          fields = []
          offset = 0

          normalize_structured_list(descr).each do |item|
            entry = normalize_structured_list(item)
            raise TypeError, "invalid structured dtype entry in #{context.inspect}" if entry.length < 2

            name = structured_field_name(entry[0])
            shape = entry.length > 2 ? normalize_structured_list(entry[2]).map { |value| Integer(value) } : []
            field_spec = entry[1]

            if field_spec.is_a?(String) && void_padding_typestr?(field_spec)
              offset += void_padding_size(field_spec) * shape_product(shape)
              next
            end

            field_descriptor =
              if field_spec.is_a?(String)
                format, itemsize, nested_descriptor = parse_typestr(field_spec, nil)
                nested_descriptor || descriptor_for_format(format, itemsize)
              else
                structured_descriptor_from_array(normalize_structured_list(field_spec), context)
              end

            field_descriptor = shaped_descriptor(field_descriptor, shape) unless shape.empty?

            fields << {
              name: name,
              offset: offset,
              descriptor: field_descriptor
            }
            offset += field_descriptor.fetch(:byte_length)
          end

          {
            kind: :structured,
            byte_length: offset,
            tuple_like: fields.each_with_index.all? { |field, index| field.fetch(:name) == :"f#{index}" },
            fields: fields
          }
        end

        def structured_field_name(name_spec)
          if name_spec.is_a?(Array)
            structured_field_name(name_spec.fetch(0))
          else
            name_spec.to_sym
          end
        end

        def void_padding_typestr?(typestr)
          /\A[<>=@|]?V\d+\z/.match?(typestr)
        end

        def void_padding_size(typestr)
          Integer(typestr[/\d+\z/])
        end

        def shape_product(shape)
          shape.empty? ? 1 : shape.reduce(1, :*)
        end

        def shaped_descriptor(descriptor, shape)
          {
            kind: :array,
            shape: shape.freeze,
            element_descriptor: descriptor,
            byte_length: descriptor.fetch(:byte_length) * shape_product(shape)
          }
        end

        def resolve_endian(endian)
          return endian unless endian == :native

          little_endian_host? ? :little : :big
        end

        def uint32_template(endian)
          resolve_endian(endian) == :little ? "L<" : "L>"
        end

        def decode_float16(bytes, endian)
          bits = bytes.unpack1(resolve_endian(endian) == :little ? "S<" : "S>")
          sign = (bits & 0x8000).zero? ? 1.0 : -1.0
          exponent = (bits >> 10) & 0x1f
          fraction = bits & 0x03ff

          if exponent.zero?
            return sign.negative? ? -0.0 : 0.0 if fraction.zero?

            sign * (fraction / 1024.0) * (2**-14)
          elsif exponent == 0x1f
            fraction.zero? ? sign * Float::INFINITY : Float::NAN
          else
            sign * (1.0 + fraction / 1024.0) * (2**(exponent - 15))
          end
        end

        def encode_float16(value, endian)
          template = resolve_endian(endian) == :little ? "S<" : "S>"
          [encode_float16_bits(value)].pack(template)
        end

        def encode_float16_bits(value)
          sign = negative_float_sign_bit(value)
          magnitude = value.abs
          return sign | 0x7e00 if magnitude.nan?
          return sign | 0x7c00 if magnitude.infinite?
          return sign if magnitude.zero?

          if magnitude >= 2**-14
            fraction, exponent = Math.frexp(magnitude)
            encoded_exponent = exponent + 14
            mantissa = ((fraction * 2.0 - 1.0) * 1024.0).round(half: :even)
            if mantissa == 1024
              encoded_exponent += 1
              mantissa = 0
            end
            return sign | 0x7c00 if encoded_exponent >= 0x1f

            sign | (encoded_exponent << 10) | mantissa
          else
            mantissa = (magnitude * (2**24)).round(half: :even)
            return sign if mantissa.zero?
            return sign | 0x0400 if mantissa >= 1024

            sign | mantissa
          end
        end

        def negative_float_sign_bit(value)
          return 0 unless value.negative? || (value.zero? && (1.0 / value) == -Float::INFINITY)

          0x8000
        end

        def decode_fixed_bytes(bytes)
          bytes.dup.force_encoding(Encoding::BINARY).sub(/\x00+\z/, "")
        end

        def encode_fixed_bytes(value, byte_length)
          bytes = String(value).b.byteslice(0, byte_length) || +""
          bytes.force_encoding(Encoding::BINARY)
          bytes.ljust(byte_length, "\x00")
        end

        def decode_fixed_unicode(bytes, template)
          codepoints = bytes.unpack("#{template}*")
          codepoints.pop while !codepoints.empty? && codepoints[-1].zero?
          codepoints.pack("U*")
        end

        def encode_fixed_unicode(value, char_length, template)
          codepoints = String(value).codepoints.first(char_length)
          codepoints.concat([0] * (char_length - codepoints.length))
          codepoints.pack("#{template}*")
        end

        def inline_datetime_value(raw, descriptor)
          PythonCall::NumpyDates::InlineDateTime64[
            descriptor.fetch(:unit),
            descriptor.fetch(:step)
          ].new(raw)
        end

        def inline_timedelta_value(raw, descriptor)
          PythonCall::NumpyDates::InlineTimeDelta64[
            descriptor.fetch(:unit),
            descriptor.fetch(:step)
          ].new(raw)
        end

        def decode_structured(bytes, descriptor)
          values =
            descriptor.fetch(:fields).map do |field|
              field_descriptor = field.fetch(:descriptor)
              field_bytes = bytes.byteslice(field.fetch(:offset), field_descriptor.fetch(:byte_length))
              decode_scalar(field_descriptor, field_bytes)
            end

          if descriptor.fetch(:tuple_like)
            values
          else
            PythonCall::NamedTuple.new(
              names: descriptor.fetch(:fields).map { |field| field.fetch(:name) },
              values: values
            )
          end
        end

        def encode_structured(value, descriptor)
          fields = descriptor.fetch(:fields)
          bytes = ("\x00".b * descriptor.fetch(:byte_length))

          fields.each_with_index do |field, index|
            field_value = structured_field_value(value, field.fetch(:name), index, descriptor.fetch(:tuple_like))
            field_bytes = encode_descriptor_value(field.fetch(:descriptor), field_value)
            bytes[field.fetch(:offset), field_bytes.bytesize] = field_bytes
          end

          bytes
        end

        def decode_shaped(bytes, descriptor)
          decode_shaped_level(bytes, descriptor.fetch(:shape), descriptor.fetch(:element_descriptor))
        end

        def decode_shaped_level(bytes, shape, element_descriptor)
          step =
            if shape.length == 1
              element_descriptor.fetch(:byte_length)
            else
              element_descriptor.fetch(:byte_length) * shape_product(shape[1..])
            end

          Array.new(shape.fetch(0)) do |index|
            slice = bytes.byteslice(index * step, step)
            if shape.length == 1
              decode_scalar(element_descriptor, slice)
            else
              decode_shaped_level(slice, shape[1..], element_descriptor)
            end
          end
        end

        def encode_shaped(value, descriptor)
          encode_shaped_level(value, descriptor.fetch(:shape), descriptor.fetch(:element_descriptor))
        end

        def encode_shaped_level(value, shape, element_descriptor)
          raise TypeError, "expected Array for shaped PyArray field" unless value.is_a?(Array)
          raise TypeError, "wrong shaped PyArray field length" unless value.length == shape.fetch(0)

          if shape.length == 1
            value.map { |entry| encode_descriptor_value(element_descriptor, entry) }.join
          else
            value.map { |entry| encode_shaped_level(entry, shape[1..], element_descriptor) }.join
          end
        end

        def encode_descriptor_value(descriptor, value)
          case descriptor.fetch(:kind)
          when :bool
            [value ? 1 : 0].pack("C")
          when :integer
            [Integer(value)].pack(descriptor.fetch(:template))
          when :float16
            encode_float16(Float(value), descriptor.fetch(:endian))
          when :float
            [Float(value)].pack(descriptor.fetch(:template))
          when :complex
            complex = value.is_a?(Complex) ? value : Complex(value, 0)
            if descriptor.fetch(:component_kind) == :float16
              endian = descriptor.fetch(:endian)
              encode_float16(Float(complex.real), endian) + encode_float16(Float(complex.imag), endian)
            else
              component_template = descriptor.fetch(:component_template)
              [complex.real].pack(component_template) + [complex.imag].pack(component_template)
            end
          when :bytes_string
            encode_fixed_bytes(value, descriptor.fetch(:byte_length))
          when :unicode_string
            encode_fixed_unicode(value, descriptor.fetch(:char_length), descriptor.fetch(:template))
          when :numpy_datetime64
            raw = PythonCall::NumpyDates.encode_datetime_value(
              value,
              descriptor.fetch(:unit),
              descriptor.fetch(:step)
            )
            [raw].pack(descriptor.fetch(:template))
          when :numpy_timedelta64
            raw = PythonCall::NumpyDates.encode_timedelta_value(
              value,
              descriptor.fetch(:unit),
              descriptor.fetch(:step)
            )
            [raw].pack(descriptor.fetch(:template))
          when :pointer
            [Integer(value)].pack(Core::PTR_PACK)
          when :structured
            encode_structured(value, descriptor)
          when :array
            encode_shaped(value, descriptor)
          when :object
            raise TypeError, "structured/object PyArray write-back is unsupported"
          else
            raise TypeError, "unsupported structured PyArray descriptor #{descriptor.inspect}"
          end
        end

        def structured_field_value(value, name, index, tuple_like)
          if tuple_like
            raise TypeError, "expected Array for tuple-like structured PyArray value" unless value.is_a?(Array)

            return value.fetch(index)
          end

          case value
          when PythonCall::NamedTuple
            value.fetch(name)
          when Hash
            return value.fetch(name) if value.key?(name)
            return value.fetch(name.to_s) if value.key?(name.to_s)

            raise KeyError, "missing structured PyArray field #{name.inspect}"
          when Array
            value.fetch(index)
          else
            if value.respond_to?(name)
              value.public_send(name)
            else
              raise TypeError, "unsupported structured PyArray value #{value.inspect}"
            end
          end
        end

        def little_endian_host?
          [1].pack("S").bytes.first == 1
        end

        def default_c_strides(shape, itemsize)
          stride = itemsize
          Array.new(shape.length).tap do |out|
            (shape.length - 1).downto(0) do |index|
              out[index] = stride
              stride *= shape[index]
            end
          end
        end
      end

      class SliceHandle < ArrayInterfaceHandle
        def initialize(owner, ptr:, shape:, strides:)
          @owner = owner
          @shape = shape.freeze
          @strides = strides.freeze
          @itemsize = owner.itemsize
          @format = owner.format
          @ptr = ptr
          @readonly = owner.readonly?
          @scalar_descriptor_override = owner.send(:scalar_descriptor)
          @bytesize = compute_bytesize
        end
      end

      class ArrayStructHandle < ArrayInterfaceHandle
        def initialize(py)
          @py = py
          @capsule = Core.pygetattr(py, "__array_struct__")
          @scalar_descriptor_override = nil
          @shape = fetch_shape
          @format, @itemsize = fetch_format_and_itemsize
          @strides = fetch_strides
          @ptr, @readonly = fetch_pointer_and_readonly
          @bytesize = compute_bytesize
        end

        private

        def fetch_shape
          return [] if info.nd.to_i.zero?

          raise TypeError, "__array_struct__ shape pointer is missing" if null_pointer?(info.shape)

          read_ssize_array(info.shape, info.nd.to_i)
        end

        def fetch_strides
          return [] if ndim.zero?
          return default_c_strides(shape, itemsize) if null_pointer?(info.strides)

          read_ssize_array(info.strides, ndim)
        end

        def fetch_format_and_itemsize
          kind = info.typekind.to_i.chr
          size = info.itemsize.to_i

          if kind == "V"
            format, itemsize, descriptor = parse_typestr("|V#{size}", fetch_structured_descr)
            @scalar_descriptor_override = descriptor
            return [format, itemsize]
          end

          flags = info.flags.to_i
          if (flags & C::API::NPY_ARRAY_NOTSWAPPED).zero?
            raise TypeError, "byte-swapped __array_struct__ dtypes are unsupported"
          end

          format =
            case kind
            when "b"
              raise TypeError, "unsupported __array_struct__ bool size #{size}" unless size == 1

              "?"
            when "i"
              code_for_array_struct_integer(size, signed: true)
            when "u"
              code_for_array_struct_integer(size, signed: false)
            when "f"
              code_for_float(size)
            when "c"
              code_for_complex(size)
            when "S"
              raise TypeError, "__array_struct__ byte-string dtypes are unsupported"
            when "U"
              raise TypeError, "unsupported __array_struct__ unicode itemsize #{size}" unless (size % 4).zero?

              "#{size / 4}w"
            when "M", "m"
              raise TypeError, "__array_struct__ temporal dtypes are unsupported"
            when "O"
              raise TypeError, "unsupported __array_struct__ object pointer size #{size}" unless size == Fiddle::SIZEOF_VOIDP

              "O"
            else
              raise TypeError, "unsupported __array_struct__ dtype kind #{kind.inspect}"
            end

          [format, kind == "O" ? Fiddle::SIZEOF_VOIDP : size]
        end

        def array_interface_temporal_format(kind, size)
          raise TypeError, "unsupported __array_struct__ temporal itemsize #{size}" unless size == 8

          interface = Core.pygetattr(@py, "__array_interface__")
          typestr = Core.pygetitem(interface, "typestr")
          format, itemsize, = parse_typestr(PythonCall.pyconvert(String, typestr))
          parsed_kind = format.sub(/\A[<>=@!]/, "")[0]
          raise TypeError, "mismatched temporal dtype metadata for __array_struct__" unless parsed_kind == kind
          raise TypeError, "mismatched temporal itemsize for __array_struct__" unless itemsize == size

          format
        ensure
          Core.pydel!(interface) if defined?(interface) && interface.is_a?(Core::Py)
          Core.pydel!(typestr) if defined?(typestr) && typestr.is_a?(Core::Py)
        end

        def fetch_pointer_and_readonly
          ptr = info.data.to_i
          raise TypeError, "__array_struct__ data pointer is null" if ptr.zero?

          flags = info.flags.to_i
          readonly =
            if flags.zero? && info.typekind.to_i.chr == "V"
              array_interface_readonly_fallback
            else
              (flags & C::API::NPY_ARRAY_WRITEABLE).zero?
            end
          [ptr, readonly]
        end

        def array_interface_readonly_fallback
          interface = Core.pygetattr(@py, "__array_interface__")
          data = Core.pygetitem(interface, "data")
          pair = PythonCall.pyconvert(Array, data)
          !!pair.fetch(1, false)
        ensure
          Core.pydel!(interface) if defined?(interface) && interface.is_a?(Core::Py)
          Core.pydel!(data) if defined?(data) && data.is_a?(Core::Py)
        end

        def fetch_structured_descr
          raise TypeError, "__array_struct__ descr pointer is missing" if null_pointer?(info.descr)

          ptr = info.descr.to_i
          C::API.call(:Py_IncRef, ptr)
          py_descr = Core.pynew(ptr)
          normalize_structured_spec(py_descr)
        ensure
          Core.pydel!(py_descr) if defined?(py_descr) && py_descr.is_a?(Core::Py)
        end

        def info
          @info ||= begin
            name_ptr = C::API.call(:PyCapsule_GetName, @capsule.ptr)
            if name_ptr.to_i.zero? && C::API.call(:PyErr_Occurred).to_i != 0
              Core.send(:raise_python_error, "PyCapsule_GetName")
            end

            ptr = C::API.call(:PyCapsule_GetPointer, @capsule.ptr, name_ptr)
            Core.send(:check_not_null, ptr, "PyCapsule_GetPointer")

            struct = C::API::Types::PyArrayInterface.new(Fiddle::Pointer.new(ptr.to_i))
            raise TypeError, "unsupported __array_struct__ version #{struct.two}" unless struct.two.to_i == 2

            struct
          end
        end

        def read_ssize_array(pointer, count)
          base = Fiddle::Pointer.new(pointer.to_i)
          Array.new(count) do |index|
            base[index * Fiddle::SIZEOF_SSIZE_T, Fiddle::SIZEOF_SSIZE_T].unpack1(ssize_pack_template)
          end
        end

        def ssize_pack_template
          @ssize_pack_template ||= begin
            case Fiddle::SIZEOF_SSIZE_T
            when 4 then "l!"
            when 8 then "q"
            else raise TypeError, "unsupported ssize_t size #{Fiddle::SIZEOF_SSIZE_T}"
            end
          end
        end

        def null_pointer?(pointer)
          pointer.nil? || pointer.to_i.zero?
        end

        def code_for_array_struct_integer(size, signed:)
          raise TypeError, "unsupported __array_struct__ integer itemsize #{size}" unless [1, 2, 4, 8].include?(size)

          code_for_integer(size, signed: signed)
        end
      end
    end
  end
end
