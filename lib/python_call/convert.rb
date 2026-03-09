# frozen_string_literal: true

require "set"
require "date"

module PythonCall
  module Convert
    extend self

    PYCONVERT_PRIORITY_WRAP = 400
    PYCONVERT_PRIORITY_ARRAY = 300
    PYCONVERT_PRIORITY_CANONICAL = 200
    PYCONVERT_PRIORITY_NORMAL = 0
    PYCONVERT_PRIORITY_FALLBACK = -100

    Rule = Struct.new(:pytypename, :target, :converter, :priority, :order)
    BoundRule = Struct.new(:target, :converter)

    class UnionType
      attr_reader :types

      def initialize(types)
        @types = types.freeze
      end

      def ==(other)
        other.is_a?(UnionType) && other.types == types
      end
      alias eql? ==

      def hash
        [self.class, types].hash
      end

      def inspect
        rendered = types.map { |type| type.respond_to?(:name) && type.name ? type.name : type.inspect }
        "PythonCall.pyunion(#{rendered.join(', ')})"
      end
      alias to_s inspect
    end

    class ArrayType
      attr_reader :element_type

      def initialize(element_type)
        @element_type = element_type
      end

      def ==(other)
        other.is_a?(ArrayType) && other.element_type == element_type
      end
      alias eql? ==

      def hash
        [self.class, element_type].hash
      end

      def inspect
        rendered = element_type.respond_to?(:name) && element_type.name ? element_type.name : element_type.inspect
        "PythonCall.pyarrayof(#{rendered})"
      end
      alias to_s inspect
    end

    class SetType
      attr_reader :element_type

      def initialize(element_type)
        @element_type = element_type
      end

      def ==(other)
        other.is_a?(SetType) && other.element_type == element_type
      end
      alias eql? ==

      def hash
        [self.class, element_type].hash
      end

      def inspect
        rendered = element_type.respond_to?(:name) && element_type.name ? element_type.name : element_type.inspect
        "PythonCall.pysetof(#{rendered})"
      end
      alias to_s inspect
    end

    class HashType
      attr_reader :key_type, :value_type

      def initialize(key_type, value_type)
        @key_type = key_type
        @value_type = value_type
      end

      def ==(other)
        other.is_a?(HashType) && other.key_type == key_type && other.value_type == value_type
      end
      alias eql? ==

      def hash
        [self.class, key_type, value_type].hash
      end

      def inspect
        rendered_key = key_type.respond_to?(:name) && key_type.name ? key_type.name : key_type.inspect
        rendered_value = value_type.respond_to?(:name) && value_type.name ? value_type.name : value_type.inspect
        "PythonCall.pyhashof(#{rendered_key}, #{rendered_value})"
      end
      alias to_s inspect
    end

    class PairType
      attr_reader :key_type, :value_type

      def initialize(key_type, value_type)
        @key_type = key_type
        @value_type = value_type
      end

      def ==(other)
        other.is_a?(PairType) && other.key_type == key_type && other.value_type == value_type
      end
      alias eql? ==

      def hash
        [self.class, key_type, value_type].hash
      end

      def inspect
        rendered_key = key_type.respond_to?(:name) && key_type.name ? key_type.name : key_type.inspect
        rendered_value = value_type.respond_to?(:name) && value_type.name ? value_type.name : value_type.inspect
        "PythonCall.pypairof(#{rendered_key}, #{rendered_value})"
      end
      alias to_s inspect
    end

    class TupleType
      attr_reader :types, :rest_type

      def initialize(types, rest_type: nil)
        @types = types.freeze
        @rest_type = rest_type
      end

      def ==(other)
        other.is_a?(TupleType) && other.types == types && other.rest_type == rest_type
      end
      alias eql? ==

      def hash
        [self.class, types, rest_type].hash
      end

      def inspect
        rendered = types.map { |type| type.respond_to?(:name) && type.name ? type.name : type.inspect }
        if rest_type
          rest = rest_type.respond_to?(:name) && rest_type.name ? rest_type.name : rest_type.inspect
          rendered << "rest: #{rest}"
        end
        "PythonCall.pytupletype(#{rendered.join(', ')})"
      end
      alias to_s inspect
    end

    class NamedTupleType
      attr_reader :names, :types

      def initialize(names, types)
        @names = names.freeze
        @types = types.freeze
      end

      def ==(other)
        other.is_a?(NamedTupleType) && other.names == names && other.types == types
      end
      alias eql? ==

      def hash
        [self.class, names, types].hash
      end

      def inspect
        entries = names.zip(types).map do |name, type|
          rendered = type.respond_to?(:name) && type.name ? type.name : type.inspect
          "#{name}: #{rendered}"
        end.join(", ")
        "PythonCall.pynamedtupleof(#{entries})"
      end
      alias to_s inspect
    end

    class PyIterableType
      attr_reader :element_type

      def initialize(element_type)
        @element_type = element_type
      end

      def ==(other)
        other.is_a?(PyIterableType) && other.element_type == element_type
      end
      alias eql? ==

      def hash
        [self.class, element_type].hash
      end

      def inspect
        rendered = element_type.respond_to?(:name) && element_type.name ? element_type.name : element_type.inspect
        "PythonCall.pyiterabletype(#{rendered})"
      end
      alias to_s inspect
    end

    class PyListType
      attr_reader :element_type

      def initialize(element_type)
        @element_type = element_type
      end

      def ==(other)
        other.is_a?(PyListType) && other.element_type == element_type
      end
      alias eql? ==

      def hash
        [self.class, element_type].hash
      end

      def inspect
        rendered = element_type.respond_to?(:name) && element_type.name ? element_type.name : element_type.inspect
        "PythonCall.pylisttype(#{rendered})"
      end
      alias to_s inspect
    end

    class PySetType
      attr_reader :element_type

      def initialize(element_type)
        @element_type = element_type
      end

      def ==(other)
        other.is_a?(PySetType) && other.element_type == element_type
      end
      alias eql? ==

      def hash
        [self.class, element_type].hash
      end

      def inspect
        rendered = element_type.respond_to?(:name) && element_type.name ? element_type.name : element_type.inspect
        "PythonCall.pysettype(#{rendered})"
      end
      alias to_s inspect
    end

    class PyDictType
      attr_reader :key_type, :value_type

      def initialize(key_type, value_type)
        @key_type = key_type
        @value_type = value_type
      end

      def ==(other)
        other.is_a?(PyDictType) && other.key_type == key_type && other.value_type == value_type
      end
      alias eql? ==

      def hash
        [self.class, key_type, value_type].hash
      end

      def inspect
        rendered_key = key_type.respond_to?(:name) && key_type.name ? key_type.name : key_type.inspect
        rendered_value = value_type.respond_to?(:name) && value_type.name ? value_type.name : value_type.inspect
        "PythonCall.pydicttype(#{rendered_key}, #{rendered_value})"
      end
      alias to_s inspect
    end

    class PyArrayType
      attr_reader :element_type, :ndim, :mutable, :linear, :raw_type

      def initialize(element_type, ndim: nil, mutable: nil, linear: nil, raw_type: nil)
        @element_type = element_type
        @ndim = ndim
        @mutable = mutable
        @linear = linear
        @raw_type = raw_type
      end

      def ==(other)
        other.is_a?(PyArrayType) &&
          other.element_type == element_type &&
          other.ndim == ndim &&
          other.mutable == mutable &&
          other.linear == linear &&
          other.raw_type == raw_type
      end
      alias eql? ==

      def hash
        [self.class, element_type, ndim, mutable, linear, raw_type].hash
      end

      def inspect
        rendered_element = render_target(element_type)
        parts = [rendered_element]
        parts << "ndim: #{ndim}" unless ndim.nil?
        parts << "mutable: #{mutable}" unless mutable.nil?
        parts << "linear: #{linear}" unless linear.nil?
        parts << "raw: #{render_target(raw_type)}" unless raw_type.nil?
        "PythonCall.pyarraytype(#{parts.join(', ')})"
      end
      alias to_s inspect

      private

      def render_target(target)
        return "nil" if target.nil?

        target.respond_to?(:name) && target.name ? target.name : target.inspect
      end
    end

    UNCONVERTED = Object.new.freeze
    NO_DEFAULT = Object.new.freeze
    NO_TARGET = Object.new.freeze
    CTYPES_INTEGER_RULES = [
      ["ctypes:c_char", :char],
      ["ctypes:c_byte", :integer],
      ["ctypes:c_ubyte", :integer],
      ["ctypes:c_short", :integer],
      ["ctypes:c_ushort", :integer],
      ["ctypes:c_int", :integer],
      ["ctypes:c_uint", :integer],
      ["ctypes:c_long", :integer],
      ["ctypes:c_ulong", :integer],
      ["ctypes:c_longlong", :integer],
      ["ctypes:c_ulonglong", :integer],
      ["ctypes:c_size_t", :integer],
      ["ctypes:c_ssize_t", :integer]
    ].freeze
    CTYPES_FLOAT_RULES = %w[ctypes:c_float ctypes:c_double].freeze
    CTYPES_POINTER_RULES = [
      "ctypes:c_char_p",
      "ctypes:c_wchar_p",
      "ctypes:c_void_p"
    ].freeze
    NUMPY_BOOLEAN_TYPES = %w[numpy:bool numpy:bool_].freeze
    NUMPY_INTEGER_TYPES = %w[
      numpy:int8
      numpy:int16
      numpy:int32
      numpy:int64
      numpy:uint8
      numpy:uint16
      numpy:uint32
      numpy:uint64
    ].freeze
    NUMPY_FLOAT_TYPES = %w[numpy:float16 numpy:float32 numpy:float64].freeze
    NUMPY_COMPLEX_TYPES = %w[numpy:complex32 numpy:complex64 numpy:complex128].freeze
    NUMPY_DIRECT_LITTLE_ENDIAN = [1].pack("S").bytes.first == 1
    NUMPY_DIRECT_INT64_TEMPLATE = NUMPY_DIRECT_LITTLE_ENDIAN ? "q<" : "q>"
    NUMPY_DIRECT_TEMPORAL_TYPES = %w[numpy:datetime64 numpy:timedelta64].freeze
    NUMPY_DIRECT_SIMPLE_SCALAR_TYPES = begin
      int16_template = NUMPY_DIRECT_LITTLE_ENDIAN ? "s<" : "s>"
      uint16_template = NUMPY_DIRECT_LITTLE_ENDIAN ? "S<" : "S>"
      int32_template = NUMPY_DIRECT_LITTLE_ENDIAN ? "l<" : "l>"
      uint32_template = NUMPY_DIRECT_LITTLE_ENDIAN ? "L<" : "L>"
      int64_template = NUMPY_DIRECT_INT64_TEMPLATE
      uint64_template = NUMPY_DIRECT_LITTLE_ENDIAN ? "Q<" : "Q>"
      float32_template = NUMPY_DIRECT_LITTLE_ENDIAN ? "e" : "g"
      float64_template = NUMPY_DIRECT_LITTLE_ENDIAN ? "E" : "G"

      {
        "numpy:bool" => {kind: :boolean, size: 1},
        "numpy:bool_" => {kind: :boolean, size: 1},
        "numpy:int8" => {kind: :integer, size: 1, template: "c"},
        "numpy:uint8" => {kind: :integer, size: 1, template: "C"},
        "numpy:int16" => {kind: :integer, size: 2, template: int16_template},
        "numpy:uint16" => {kind: :integer, size: 2, template: uint16_template},
        "numpy:int32" => {kind: :integer, size: 4, template: int32_template},
        "numpy:uint32" => {kind: :integer, size: 4, template: uint32_template},
        "numpy:int64" => {kind: :integer, size: 8, template: int64_template},
        "numpy:uint64" => {kind: :integer, size: 8, template: uint64_template},
        "numpy:float16" => {kind: :float16, size: 2},
        "numpy:float32" => {kind: :float, size: 4, template: float32_template},
        "numpy:float64" => {kind: :float, size: 8, template: float64_template},
        "numpy:complex32" => {kind: :complex, size: 4, component_kind: :float16, component_size: 2},
        "numpy:complex64" => {
          kind: :complex,
          size: 8,
          component_kind: :float,
          component_size: 4,
          component_template: float32_template
        },
        "numpy:complex128" => {
          kind: :complex,
          size: 16,
          component_kind: :float,
          component_size: 8,
          component_template: float64_template
        }
      }.freeze
    end

    def union(*types)
      members = normalize_union_members(types)
      return members.first if members.length == 1

      UnionType.new(members)
    end

    def array_of(element_type)
      ArrayType.new(normalize_requested_type(element_type))
    end

    def set_of(element_type)
      SetType.new(normalize_requested_type(element_type))
    end

    def hash_of(key_type, value_type)
      HashType.new(
        normalize_requested_type(key_type),
        normalize_requested_type(value_type)
      )
    end

    def pair_of(key_type, value_type)
      PairType.new(
        normalize_requested_type(key_type),
        normalize_requested_type(value_type)
      )
    end

    def tuple_of(*types, rest: nil)
      TupleType.new(
        types.flatten.map { |type| normalize_requested_type(type) },
        rest_type: rest.nil? ? nil : normalize_requested_type(rest)
      )
    end

    def named_tuple_of(schema)
      names = []
      types = []
      schema.each do |name, type|
        names << name.to_sym
        types << normalize_requested_type(type)
      end
      NamedTupleType.new(names, types)
    end

    def pyiterable_type(element_type)
      PyIterableType.new(normalize_requested_type(element_type))
    end

    def pylist_type(element_type)
      PyListType.new(normalize_requested_type(element_type))
    end

    def pyset_type(element_type)
      PySetType.new(normalize_requested_type(element_type))
    end

    def pydict_type(key_type, value_type)
      PyDictType.new(
        normalize_requested_type(key_type),
        normalize_requested_type(value_type)
      )
    end

    def pyarray_type(element_type = Object, ndim: nil, mutable: nil, linear: nil, raw_type: nil)
      PyArrayType.new(
        normalize_requested_type(element_type),
        ndim: ndim.nil? ? nil : Integer(ndim),
        mutable: mutable.nil? ? nil : !!mutable,
        linear: linear.nil? ? nil : !!linear,
        raw_type: raw_type.nil? ? nil : normalize_requested_type(raw_type)
      )
    end

    def init!
      return if @initialized

      @initializing = true
      @rules = Hash.new { |h, k| h[k] = [] }
      @canonical_rules_cache = {}
      @selected_rules_cache = Hash.new { |h, k| h[k] = {} }
      @preferred_type_cache = {}
      @order = 0

      register_default_rules!
      @initialized = true
      @initializing = false
    end

    def pyconvert(type, obj, default = NO_DEFAULT)
      init!

      requested = normalize_requested_type(type)
      pyobj = obj.is_a?(Core::Py) ? obj : Core.py(obj)

      return pyobj if requested == Core::Py

      result = try_pyconvert(requested, pyobj)
      return result unless result.equal?(UNCONVERTED)

      # Mirrors PythonCall.jl fallback: if no conversion applies, return wrapped object.
      return pyobj if requested == Object
      return default unless default.equal?(NO_DEFAULT)

      raise TypeError, "No Python->Ruby conversion rule for #{Core.pytype_name(pyobj)} to #{requested_type_name(requested)}"
    end

    def pyconvert_add_rule(pytypename, target, converter, priority = PYCONVERT_PRIORITY_NORMAL)
      init! unless @initialized || @initializing

      @order += 1
      @rules[pytypename] << Rule.new(pytypename, normalize_rule_target(target), converter, priority, @order)
      clear_rule_caches!
      nil
    end

    def pyconvert_tryconvert(type, obj)
      PythonCall.init
      pyconvert(type, obj)
    rescue TypeError
      UNCONVERTED
    end

    def pyconvert_isunconverted(result)
      result.equal?(UNCONVERTED)
    end

    def pyconvert_result(type_or_result, result = NO_DEFAULT)
      if result.equal?(NO_DEFAULT)
        requested = Object
        value = type_or_result
      else
        requested = normalize_requested_type(type_or_result)
        value = result
      end

      raise TypeError, "conversion result is UNCONVERTED" if pyconvert_isunconverted(value)
      return value if conversion_matches_target?(requested, value)

      raise TypeError, "conversion result #{value.inspect} is not a #{requested_type_name(requested)}"
    end

    def pyconvertarg(type, obj, name)
      PythonCall.init

      requested = normalize_requested_type(type)
      pyobj = obj.is_a?(Core::Py) ? obj : Core.py(obj)
      result = pyconvert_tryconvert(requested, pyobj)
      return pyconvert_result(requested, result) unless pyconvert_isunconverted(result)

      message = "Cannot convert argument '#{name}' to a Ruby '#{requested_type_name(requested)}', got a '#{python_type_short_name(pyobj)}'"
      raise_python_type_error(message, "pyconvertarg(#{name})")
    end

    def pyconvert_preferred_type(obj)
      init!

      pytype, owns_type = python_type_from(obj)
      cache_key = PythonCall.getptr(pytype).to_i

      @preferred_type_cache.fetch(cache_key) do
        @preferred_type_cache[cache_key] =
          if python_integer_type?(pytype)
            Integer
          else
            canonical_rules = canonical_rules_for(pytype, cache_key)
            canonical_rules.empty? ? Core::Py : canonical_rules.first.target
          end
      end
    ensure
      Core.pydel!(pytype) if defined?(owns_type) && owns_type
    end

    def coerce_ruby_value(type, value)
      requested = normalize_requested_type(type)
      result = try_coerce_ruby_value(requested, value)
      return result unless result.equal?(UNCONVERTED)

      raise TypeError, "cannot coerce #{value.inspect} to #{requested_type_name(requested)}"
    end

    def try_coerce_ruby_value(type, value)
      requested = normalize_requested_type(type)
      return value if requested == Object

      if requested.is_a?(UnionType)
        requested.types.each do |member|
          result = try_coerce_ruby_value(member, value)
          return result unless result.equal?(UNCONVERTED)
        end
        return UNCONVERTED
      end

      case requested
      when ArrayType
        return UNCONVERTED unless value.is_a?(Array)

        return value.map { |item| coerce_ruby_value(requested.element_type, item) }
      when SetType
        return UNCONVERTED unless value.is_a?(Set)

        return Set.new(value.map { |item| coerce_ruby_value(requested.element_type, item) })
      when HashType
        return UNCONVERTED unless value.is_a?(Hash)

        return value.each_with_object({}) do |(key, item), out|
          out[coerce_ruby_value(requested.key_type, key)] = coerce_ruby_value(requested.value_type, item)
        end
      when PairType
        return UNCONVERTED unless value.is_a?(PythonCall::Pair)

        return PythonCall::Pair.new(
          coerce_ruby_value(requested.key_type, value.key),
          coerce_ruby_value(requested.value_type, value.value)
        )
      when TupleType
        return UNCONVERTED unless value.is_a?(Array) && tuple_length_match?(requested, value.length)

        return value.each_with_index.map do |item, index|
          member_type = tuple_member_type(requested, index)
          return UNCONVERTED if member_type.nil?

          coerce_ruby_value(member_type, item)
        end
      when NamedTupleType
        tuple_value =
          if value.is_a?(PythonCall::NamedTuple)
            value
          elsif value.is_a?(Hash)
            normalized_keys = value.keys.map { |key| key.is_a?(String) ? key.to_sym : key }
            return UNCONVERTED unless normalized_keys == requested.names

            PythonCall::NamedTuple.new(
              names: requested.names,
              values: requested.names.map { |name| value.fetch(name) { value.fetch(name.to_s) } }
            )
          else
            return UNCONVERTED
          end

        return UNCONVERTED unless tuple_value.names == requested.names
        return UNCONVERTED unless tuple_value.values.length == requested.types.length

        coerced_values = tuple_value.values.zip(requested.types).map do |item, member_type|
          coerce_ruby_value(member_type, item)
        end
        return PythonCall::NamedTuple.new(names: tuple_value.names, values: coerced_values)
      when PyIterableType
        return value if value.is_a?(Wrap::PyIterable) &&
          target_narrower_or_equal?(value.element_type, requested.element_type)

        return UNCONVERTED
      when PyListType
        return value if value.is_a?(Wrap::PyList) &&
          target_narrower_or_equal?(value.element_type, requested.element_type)

        return UNCONVERTED
      when PySetType
        return value if value.is_a?(Wrap::PySet) &&
          target_narrower_or_equal?(value.element_type, requested.element_type)

        return UNCONVERTED
      when PyDictType
        return value if value.is_a?(Wrap::PyDict) &&
          target_narrower_or_equal?(value.key_type, requested.key_type) &&
          target_narrower_or_equal?(value.value_type, requested.value_type)

        return UNCONVERTED
      when PyArrayType
        return value if value.is_a?(Wrap::PyArray) && value.matches_target?(requested)

        return UNCONVERTED
      end

      return value if conversion_matches_target?(requested, value)
      return nil if requested == NilClass && value.nil?
      return value if requested == :boolean && (value == true || value == false)
      return true if requested == TrueClass && value == true
      return false if requested == FalseClass && value == false
      return value if requested == Core::Py && value.is_a?(Core::Py)
      return PythonCall.py(value) if requested == Core::Py
      return Integer(value) if requested == Integer
      return Float(value) if requested == Float
      return Complex(value) if requested == Complex
      return Rational(value) if requested == Rational
      return String(value) if requested == String
      return value.to_sym if requested == Symbol && value.respond_to?(:to_sym)
      if requested.is_a?(Class) && requested <= PythonCall::NumpyDates::DateTime64
        if requested <= PythonCall::NumpyDates::InlineDateTime64 &&
            requested.respond_to?(:inline_pair) &&
            requested.inline_pair == [nil, 1] &&
            (value.is_a?(Date) || value.is_a?(DateTime))
          return value
        end

        if value.is_a?(PythonCall::NumpyDates::DateTime64)
          pair = requested.respond_to?(:inline_pair) ? requested.inline_pair : nil
          return pair == [nil, 1] ? requested.new(value.value) : requested.new(value)
        end

        return requested.new(value)
      end
      if requested.is_a?(Class) && requested <= PythonCall::NumpyDates::TimeDelta64
        if requested <= PythonCall::NumpyDates::InlineTimeDelta64 &&
            requested.respond_to?(:inline_pair) &&
            requested.inline_pair == [nil, 1] &&
            (value.is_a?(PythonCall::TimeDelta) || value.is_a?(PythonCall::NumpyDates::Period))
          return value
        end

        if value.is_a?(PythonCall::NumpyDates::TimeDelta64)
          pair = requested.respond_to?(:inline_pair) ? requested.inline_pair : nil
          return pair == [nil, 1] ? requested.new(value.value) : requested.new(value)
        end

        return requested.new(value)
      end

      UNCONVERTED
    rescue ArgumentError, NoMethodError, RangeError, TypeError
      UNCONVERTED
    end

    private

    def register_default_rules!
      pyconvert_add_rule("__main__:RubyValueBase", Object, method(:convert_ruby_value), PYCONVERT_PRIORITY_WRAP)

      pyconvert_add_rule("builtins:NoneType", NilClass, method(:convert_none), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:NoneType", PythonCall::Missing, method(:convert_missing), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:bool", :boolean, method(:convert_bool), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:int", Integer, method(:convert_int), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("numbers:Integral", Integer, method(:convert_int), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:float", Float, method(:convert_float), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:complex", Complex, method(:convert_complex), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:range", PythonCall::StepRange, method(:convert_step_range), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:tuple", PythonCall::NamedTuple, method(:convert_named_tuple), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:str", String, method(:convert_str), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("builtins:str", PythonCall::Char, method(:convert_char), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:str", Symbol, method(:convert_symbol), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:bytes", String, method(:convert_bytes), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("numbers:Rational", Rational, method(:convert_fraction), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("datetime:date", Date, method(:convert_date), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("datetime:time", PythonCall::TimeOfDay, method(:convert_time_of_day), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("datetime:datetime", DateTime, method(:convert_datetime), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("datetime:timedelta", PythonCall::TimeDelta, method(:convert_time_delta), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("datetime:timedelta", PythonCall::NumpyDates::Microsecond, method(:convert_time_delta_to_period), PYCONVERT_PRIORITY_CANONICAL)

      pyconvert_add_rule("builtins:bool", Numeric, method(:convert_bool_numeric), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:int", Numeric, method(:convert_numeric_from_integer), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numbers:Integral", Numeric, method(:convert_numeric_from_integer), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:float", Numeric, method(:convert_numeric_from_float), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:float", NilClass, method(:convert_float_nil), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:float", PythonCall::Missing, method(:convert_float_missing), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:complex", Numeric, method(:convert_numeric_from_complex), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numbers:Rational", Numeric, method(:convert_numeric_from_fraction), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("datetime:timedelta", PythonCall::NumpyDates::Millisecond, method(:convert_time_delta_to_period), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("datetime:timedelta", PythonCall::NumpyDates::Second, method(:convert_time_delta_to_period), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("datetime:timedelta", PythonCall::NumpyDates::Nanosecond, method(:convert_time_delta_to_period), PYCONVERT_PRIORITY_NORMAL)
      [
        "pandas._libs.missing:NAType",
        "pandas._libs.missing:C_NAType",
        "pandas.api.typing:NAType"
      ].each do |name|
        pyconvert_add_rule(name, PythonCall::Missing, method(:convert_pandas_na), PYCONVERT_PRIORITY_CANONICAL)
        pyconvert_add_rule(name, NilClass, method(:convert_pandas_na), PYCONVERT_PRIORITY_NORMAL)
      end

      register_ctypes_rules!
      register_numpy_rules!

      # PythonCall.jl canonically wraps mutable containers to preserve aliasing and mutability.
      pyconvert_add_rule(
        "builtins:list",
        Wrap::PyList,
        method(:convert_sequence_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "collections.abc:Sequence",
        Wrap::PyList,
        method(:convert_sequence_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "builtins:dict",
        Wrap::PyDict,
        method(:convert_mapping_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "collections.abc:Mapping",
        Wrap::PyDict,
        method(:convert_mapping_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "builtins:set",
        Wrap::PySet,
        method(:convert_set_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "builtins:frozenset",
        Wrap::PySet,
        method(:convert_set_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "collections.abc:Set",
        Wrap::PySet,
        method(:convert_set_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "collections.abc:Iterable",
        Wrap::PyIterable,
        method(:convert_iterable_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "io:IOBase",
        Wrap::PyIO,
        method(:convert_io_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "_io:_IOBase",
        Wrap::PyIO,
        method(:convert_io_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "pandas.core.frame:DataFrame",
        Wrap::PyPandasDataFrame,
        method(:convert_pandas_data_frame_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "pandas:DataFrame",
        Wrap::PyPandasDataFrame,
        method(:convert_pandas_data_frame_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )
      pyconvert_add_rule(
        "builtins:BaseException",
        PyException,
        method(:convert_exception_wrapper),
        PYCONVERT_PRIORITY_CANONICAL
      )

      pyconvert_add_rule(
        "<arraystruct>",
        Wrap::PyArray,
        method(:convert_array_wrapper),
        PYCONVERT_PRIORITY_ARRAY
      )
      pyconvert_add_rule(
        "<arrayinterface>",
        Wrap::PyArray,
        method(:convert_array_wrapper),
        PYCONVERT_PRIORITY_ARRAY
      )
      pyconvert_add_rule(
        "<array>",
        Wrap::PyArray,
        method(:convert_array_wrapper),
        PYCONVERT_PRIORITY_ARRAY
      )
      pyconvert_add_rule(
        "<buffer>",
        Wrap::PyArray,
        method(:convert_array_wrapper),
        PYCONVERT_PRIORITY_ARRAY
      )

      pyconvert_add_rule("builtins:list", Array, method(:convert_sequence), PYCONVERT_PRIORITY_NORMAL)
      # PythonCall.jl maps `builtins:tuple` to Julia `Tuple`; Ruby has no dedicated tuple
      # type, so we map immutable Python tuples to Ruby Array.
      pyconvert_add_rule("builtins:tuple", Array, method(:convert_sequence), PYCONVERT_PRIORITY_CANONICAL)
      pyconvert_add_rule("collections.abc:Iterable", PythonCall::Pair, method(:convert_pair), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("collections.abc:Iterable", Array, method(:convert_sequence), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("collections.abc:Sequence", Array, method(:convert_sequence), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:dict", Hash, method(:convert_mapping), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("collections.abc:Mapping", Hash, method(:convert_mapping), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:set", Set, method(:convert_set), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:frozenset", Set, method(:convert_set), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("collections.abc:Set", Set, method(:convert_set), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("builtins:range", Range, method(:convert_unit_range), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("<arraystruct>", Array, method(:convert_buffer_array), PYCONVERT_PRIORITY_ARRAY)
      pyconvert_add_rule("<arrayinterface>", Array, method(:convert_buffer_array), PYCONVERT_PRIORITY_ARRAY)
      pyconvert_add_rule("<array>", Array, method(:convert_buffer_array), PYCONVERT_PRIORITY_ARRAY)
      pyconvert_add_rule("<buffer>", Array, method(:convert_buffer_array), PYCONVERT_PRIORITY_ARRAY)

      pyconvert_add_rule("builtins:object", Core::Py, method(:convert_py), PYCONVERT_PRIORITY_FALLBACK)
    end

    def try_pyconvert(requested, pyobj)
      fast_result = try_fast_pyconvert(requested, pyobj)
      return fast_result unless fast_result.equal?(UNCONVERTED)

      rules = select_rules(requested, pyobj)
      rules.each do |rule|
        result = rule.converter.call(rule.target, pyobj)
        return result unless result.equal?(UNCONVERTED)
      end

      UNCONVERTED
    end

    def try_fast_pyconvert(requested, pyobj)
      if requested.is_a?(UnionType)
        requested.types.each do |type|
          result = try_fast_pyconvert(type, pyobj)
          return result unless result.equal?(UNCONVERTED)
        end
        return UNCONVERTED
      end

      return nil if requested == NilClass && py_none_value?(pyobj)
      return PythonCall::MISSING if requested == PythonCall::Missing && py_none_value?(pyobj)

      if requested == :boolean
        return false if py_false_value?(pyobj)
        return true if py_true_value?(pyobj)
        return UNCONVERTED
      end

      return true if requested == TrueClass && py_true_value?(pyobj)
      return false if requested == FalseClass && py_false_value?(pyobj)
      return convert_int(requested, pyobj) if requested == Integer && py_integer_value?(pyobj)
      return convert_float(requested, pyobj) if requested == Float && py_float_value?(pyobj)
      return convert_complex(requested, pyobj) if requested == Complex && py_complex_value?(pyobj)
      return convert_char(requested, pyobj) if requested == PythonCall::Char && py_string_value?(pyobj)
      return convert_str(requested, pyobj) if requested == String && py_string_value?(pyobj)
      return convert_symbol(requested, pyobj) if requested == Symbol && py_string_value?(pyobj)
      return convert_step_range(requested, pyobj) if requested == PythonCall::StepRange && py_range_value?(pyobj)
      return convert_unit_range(requested, pyobj) if requested == Range && py_range_value?(pyobj)

      UNCONVERTED
    end

    def normalize_requested_type(type)
      return Object if type.nil?
      return type if type.is_a?(UnionType)
      return type if collection_target?(type)
      return :boolean if type == :boolean
      return type if type.is_a?(Class) || type.is_a?(Module)
      return Object if type == :any

      raise TypeError, "Unsupported conversion target #{type.inspect}"
    end

    def normalize_rule_target(target)
      normalize_requested_type(target)
    end

    def normalize_union_members(types)
      members = types.flatten.flat_map do |type|
        normalized = normalize_requested_type(type)
        normalized.is_a?(UnionType) ? normalized.types : [normalized]
      end
      raise TypeError, "Union target requires at least one type" if members.empty?
      return [Object].freeze if members.include?(Object)

      unique_members(members).freeze
    end

    def clear_rule_caches!
      @canonical_rules_cache&.clear
      @selected_rules_cache&.clear
      @preferred_type_cache&.clear
    end

    def select_rules(requested, pyobj)
      cache_key = python_type_cache_key(pyobj)
      @selected_rules_cache[requested].fetch(cache_key) do
        canonical_rules = canonical_rules_for(pyobj, cache_key)
        @selected_rules_cache[requested][cache_key] = select_requested_rules(requested, canonical_rules)
      end
    end

    def canonical_rules_for(obj_or_type, cache_key = nil)
      key = cache_key || python_type_cache_key(obj_or_type)
      @canonical_rules_cache.fetch(key) do
        collected = []
        order = 0
        Core.py_mro_names(obj_or_type).each do |name|
          @rules.fetch(name, []).each do |rule|
            collected << [rule, order]
            order += 1
          end
        end

        @canonical_rules_cache[key] = collected.sort_by { |rule, index| [-rule.priority, index] }.map(&:first)
      end
    end

    def select_requested_rules(requested, canonical_rules)
      selected = canonical_rules.each_with_object([]) do |rule, out|
        effective_targets_for(requested, rule.target).each do |effective_target|
          out << BoundRule.new(effective_target, rule.converter)
        end
      end

      deduplicate_rules(selected)
    end

    def python_type_cache_key(obj_or_type)
      pytype, owns_type = python_type_from(obj_or_type)
      PythonCall.getptr(pytype).to_i
    ensure
      Core.pydel!(pytype) if defined?(owns_type) && owns_type
    end

    def python_type_from(obj_or_type)
      return [obj_or_type, false] if obj_or_type.is_a?(Core::Py) && python_type_object?(obj_or_type)

      [PythonCall.pytype(obj_or_type), true]
    end

    def python_type_object?(obj)
      Core.pyisinstance?(obj, builtins_type_type)
    end

    def python_integer_type?(pytype)
      return false if Core.pyis(pytype, builtins_bool_type)

      Core.pyissubclass?(pytype, builtins_int_type)
    rescue PythonCall::PythonError
      false
    end

    def effective_targets_for(requested, target)
      return target_members(target) if requested == Object
      return boolean_effective_targets_for(requested) if target == :boolean

      requested_members(requested).each_with_object([]) do |requested_member, out|
        target_members(target).each do |target_member|
          effective_target = intersect_target_types(requested_member, target_member)
          out << effective_target unless effective_target.equal?(NO_TARGET)
        end
        out.replace(unique_members(out))
      end
    end

    def requested_members(requested)
      requested.is_a?(UnionType) ? requested.types : [requested]
    end

    def target_members(target)
      return [:boolean] if target == :boolean

      requested_members(target)
    end

    def boolean_effective_targets_for(requested)
      requested_members(requested).each_with_object([]) do |requested_member, out|
        if requested_member == :boolean || requested_member == Object
          out << requested_member
          next
        end

        next unless requested_member.is_a?(Class) || requested_member.is_a?(Module)
        next unless target_narrower_or_equal?(TrueClass, requested_member) || target_narrower_or_equal?(FalseClass, requested_member)

        out << requested_member
      end
    end

    def intersect_target_types(requested, target)
      return intersect_boolean_targets(requested, target) if requested == :boolean || target == :boolean

      if requested.is_a?(UnionType) || target.is_a?(UnionType)
        intersections = requested_members(requested).each_with_object([]) do |requested_member, out|
          target_members(target).each do |target_member|
            intersection = intersect_target_types(requested_member, target_member)
            out << intersection unless intersection.equal?(NO_TARGET)
          end
        end
        intersections = unique_members(intersections)
        return NO_TARGET if intersections.empty?
        return intersections.first if intersections.length == 1

        return UnionType.new(intersections.freeze)
      end

      return requested if collection_target_base(requested) == target
      return target if collection_target_base(target) == requested
      return intersect_collection_targets(requested, target) if collection_target?(requested) || collection_target?(target)

      return target if target == requested
      return target if target_narrower_or_equal?(target, requested)
      return requested if target_narrower_or_equal?(requested, target)

      NO_TARGET
    rescue StandardError
      NO_TARGET
    end

    def target_narrower_or_equal?(lhs, rhs)
      return true if lhs == rhs

      if lhs == :boolean || rhs == :boolean
        return boolean_target_narrower_or_equal?(lhs, rhs)
      end

      if lhs.is_a?(UnionType) || rhs.is_a?(UnionType)
        lhs_members = requested_members(lhs)
        rhs_members = requested_members(rhs)
        return lhs_members.all? do |lhs_member|
          rhs_members.any? { |rhs_member| target_narrower_or_equal?(lhs_member, rhs_member) }
        end
      end

      return true if collection_target?(lhs) && collection_target_base(lhs) == rhs
      return false if collection_target?(rhs) && !collection_target?(lhs)
      return collection_target_narrower_or_equal?(lhs, rhs) if collection_target?(lhs) || collection_target?(rhs)

      return false if lhs == DateTime && rhs == Date

      lhs <= rhs
    end

    def intersect_boolean_targets(lhs, rhs)
      return :boolean if lhs == :boolean && rhs == :boolean
      return rhs if lhs == :boolean && (rhs == TrueClass || rhs == FalseClass)
      return lhs if rhs == :boolean && (lhs == TrueClass || lhs == FalseClass)
      return :boolean if lhs == :boolean && rhs.is_a?(Module) && true.is_a?(rhs) && false.is_a?(rhs)
      return :boolean if rhs == :boolean && lhs.is_a?(Module) && true.is_a?(lhs) && false.is_a?(lhs)

      NO_TARGET
    end

    def boolean_target_narrower_or_equal?(lhs, rhs)
      return true if lhs == rhs
      return true if lhs == TrueClass && rhs == :boolean
      return true if lhs == FalseClass && rhs == :boolean
      return true if lhs == :boolean && rhs.is_a?(Module) && true.is_a?(rhs) && false.is_a?(rhs)
      return true if (lhs == TrueClass || lhs == FalseClass) && rhs.is_a?(Module) && lhs <= rhs

      false
    end

    def intersect_collection_targets(lhs, rhs)
      return NO_TARGET unless collection_target?(lhs) && collection_target?(rhs)
      return NO_TARGET unless collection_target_base(lhs) == collection_target_base(rhs)

      if lhs.is_a?(ArrayType) && rhs.is_a?(ArrayType)
        element_type = intersect_target_types(lhs.element_type, rhs.element_type)
        return NO_TARGET if element_type.equal?(NO_TARGET)

        return ArrayType.new(element_type)
      end

      if lhs.is_a?(PyIterableType) && rhs.is_a?(PyIterableType)
        element_type = intersect_target_types(lhs.element_type, rhs.element_type)
        return NO_TARGET if element_type.equal?(NO_TARGET)

        return PyIterableType.new(element_type)
      end

      if lhs.is_a?(PyListType) && rhs.is_a?(PyListType)
        element_type = intersect_target_types(lhs.element_type, rhs.element_type)
        return NO_TARGET if element_type.equal?(NO_TARGET)

        return PyListType.new(element_type)
      end

      if lhs.is_a?(SetType) && rhs.is_a?(SetType)
        element_type = intersect_target_types(lhs.element_type, rhs.element_type)
        return NO_TARGET if element_type.equal?(NO_TARGET)

        return SetType.new(element_type)
      end

      if lhs.is_a?(PySetType) && rhs.is_a?(PySetType)
        element_type = intersect_target_types(lhs.element_type, rhs.element_type)
        return NO_TARGET if element_type.equal?(NO_TARGET)

        return PySetType.new(element_type)
      end

      if lhs.is_a?(HashType) && rhs.is_a?(HashType)
        key_type = intersect_target_types(lhs.key_type, rhs.key_type)
        value_type = intersect_target_types(lhs.value_type, rhs.value_type)
        return NO_TARGET if key_type.equal?(NO_TARGET) || value_type.equal?(NO_TARGET)

        return HashType.new(key_type, value_type)
      end

      if lhs.is_a?(PyDictType) && rhs.is_a?(PyDictType)
        key_type = intersect_target_types(lhs.key_type, rhs.key_type)
        value_type = intersect_target_types(lhs.value_type, rhs.value_type)
        return NO_TARGET if key_type.equal?(NO_TARGET) || value_type.equal?(NO_TARGET)

        return PyDictType.new(key_type, value_type)
      end

      if lhs.is_a?(PairType) && rhs.is_a?(PairType)
        key_type = intersect_target_types(lhs.key_type, rhs.key_type)
        value_type = intersect_target_types(lhs.value_type, rhs.value_type)
        return NO_TARGET if key_type.equal?(NO_TARGET) || value_type.equal?(NO_TARGET)

        return PairType.new(key_type, value_type)
      end

      if lhs.is_a?(TupleType) && rhs.is_a?(TupleType)
        return intersect_tuple_targets(lhs, rhs)
      end

      if lhs.is_a?(NamedTupleType) && rhs.is_a?(NamedTupleType)
        return NO_TARGET unless lhs.names == rhs.names

        types = lhs.types.zip(rhs.types).map do |lhs_type, rhs_type|
          intersection = intersect_target_types(lhs_type, rhs_type)
          return NO_TARGET if intersection.equal?(NO_TARGET)

          intersection
        end
        return NamedTupleType.new(lhs.names, types)
      end

      if lhs.is_a?(PyArrayType) && rhs.is_a?(PyArrayType)
        element_type = intersect_target_types(lhs.element_type, rhs.element_type)
        return NO_TARGET if element_type.equal?(NO_TARGET)

        raw_type =
          if lhs.raw_type.nil?
            rhs.raw_type
          elsif rhs.raw_type.nil?
            lhs.raw_type
          else
            intersection = intersect_target_types(lhs.raw_type, rhs.raw_type)
            return NO_TARGET if intersection.equal?(NO_TARGET)

            intersection
          end

        ndim =
          if lhs.ndim.nil?
            rhs.ndim
          elsif rhs.ndim.nil?
            lhs.ndim
          elsif lhs.ndim == rhs.ndim
            lhs.ndim
          else
            return NO_TARGET
          end

        mutable = intersect_pyarray_flag(lhs.mutable, rhs.mutable)
        linear = intersect_pyarray_flag(lhs.linear, rhs.linear)

        return PyArrayType.new(element_type, ndim: ndim, mutable: mutable, linear: linear, raw_type: raw_type)
      end

      NO_TARGET
    end

    def collection_target_narrower_or_equal?(lhs, rhs)
      return false unless collection_target?(lhs) && collection_target?(rhs)
      return false unless collection_target_base(lhs) == collection_target_base(rhs)

      return target_narrower_or_equal?(lhs.element_type, rhs.element_type) if lhs.is_a?(ArrayType) && rhs.is_a?(ArrayType)
      return target_narrower_or_equal?(lhs.element_type, rhs.element_type) if lhs.is_a?(PyIterableType) && rhs.is_a?(PyIterableType)
      return target_narrower_or_equal?(lhs.element_type, rhs.element_type) if lhs.is_a?(PyListType) && rhs.is_a?(PyListType)
      return target_narrower_or_equal?(lhs.element_type, rhs.element_type) if lhs.is_a?(SetType) && rhs.is_a?(SetType)
      return target_narrower_or_equal?(lhs.element_type, rhs.element_type) if lhs.is_a?(PySetType) && rhs.is_a?(PySetType)

      if lhs.is_a?(HashType) && rhs.is_a?(HashType)
        return target_narrower_or_equal?(lhs.key_type, rhs.key_type) &&
          target_narrower_or_equal?(lhs.value_type, rhs.value_type)
      end

      if lhs.is_a?(PyDictType) && rhs.is_a?(PyDictType)
        return target_narrower_or_equal?(lhs.key_type, rhs.key_type) &&
          target_narrower_or_equal?(lhs.value_type, rhs.value_type)
      end

      if lhs.is_a?(PairType) && rhs.is_a?(PairType)
        return target_narrower_or_equal?(lhs.key_type, rhs.key_type) &&
          target_narrower_or_equal?(lhs.value_type, rhs.value_type)
      end

      if lhs.is_a?(TupleType) && rhs.is_a?(TupleType)
        return tuple_target_narrower_or_equal?(lhs, rhs)
      end

      if lhs.is_a?(NamedTupleType) && rhs.is_a?(NamedTupleType)
        return lhs.names == rhs.names &&
          lhs.types.zip(rhs.types).all? { |lhs_type, rhs_type| target_narrower_or_equal?(lhs_type, rhs_type) }
      end

      if lhs.is_a?(PyArrayType) && rhs.is_a?(PyArrayType)
        return false unless target_narrower_or_equal?(lhs.element_type, rhs.element_type)
        return false unless rhs.raw_type.nil? || (!lhs.raw_type.nil? && target_narrower_or_equal?(lhs.raw_type, rhs.raw_type))
        return false unless rhs.ndim.nil? || lhs.ndim == rhs.ndim
        return false unless pyarray_flag_narrower_or_equal?(lhs.mutable, rhs.mutable)
        return false unless pyarray_flag_narrower_or_equal?(lhs.linear, rhs.linear)

        return true
      end

      false
    end

    def intersect_pyarray_flag(lhs, rhs)
      return rhs if lhs.nil?
      return lhs if rhs.nil?
      return true if lhs == true || rhs == true

      false
    end

    def pyarray_flag_narrower_or_equal?(lhs, rhs)
      return true if rhs.nil?
      return lhs == true if rhs == true

      !lhs.nil?
    end

    def deduplicate_rules(rules)
      rules.each_with_object([]) do |rule, out|
        next if out.any? { |prev| duplicate_rule?(prev, rule) }

        out << rule
      end
    end

    def duplicate_rule?(previous, current)
      return false unless previous.converter == current.converter
      return true if previous.target == current.target
      return false if previous.target == :boolean || current.target == :boolean

      target_narrower_or_equal?(current.target, previous.target)
    rescue StandardError
      false
    end

    def convert_none(_requested, _pyobj)
      nil
    end

    def convert_missing(_requested, _pyobj)
      PythonCall::MISSING
    end

    def convert_bool(requested, pyobj)
      value = Core.pytruth(pyobj)
      return value if requested == :boolean
      return value if requested == Object
      return value if requested.is_a?(Class) && value.is_a?(requested)
      return value if requested.is_a?(Module) && value.is_a?(requested)

      UNCONVERTED
    end

    def convert_bool_numeric(requested, pyobj)
      convert_numeric_value(requested, Core.pytruth(pyobj) ? 1 : 0)
    end

    def convert_int(_requested, pyobj)
      Core.py_to_integer(pyobj)
    end

    def convert_numeric_from_integer(requested, pyobj)
      convert_numeric_value(requested, Core.py_to_integer(pyobj))
    end

    def convert_float(_requested, pyobj)
      Core.py_to_float(pyobj)
    end

    def convert_numeric_from_float(requested, pyobj)
      convert_numeric_value(requested, Core.py_to_float(pyobj))
    end

    def convert_float_nil(_requested, pyobj)
      value = Core.py_to_float(pyobj)
      value.nan? ? nil : UNCONVERTED
    end

    def convert_float_missing(_requested, pyobj)
      value = Core.py_to_float(pyobj)
      value.nan? ? PythonCall::MISSING : UNCONVERTED
    end

    def convert_complex(_requested, pyobj)
      real = pyconvert(Float, Core.pygetattr(pyobj, "real"))
      imag = pyconvert(Float, Core.pygetattr(pyobj, "imag"))
      Complex(real, imag)
    end

    def convert_numeric_from_complex(requested, pyobj)
      convert_numeric_value(requested, convert_complex(Complex, pyobj))
    end

    def convert_step_range(_requested, pyobj)
      first = pyconvert(Integer, Core.pygetattr(pyobj, "start"))
      step = pyconvert(Integer, Core.pygetattr(pyobj, "step"))
      stop = pyconvert(Integer, Core.pygetattr(pyobj, "stop"))
      last = stop - step_sign(step)

      PythonCall::StepRange.new(first, step, last)
    end

    def convert_named_tuple(_requested, pyobj)
      names_obj = Core.pygetattr_default(pyobj, "_fields", nil)
      return UNCONVERTED if names_obj.nil?

      names = pyconvert(Array, names_obj).map(&:to_sym)
      if _requested.is_a?(NamedTupleType)
        return UNCONVERTED unless names == _requested.names

        values = convert_typed_tuple(TupleType.new(_requested.types), pyobj)
      else
        values = pyconvert(Array, pyobj)
      end
      return UNCONVERTED unless names.length == values.length

      PythonCall::NamedTuple.new(names: names, values: values)
    end

    def convert_pair(_requested, pyobj)
      key_target, value_target = pair_targets_for(_requested)
      iterator = Core.pycall(Core.pygetattr(Core.builtins, "iter"), pyobj)
      key_obj = Core.unsafe_pynext(iterator)
      return UNCONVERTED if PythonCall.pyisnull(key_obj)

      value_obj = Core.unsafe_pynext(iterator)
      return UNCONVERTED if PythonCall.pyisnull(value_obj)

      extra_obj = Core.unsafe_pynext(iterator)
      return UNCONVERTED unless PythonCall.pyisnull(extra_obj)

      PythonCall::Pair.new(
        pyconvert(key_target, key_obj),
        pyconvert(value_target, value_obj)
      )
    ensure
      Core.pydel!(iterator) if defined?(iterator) && iterator.is_a?(Core::Py)
      Core.pydel!(key_obj) if defined?(key_obj) && key_obj.is_a?(Core::Py) && !PythonCall.pyisnull(key_obj)
      Core.pydel!(value_obj) if defined?(value_obj) && value_obj.is_a?(Core::Py) && !PythonCall.pyisnull(value_obj)
      Core.pydel!(extra_obj) if defined?(extra_obj) && extra_obj.is_a?(Core::Py) && !PythonCall.pyisnull(extra_obj)
    end

    def convert_unit_range(_requested, pyobj)
      step = pyconvert(Integer, Core.pygetattr(pyobj, "step"))
      return UNCONVERTED unless step == 1

      first = pyconvert(Integer, Core.pygetattr(pyobj, "start"))
      stop = pyconvert(Integer, Core.pygetattr(pyobj, "stop"))
      first...stop
    end

    def convert_str(_requested, pyobj)
      Core.py_to_utf8(pyobj)
    end

    def convert_char(_requested, pyobj)
      value = Core.py_to_utf8(pyobj)
      return UNCONVERTED unless value.length == 1

      PythonCall::Char.new(value)
    end

    def convert_symbol(_requested, pyobj)
      Core.py_to_utf8(pyobj).to_sym
    end

    def convert_bytes(_requested, pyobj)
      bytes = convert_buffer_array(Array, pyobj)
      return bytes if bytes.is_a?(String)

      bytes.pack("C*").force_encoding(Encoding::BINARY)
    end

    def convert_sequence_wrapper(_requested, pyobj)
      Wrap::PyList.new(pyobj, element_type: pylist_element_target_for(_requested))
    end

    def convert_mapping_wrapper(_requested, pyobj)
      key_type, value_type = pydict_targets_for(_requested)
      Wrap::PyDict.new(pyobj, key_type: key_type, value_type: value_type)
    end

    def convert_set_wrapper(_requested, pyobj)
      Wrap::PySet.new(pyobj, element_type: pyset_element_target_for(_requested))
    end

    def convert_array_wrapper(requested, pyobj)
      Wrap::PyArray.try_convert(pyobj, **pyarray_targets_for(requested))
    end

    def convert_iterable_wrapper(_requested, pyobj)
      Wrap::PyIterable.new(pyobj, element_type: pyiterable_element_target_for(_requested))
    end

    def convert_io_wrapper(_requested, pyobj)
      Wrap::PyIO.new(pyobj)
    end

    def convert_pandas_data_frame_wrapper(_requested, pyobj)
      Wrap::PyPandasDataFrame.new(pyobj)
    end

    def convert_exception_wrapper(_requested, pyobj)
      PyException.from_python_value(pyobj)
    end

    def convert_fraction(_requested, pyobj)
      numerator = pyconvert(Integer, Core.pygetattr(pyobj, "numerator"))
      denominator = pyconvert(Integer, Core.pygetattr(pyobj, "denominator"))
      Rational(numerator, denominator)
    end

    def convert_numeric_from_fraction(requested, pyobj)
      convert_numeric_value(requested, convert_fraction(Rational, pyobj))
    end

    def convert_date(_requested, pyobj)
      return UNCONVERTED if Core.pyisinstance?(pyobj, datetime_datetime_type)

      year = pyconvert(Integer, Core.pygetattr(pyobj, "year"))
      month = pyconvert(Integer, Core.pygetattr(pyobj, "month"))
      day = pyconvert(Integer, Core.pygetattr(pyobj, "day"))
      Date.new(year, month, day)
    end

    def convert_time_of_day(_requested, pyobj)
      return UNCONVERTED if aware_datetime_value?(pyobj)

      hour = pyconvert(Integer, Core.pygetattr(pyobj, "hour"))
      minute = pyconvert(Integer, Core.pygetattr(pyobj, "minute"))
      second = pyconvert(Integer, Core.pygetattr(pyobj, "second"))
      microsecond = pyconvert(Integer, Core.pygetattr(pyobj, "microsecond"))

      PythonCall::TimeOfDay.new(hour, minute, second, microsecond)
    end

    def convert_datetime(_requested, pyobj)
      return UNCONVERTED if aware_datetime_value?(pyobj)

      year = pyconvert(Integer, Core.pygetattr(pyobj, "year"))
      month = pyconvert(Integer, Core.pygetattr(pyobj, "month"))
      day = pyconvert(Integer, Core.pygetattr(pyobj, "day"))
      hour = pyconvert(Integer, Core.pygetattr(pyobj, "hour"))
      min = pyconvert(Integer, Core.pygetattr(pyobj, "minute"))
      sec = pyconvert(Integer, Core.pygetattr(pyobj, "second"))
      usec = pyconvert(Integer, Core.pygetattr(pyobj, "microsecond"))
      offset = convert_datetime_offset(pyobj)

      DateTime.civil(year, month, day, hour, min, sec + Rational(usec, 1_000_000), offset)
    end

    def convert_time_delta(_requested, pyobj)
      PythonCall::TimeDelta.new(total_microseconds_from_timedelta_parts(*timedelta_parts(pyobj)))
    end

    def convert_time_delta_to_period(requested, pyobj)
      days, seconds, microseconds = timedelta_parts(pyobj)
      if requested == PythonCall::NumpyDates::Microsecond
        return UNCONVERTED if days.abs >= 106_751_990

        PythonCall::NumpyDates::Microsecond.new(total_microseconds_from_timedelta_parts(days, seconds, microseconds))
      elsif requested == PythonCall::NumpyDates::Millisecond
        return UNCONVERTED unless (microseconds % 1_000).zero?

        PythonCall::NumpyDates::Millisecond.new((days * 86_400 + seconds) * 1_000 + (microseconds / 1_000))
      elsif requested == PythonCall::NumpyDates::Second
        return UNCONVERTED unless microseconds.zero?

        PythonCall::NumpyDates::Second.new(days * 86_400 + seconds)
      elsif requested == PythonCall::NumpyDates::Nanosecond
        return UNCONVERTED if days.abs >= 106_751

        PythonCall::NumpyDates::Nanosecond.new(total_microseconds_from_timedelta_parts(days, seconds, microseconds) * 1_000)
      else
        UNCONVERTED
      end
    end

    def convert_pandas_na(requested, _pyobj)
      return nil if requested == NilClass
      return PythonCall::MISSING if requested == PythonCall::Missing

      UNCONVERTED
    end

    def convert_ctypes_integer(requested, pyobj, kind:)
      value = Core.pygetattr(pyobj, "value")
      scalar =
        case kind
        when :char
          byte_obj = Core.pygetitem(value, 0)
          byte = pyconvert(Integer, byte_obj)
          byte > 127 ? byte - 256 : byte
        else
          pyconvert(Integer, value)
        end
      convert_numeric_value(requested, scalar)
    ensure
      Core.pydel!(byte_obj) if defined?(byte_obj) && byte_obj.is_a?(Core::Py)
      Core.pydel!(value) if defined?(value) && value.is_a?(Core::Py)
    end

    def convert_ctypes_float(requested, pyobj)
      value = Core.pygetattr(pyobj, "value")
      convert_numeric_value(requested, pyconvert(Float, value))
    ensure
      Core.pydel!(value) if defined?(value) && value.is_a?(Core::Py)
    end

    def convert_ctypes_wchar(requested, pyobj)
      value = Core.pygetattr(pyobj, "value")
      ord_fn = Core.pygetattr(Core.builtins, "ord")
      codepoint_obj = Core.pycall(ord_fn, value)
      codepoint = pyconvert(Integer, codepoint_obj)
      convert_numeric_value(requested, codepoint)
    ensure
      Core.pydel!(codepoint_obj) if defined?(codepoint_obj) && codepoint_obj.is_a?(Core::Py)
      Core.pydel!(ord_fn) if defined?(ord_fn) && ord_fn.is_a?(Core::Py)
      Core.pydel!(value) if defined?(value) && value.is_a?(Core::Py)
    end

    def convert_ctypes_char_pointer_string(_requested, pyobj)
      value = Core.pygetattr(pyobj, "value")
      return UNCONVERTED if py_none_value?(value)

      convert_bytes(String, value)
    ensure
      Core.pydel!(value) if defined?(value) && value.is_a?(Core::Py)
    end

    def convert_ctypes_wchar_pointer_string(_requested, pyobj)
      value = Core.pygetattr(pyobj, "value")
      return UNCONVERTED if py_none_value?(value)

      convert_str(String, value)
    ensure
      Core.pydel!(value) if defined?(value) && value.is_a?(Core::Py)
    end

    def convert_ctypes_pointer(_requested, pyobj)
      Fiddle::Pointer.new(ctypes_pointer_address(pyobj))
    end

    def decode_numpy_scalar_via_pyarray(pyobj)
      wrapped = Wrap::PyArray.try_convert(pyobj, copy: false)
      return UNCONVERTED if wrapped.equal?(UNCONVERTED)
      return UNCONVERTED unless wrapped.ndim.zero?

      wrapped.to_a
    rescue PythonCall::PythonError, TypeError
      UNCONVERTED
    end

    def decode_numpy_scalar_direct(pyobj)
      descriptor = NUMPY_DIRECT_SIMPLE_SCALAR_TYPES[Core.pytype_name(pyobj)]
      return UNCONVERTED if descriptor.nil?

      bytes = numpy_simple_object_value_bytes(pyobj, descriptor.fetch(:size))
      case descriptor.fetch(:kind)
      when :boolean
        !bytes.unpack1("C").zero?
      when :integer
        bytes.unpack1(descriptor.fetch(:template))
      when :float16
        decode_float16_direct(bytes)
      when :float
        bytes.unpack1(descriptor.fetch(:template))
      when :complex
        decode_complex_direct(bytes, descriptor)
      else
        UNCONVERTED
      end
    rescue StandardError
      UNCONVERTED
    end

    def convert_numpy_scalar_item(requested, pyobj)
      decoded = decode_numpy_scalar_direct(pyobj)
      decoded = decode_numpy_scalar_via_pyarray(pyobj) if decoded.equal?(UNCONVERTED)
      return UNCONVERTED if decoded.equal?(UNCONVERTED)
      return decoded if requested == :boolean && (decoded == true || decoded == false)
      return convert_numeric_value(requested, decoded ? 1 : 0) if decoded == true || decoded == false

      convert_numeric_value(requested, decoded)
    end

    def convert_numpy_datetime64(_requested, pyobj)
      value, unit, step = numpy_datetime_parts(pyobj)
      if _requested.is_a?(Class) && _requested <= PythonCall::NumpyDates::InlineDateTime64
        return _requested == PythonCall::NumpyDates::InlineDateTime64 ? _requested.new(value, unit, step) : _requested.new(value)
      end

      PythonCall::NumpyDates::DateTime64.new(value, unit, step)
    end

    def convert_numpy_timedelta64(_requested, pyobj)
      value, unit, step = numpy_timedelta_parts(pyobj)
      if _requested.is_a?(Class) && _requested <= PythonCall::NumpyDates::InlineTimeDelta64
        return _requested == PythonCall::NumpyDates::InlineTimeDelta64 ? _requested.new(value, unit, step) : _requested.new(value)
      end

      PythonCall::NumpyDates::TimeDelta64.new(value, unit, step)
    end

    def convert_numpy_datetime_to_datetime(_requested, pyobj)
      convert_numpy_datetime64(PythonCall::NumpyDates::DateTime64, pyobj).to_instant(DateTime)
    rescue ArgumentError, RangeError
      UNCONVERTED
    end

    def convert_numpy_datetime_to_date(_requested, pyobj)
      convert_numpy_datetime64(PythonCall::NumpyDates::DateTime64, pyobj).to_instant(Date)
    rescue ArgumentError, RangeError
      UNCONVERTED
    end

    def convert_numpy_datetime_to_instant(requested, pyobj)
      convert_numpy_datetime64(PythonCall::NumpyDates::DateTime64, pyobj).to_instant(requested)
    rescue ArgumentError, RangeError
      UNCONVERTED
    end

    def convert_numpy_timedelta_to_time_delta(_requested, pyobj)
      convert_numpy_timedelta64(PythonCall::NumpyDates::TimeDelta64, pyobj).to_time_delta
    rescue ArgumentError, RangeError
      UNCONVERTED
    end

    def convert_numpy_timedelta_to_period(requested, pyobj)
      convert_numpy_timedelta64(PythonCall::NumpyDates::TimeDelta64, pyobj).to_period(requested)
    rescue ArgumentError, RangeError, TypeError
      UNCONVERTED
    end

    def convert_numpy_datetime_missing(requested, pyobj)
      value = convert_numpy_datetime64(PythonCall::NumpyDates::DateTime64, pyobj)
      return PythonCall::MISSING if requested == PythonCall::Missing && value.nat?
      return nil if requested == NilClass && value.nat?

      UNCONVERTED
    end

    def convert_numpy_timedelta_missing(requested, pyobj)
      value = convert_numpy_timedelta64(PythonCall::NumpyDates::TimeDelta64, pyobj)
      return PythonCall::MISSING if requested == PythonCall::Missing && value.nat?
      return nil if requested == NilClass && value.nat?

      UNCONVERTED
    end

    def convert_ruby_value(requested, pyobj)
      value = RubyWrap.pyrbvalue(pyobj)
      return value if requested == Object
      return value if requested == :boolean && (value == true || value == false)
      return value if value.is_a?(requested)

      UNCONVERTED
    end

    def convert_sequence(_requested, pyobj)
      return convert_typed_tuple(_requested, pyobj) if _requested.is_a?(TupleType)

      element_target = sequence_element_target_for(_requested)
      out = []
      Core.py_each(pyobj) do |item|
        out << pyconvert(element_target, item)
      end
      out
    end

    def convert_mapping(_requested, pyobj)
      key_target, value_target = mapping_targets_for(_requested)
      out = {}
      items = Core.pycall(Core.pygetattr(pyobj, "items"))
      Core.py_each(items) do |pair|
        key = pyconvert(key_target, Core.pygetitem(pair, 0))
        value = pyconvert(value_target, Core.pygetitem(pair, 1))
        out[key] = value
      end
      out
    end

    def convert_set(_requested, pyobj)
      element_target = sequence_element_target_for(_requested)
      out = Set.new
      Core.py_each(pyobj) do |item|
        out << pyconvert(element_target, item)
      end
      out
    end

    def convert_buffer_array(_requested, pyobj)
      wrapped = Wrap::PyArray.try_convert(pyobj)
      return UNCONVERTED if wrapped.equal?(UNCONVERTED)

      element_target =
        if _requested == Array
          wrapped.element_type
        else
          sequence_element_target_for(_requested)
        end

      return wrapped.to_a if element_target == wrapped.element_type

      wrapped.copy(element_type: element_target)
    end

    def convert_py(_requested, pyobj)
      pyobj
    end

    def materialize_wrapped_array(wrapped, element_target)
      return [] if wrapped.ndim == 1 && wrapped.shape.first.to_i.zero?
      return [] if wrapped.ndim.positive? && wrapped.shape.include?(0)
      return materialize_wrapped_array_scalar(wrapped, element_target) if wrapped.ndim.zero?

      Array.new(wrapped.shape.first) do |index|
        if wrapped.ndim == 1
          materialize_wrapped_array_value(wrapped[index], element_target)
        else
          child = wrapped[index]
          child.is_a?(Wrap::PyArray) ? materialize_wrapped_array(child, element_target) : materialize_wrapped_array_value(child, element_target)
        end
      end
    end

    def materialize_wrapped_array_scalar(wrapped, element_target)
      materialize_wrapped_array_value(wrapped[], element_target)
    end

    def materialize_wrapped_array_value(value, element_target)
      return value if conversion_matches_target?(element_target, value)
      return pyconvert(element_target, value) if value.is_a?(Core::Py)

      coerced = try_coerce_ruby_value(element_target, value)
      return coerced unless coerced.equal?(UNCONVERTED)

      pyconvert(element_target, PythonCall.py(value))
    end

    def convert_datetime_offset(pyobj)
      utcoffset = Core.pycall(Core.pygetattr(pyobj, "utcoffset"))
      return 0 if utcoffset.nil? || (utcoffset.is_a?(Core::Py) && PythonCall.pyis(utcoffset, PythonCall.pybuiltins.None))

      days = pyconvert(Integer, Core.pygetattr(utcoffset, "days"))
      seconds = pyconvert(Integer, Core.pygetattr(utcoffset, "seconds"))
      microseconds = pyconvert(Integer, Core.pygetattr(utcoffset, "microseconds"))
      Rational(days * 86_400 + seconds, 86_400) + Rational(microseconds, 86_400 * 1_000_000)
    end

    def timedelta_parts(pyobj)
      [
        pyconvert(Integer, Core.pygetattr(pyobj, "days")),
        pyconvert(Integer, Core.pygetattr(pyobj, "seconds")),
        pyconvert(Integer, Core.pygetattr(pyobj, "microseconds"))
      ]
    end

    def total_microseconds_from_timedelta_parts(days, seconds, microseconds)
      (days * 86_400 + seconds) * 1_000_000 + microseconds
    end

    def step_sign(step)
      step.positive? ? 1 : -1
    end

    def register_ctypes_rules!
      ctypes_priority = PYCONVERT_PRIORITY_ARRAY + 1

      CTYPES_INTEGER_RULES.each do |pytypename, kind|
        converter = lambda do |requested, pyobj|
          convert_ctypes_integer(requested, pyobj, kind: kind)
        end
        pyconvert_add_rule(pytypename, Integer, converter, ctypes_priority)
        pyconvert_add_rule(pytypename, Numeric, converter, ctypes_priority)
      end

      pyconvert_add_rule("ctypes:c_wchar", Integer, method(:convert_ctypes_wchar), ctypes_priority)
      pyconvert_add_rule("ctypes:c_wchar", Numeric, method(:convert_ctypes_wchar), ctypes_priority)

      CTYPES_FLOAT_RULES.each do |pytypename|
        pyconvert_add_rule(pytypename, Float, method(:convert_ctypes_float), ctypes_priority)
        pyconvert_add_rule(pytypename, Numeric, method(:convert_ctypes_float), ctypes_priority)
      end

      CTYPES_POINTER_RULES.each do |pytypename|
        pyconvert_add_rule(pytypename, Fiddle::Pointer, method(:convert_ctypes_pointer), ctypes_priority)
      end
      pyconvert_add_rule("ctypes:c_char_p", String, method(:convert_ctypes_char_pointer_string), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("ctypes:c_wchar_p", String, method(:convert_ctypes_wchar_pointer_string), PYCONVERT_PRIORITY_NORMAL)
    end

    def register_numpy_rules!
      NUMPY_BOOLEAN_TYPES.each do |pytypename|
        pyconvert_add_rule(pytypename, :boolean, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_ARRAY)
        pyconvert_add_rule(pytypename, Numeric, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_NORMAL)
      end

      NUMPY_INTEGER_TYPES.each do |pytypename|
        pyconvert_add_rule(pytypename, Integer, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_ARRAY)
        pyconvert_add_rule(pytypename, Numeric, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_NORMAL)
      end

      NUMPY_FLOAT_TYPES.each do |pytypename|
        pyconvert_add_rule(pytypename, Float, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_ARRAY)
        pyconvert_add_rule(pytypename, Numeric, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_NORMAL)
      end

      NUMPY_COMPLEX_TYPES.each do |pytypename|
        pyconvert_add_rule(pytypename, Complex, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_ARRAY)
        pyconvert_add_rule(pytypename, Numeric, method(:convert_numpy_scalar_item), PYCONVERT_PRIORITY_NORMAL)
      end

      pyconvert_add_rule("numpy:datetime64", PythonCall::NumpyDates::DateTime64, method(:convert_numpy_datetime64), PYCONVERT_PRIORITY_ARRAY)
      pyconvert_add_rule("numpy:datetime64", PythonCall::NumpyDates::InlineDateTime64, method(:convert_numpy_datetime64), PYCONVERT_PRIORITY_ARRAY)
      pyconvert_add_rule("numpy:datetime64", PythonCall::NumpyDates::DatesInstant, method(:convert_numpy_datetime_to_instant), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numpy:datetime64", DateTime, method(:convert_numpy_datetime_to_datetime), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numpy:datetime64", Date, method(:convert_numpy_datetime_to_date), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numpy:datetime64", PythonCall::Missing, method(:convert_numpy_datetime_missing), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numpy:datetime64", NilClass, method(:convert_numpy_datetime_missing), PYCONVERT_PRIORITY_NORMAL)

      pyconvert_add_rule("numpy:timedelta64", PythonCall::NumpyDates::TimeDelta64, method(:convert_numpy_timedelta64), PYCONVERT_PRIORITY_ARRAY)
      pyconvert_add_rule("numpy:timedelta64", PythonCall::NumpyDates::InlineTimeDelta64, method(:convert_numpy_timedelta64), PYCONVERT_PRIORITY_ARRAY)
      pyconvert_add_rule("numpy:timedelta64", PythonCall::TimeDelta, method(:convert_numpy_timedelta_to_time_delta), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numpy:timedelta64", PythonCall::NumpyDates::DatesPeriod, method(:convert_numpy_timedelta_to_period), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numpy:timedelta64", PythonCall::NumpyDates::Period, method(:convert_numpy_timedelta_to_period), PYCONVERT_PRIORITY_NORMAL)
      PythonCall::NumpyDates.period_classes.each do |period_class|
        pyconvert_add_rule("numpy:timedelta64", period_class, method(:convert_numpy_timedelta_to_period), PYCONVERT_PRIORITY_NORMAL)
      end
      pyconvert_add_rule("numpy:timedelta64", PythonCall::Missing, method(:convert_numpy_timedelta_missing), PYCONVERT_PRIORITY_NORMAL)
      pyconvert_add_rule("numpy:timedelta64", NilClass, method(:convert_numpy_timedelta_missing), PYCONVERT_PRIORITY_NORMAL)
    end

    def datetime_module
      @datetime_module ||= Core.pyimport("datetime")
    end

    def datetime_datetime_type
      @datetime_datetime_type ||= Core.pygetattr(datetime_module, "datetime")
    end

    def aware_datetime_value?(pyobj)
      utcoffset = Core.pycall(Core.pygetattr(pyobj, "utcoffset"))
      !(utcoffset.nil? || (utcoffset.is_a?(Core::Py) && PythonCall.pyis(utcoffset, PythonCall.pybuiltins.None)))
    end

    def convert_numeric_value(requested, value)
      return value if requested.is_a?(Class) && value.is_a?(requested)
      return value if requested.is_a?(Module) && value.is_a?(requested)

      return numeric_to_integer(value) if requested == Integer
      return numeric_to_float(value) if requested == Float
      return numeric_to_complex(value) if requested == Complex
      return numeric_to_rational(value) if requested == Rational

      UNCONVERTED
    end

    def numeric_to_integer(value)
      case value
      when Integer
        value
      when Float
        return UNCONVERTED unless value.finite? && value == value.to_i.to_f

        value.to_i
      when Rational
        return UNCONVERTED unless value.denominator == 1

        value.numerator
      when Complex
        return UNCONVERTED unless value.imag.zero?

        numeric_to_integer(value.real)
      else
        UNCONVERTED
      end
    end

    def convert_typed_tuple(requested, pyobj)
      out = []
      Core.py_each(pyobj) do |item|
        index = out.length
        expected_type = tuple_member_type(requested, index)
        return UNCONVERTED if expected_type.nil?

        out << pyconvert(expected_type, item)
      end
      return UNCONVERTED unless tuple_length_match?(requested, out.length)

      out
    end

    def tuple_length_match?(requested, length)
      return false if length < requested.types.length

      !requested.rest_type.nil? || length == requested.types.length
    end

    def tuple_member_type(requested, index)
      return requested.types[index] if index < requested.types.length

      requested.rest_type
    end

    def tuple_target_narrower_or_equal?(lhs, rhs)
      return false unless tuple_length_subset?(lhs, rhs)

      if lhs.rest_type
        lhs.types.each_with_index do |lhs_type, index|
          rhs_type = tuple_member_type(rhs, index)
          return false if rhs_type.nil? || !target_narrower_or_equal?(lhs_type, rhs_type)
        end

        return false unless rhs.rest_type

        return target_narrower_or_equal?(lhs.rest_type, rhs.rest_type)
      end

      lhs.types.each_with_index.all? do |lhs_type, index|
        rhs_type = tuple_member_type(rhs, index)
        rhs_type && target_narrower_or_equal?(lhs_type, rhs_type)
      end
    end

    def tuple_length_subset?(lhs, rhs)
      if lhs.rest_type
        return false unless rhs.rest_type
        return false if lhs.types.length < rhs.types.length

        true
      else
        tuple_length_match?(rhs, lhs.types.length)
      end
    end

    def intersect_tuple_targets(lhs, rhs)
      if lhs.rest_type.nil? && rhs.rest_type.nil?
        return NO_TARGET unless lhs.types.length == rhs.types.length

        types = lhs.types.zip(rhs.types).map do |lhs_type, rhs_type|
          intersection = intersect_target_types(lhs_type, rhs_type)
          return NO_TARGET if intersection.equal?(NO_TARGET)

          intersection
        end
        return TupleType.new(types)
      end

      if lhs.rest_type.nil? || rhs.rest_type.nil?
        exact = lhs.rest_type.nil? ? lhs : rhs
        variadic = lhs.rest_type.nil? ? rhs : lhs
        return NO_TARGET unless tuple_length_match?(variadic, exact.types.length)

        types = exact.types.each_with_index.map do |exact_type, index|
          intersection = intersect_target_types(exact_type, tuple_member_type(variadic, index))
          return NO_TARGET if intersection.equal?(NO_TARGET)

          intersection
        end
        return TupleType.new(types)
      end

      prefix_length = [lhs.types.length, rhs.types.length].max
      prefix_types = Array.new(prefix_length) do |index|
        intersection = intersect_target_types(tuple_member_type(lhs, index), tuple_member_type(rhs, index))
        return NO_TARGET if intersection.equal?(NO_TARGET)

        intersection
      end
      rest_type = intersect_target_types(lhs.rest_type, rhs.rest_type)
      return NO_TARGET if rest_type.equal?(NO_TARGET)

      TupleType.new(prefix_types, rest_type: rest_type)
    end

    def numeric_to_float(value)
      case value
      when Float
        value
      when Integer, Rational
        value.to_f
      when Complex
        return UNCONVERTED unless value.imag.zero?

        numeric_to_float(value.real)
      else
        UNCONVERTED
      end
    end

    def numeric_to_complex(value)
      case value
      when Complex
        value
      when Integer, Float, Rational
        Complex(value, 0)
      else
        UNCONVERTED
      end
    end

    def numeric_to_rational(value)
      case value
      when Rational
        value
      when Integer
        Rational(value, 1)
      when Float
        return UNCONVERTED unless value.finite?

        value.to_r
      when Complex
        return UNCONVERTED unless value.imag.zero?

        numeric_to_rational(value.real)
      else
        UNCONVERTED
      end
    end

    def sequence_element_target_for(requested)
      case requested
      when ArrayType, SetType, PyIterableType, PyListType, PySetType
        requested.element_type
      else
        Object
      end
    end

    def mapping_targets_for(requested)
      return [requested.key_type, requested.value_type] if requested.is_a?(HashType) || requested.is_a?(PyDictType)

      [Object, Object]
    end

    def pyiterable_element_target_for(requested)
      return requested.element_type if requested.is_a?(PyIterableType)

      Core::Py
    end

    def pylist_element_target_for(requested)
      return requested.element_type if requested.is_a?(PyListType)

      Core::Py
    end

    def pyset_element_target_for(requested)
      return requested.element_type if requested.is_a?(PySetType)

      Core::Py
    end

    def pydict_targets_for(requested)
      return [requested.key_type, requested.value_type] if requested.is_a?(PyDictType)

      [Core::Py, Core::Py]
    end

    def pair_targets_for(requested)
      return [requested.key_type, requested.value_type] if requested.is_a?(PairType)

      [Object, Object]
    end

    def pyarray_targets_for(requested)
      return {} unless requested.is_a?(PyArrayType)

      {
        element_type: requested.element_type,
        ndim: requested.ndim,
        mutable: requested.mutable,
        linear: requested.linear,
        raw_type: requested.raw_type
      }
    end

    def py_none_value?(pyobj)
      Core.pyis(pyobj, builtins_none_value)
    end

    def py_true_value?(pyobj)
      Core.pyis(pyobj, builtins_true_value)
    end

    def py_false_value?(pyobj)
      Core.pyis(pyobj, builtins_false_value)
    end

    def py_boolean_value?(pyobj)
      py_true_value?(pyobj) || py_false_value?(pyobj)
    end

    def py_integer_value?(pyobj)
      Core.pyisinstance?(pyobj, builtins_int_type) && !py_boolean_value?(pyobj)
    end

    def py_float_value?(pyobj)
      Core.pyisinstance?(pyobj, builtins_float_type)
    end

    def py_complex_value?(pyobj)
      Core.pyisinstance?(pyobj, builtins_complex_type)
    end

    def py_string_value?(pyobj)
      Core.pyisinstance?(pyobj, builtins_str_type)
    end

    def py_range_value?(pyobj)
      Core.pyisinstance?(pyobj, builtins_range_type)
    end

    def builtins_none_value
      @builtins_none_value ||= Core.pygetattr(Core.builtins, "None")
    end

    def builtins_true_value
      @builtins_true_value ||= Core.pygetattr(Core.builtins, "True")
    end

    def builtins_false_value
      @builtins_false_value ||= Core.pygetattr(Core.builtins, "False")
    end

    def builtins_type_type
      @builtins_type_type ||= Core.pygetattr(Core.builtins, "type")
    end

    def builtins_bool_type
      @builtins_bool_type ||= Core.pygetattr(Core.builtins, "bool")
    end

    def builtins_int_type
      @builtins_int_type ||= Core.pygetattr(Core.builtins, "int")
    end

    def builtins_float_type
      @builtins_float_type ||= Core.pygetattr(Core.builtins, "float")
    end

    def builtins_complex_type
      @builtins_complex_type ||= Core.pygetattr(Core.builtins, "complex")
    end

    def builtins_str_type
      @builtins_str_type ||= Core.pygetattr(Core.builtins, "str")
    end

    def builtins_range_type
      @builtins_range_type ||= Core.pygetattr(Core.builtins, "range")
    end

    def ctypes_module
      @ctypes_module ||= Core.pyimport("ctypes")
    end

    def ctypes_void_p_type
      @ctypes_void_p_type ||= Core.pygetattr(ctypes_module, "c_void_p")
    end

    def ctypes_pointer_address(pyobj)
      cast = Core.pygetattr(ctypes_module, "cast")
      casted = Core.pycall(cast, pyobj, ctypes_void_p_type)
      value = Core.pygetattr(casted, "value")
      return 0 if PythonCall.pyis(value, PythonCall.pybuiltins.None)

      pyconvert(Integer, value)
    ensure
      Core.pydel!(cast) if defined?(cast) && cast.is_a?(Core::Py)
      Core.pydel!(casted) if defined?(casted) && casted.is_a?(Core::Py)
      Core.pydel!(value) if defined?(value) && value.is_a?(Core::Py)
    end

    def numpy_dtype_name(pyobj)
      dtype = Core.pygetattr(pyobj, "dtype")
      name = Core.pygetattr(dtype, "name")
      pyconvert(String, name)
    ensure
      Core.pydel!(dtype) if defined?(dtype) && dtype.is_a?(Core::Py)
      Core.pydel!(name) if defined?(name) && name.is_a?(Core::Py)
    end

    def numpy_scalar_int64(pyobj)
      direct = numpy_temporal_scalar_int64_direct(pyobj)
      return direct unless direct.equal?(UNCONVERTED)

      decoded = decode_numpy_scalar_via_pyarray(pyobj)
      if decoded.is_a?(PythonCall::NumpyDates::DateTime64) || decoded.is_a?(PythonCall::NumpyDates::TimeDelta64)
        return decoded.value
      end
      return decoded if decoded.is_a?(Integer)

      view_method = Core.pygetattr(pyobj, "view")
      viewed = Core.pycall(view_method, "int64")
      viewed_decoded = decode_numpy_scalar_via_pyarray(viewed)
      return viewed_decoded if viewed_decoded.is_a?(Integer)

      raise TypeError, "cannot decode #{Core.pytype_name(pyobj)} scalar as int64"
    ensure
      Core.pydel!(view_method) if defined?(view_method) && view_method.is_a?(Core::Py)
      Core.pydel!(viewed) if defined?(viewed) && viewed.is_a?(Core::Py)
    end

    def numpy_datetime_parts(pyobj)
      dtype_name = numpy_dtype_name(pyobj)
      unit, step = PythonCall::NumpyDates.parse_dtype_name(dtype_name, "datetime64")
      direct = numpy_temporal_scalar_int64_direct(pyobj)
      return [direct, unit, step] unless direct.equal?(UNCONVERTED)

      decoded = decode_numpy_scalar_via_pyarray(pyobj)
      if decoded.is_a?(PythonCall::NumpyDates::DateTime64)
        return [decoded.value, decoded.unit, decoded.step]
      end

      [numpy_scalar_int64(pyobj), unit, step]
    end

    def numpy_timedelta_parts(pyobj)
      dtype_name = numpy_dtype_name(pyobj)
      unit, step = PythonCall::NumpyDates.parse_dtype_name(dtype_name, "timedelta64")
      direct = numpy_temporal_scalar_int64_direct(pyobj)
      return [direct, unit, step] unless direct.equal?(UNCONVERTED)

      decoded = decode_numpy_scalar_via_pyarray(pyobj)
      if decoded.is_a?(PythonCall::NumpyDates::TimeDelta64)
        return [decoded.value, decoded.unit, decoded.step]
      end

      [numpy_scalar_int64(pyobj), unit, step]
    end

    def numpy_simple_object_value_bytes(pyobj, byte_length)
      value_ptr = Fiddle::Pointer.new(
        PythonCall.getptr(pyobj).to_i + PythonCall::C::API::Types::PyObjectHead.size
      )
      value_ptr[0, byte_length]
    end

    def decode_complex_direct(bytes, descriptor)
      component_size = descriptor.fetch(:component_size)
      if descriptor.fetch(:component_kind) == :float16
        real = decode_float16_direct(bytes[0, component_size])
        imag = decode_float16_direct(bytes[component_size, component_size])
      else
        template = descriptor.fetch(:component_template)
        real = bytes[0, component_size].unpack1(template)
        imag = bytes[component_size, component_size].unpack1(template)
      end

      Complex(real, imag)
    end

    def decode_float16_direct(bytes)
      bits = bytes.unpack1(NUMPY_DIRECT_LITTLE_ENDIAN ? "S<" : "S>")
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

    def numpy_temporal_scalar_int64_direct(pyobj)
      return UNCONVERTED unless NUMPY_DIRECT_TEMPORAL_TYPES.include?(Core.pytype_name(pyobj))

      numpy_simple_object_value_bytes(pyobj, 8).unpack1(NUMPY_DIRECT_INT64_TEMPLATE)
    rescue StandardError
      UNCONVERTED
    end

    def requested_type_name(requested)
      return requested.types.map { |type| requested_type_name(type) }.join(" | ") if requested.is_a?(UnionType)
      return requested.inspect if collection_target?(requested)
      return "Boolean" if requested == :boolean

      requested.respond_to?(:name) && requested.name ? requested.name : requested.inspect
    end

    def unique_members(types)
      types.each_with_object([]) do |type, out|
        out << type unless out.include?(type)
      end
    end

    def conversion_matches_target?(requested, value)
      return true if requested == Object

      if requested.is_a?(UnionType)
        return requested.types.any? { |type| conversion_matches_target?(type, value) }
      end

      case requested
      when ArrayType
        return value.is_a?(Array) && value.all? { |item| conversion_matches_target?(requested.element_type, item) }
      when SetType
        return value.is_a?(Set) && value.all? { |item| conversion_matches_target?(requested.element_type, item) }
      when HashType
        return value.is_a?(Hash) && value.all? { |key, val| conversion_matches_target?(requested.key_type, key) && conversion_matches_target?(requested.value_type, val) }
      when PairType
        return value.is_a?(PythonCall::Pair) && conversion_matches_target?(requested.key_type, value.key) && conversion_matches_target?(requested.value_type, value.value)
      when TupleType
        return value.is_a?(Array) &&
          tuple_length_match?(requested, value.length) &&
          value.each_with_index.all? do |item, index|
            type = tuple_member_type(requested, index)
            type && conversion_matches_target?(type, item)
          end
      when NamedTupleType
        return value.is_a?(PythonCall::NamedTuple) &&
          value.names == requested.names &&
          value.values.length == requested.types.length &&
          value.values.zip(requested.types).all? { |item, type| conversion_matches_target?(type, item) }
      when PyIterableType
        return value.is_a?(Wrap::PyIterable) &&
          target_narrower_or_equal?(value.element_type, requested.element_type)
      when PyListType
        return value.is_a?(Wrap::PyList) &&
          target_narrower_or_equal?(value.element_type, requested.element_type)
      when PySetType
        return value.is_a?(Wrap::PySet) &&
          target_narrower_or_equal?(value.element_type, requested.element_type)
      when PyDictType
        return value.is_a?(Wrap::PyDict) &&
          target_narrower_or_equal?(value.key_type, requested.key_type) &&
          target_narrower_or_equal?(value.value_type, requested.value_type)
      when PyArrayType
        return value.is_a?(Wrap::PyArray) && value.matches_target?(requested)
      end

      return value == true || value == false if requested == :boolean
      return value.is_a?(requested) if requested.is_a?(Class) || requested.is_a?(Module)

      false
    end

    def collection_target?(type)
      type.is_a?(ArrayType) ||
        type.is_a?(SetType) ||
        type.is_a?(HashType) ||
        type.is_a?(PairType) ||
        type.is_a?(TupleType) ||
        type.is_a?(NamedTupleType) ||
        type.is_a?(PyIterableType) ||
        type.is_a?(PyListType) ||
        type.is_a?(PySetType) ||
        type.is_a?(PyDictType) ||
        type.is_a?(PyArrayType)
    end

    def collection_target_base(type)
      case type
      when ArrayType
        Array
      when SetType
        Set
      when HashType
        Hash
      when PairType
        PythonCall::Pair
      when TupleType
        Array
      when NamedTupleType
        PythonCall::NamedTuple
      when PyIterableType
        Wrap::PyIterable
      when PyListType
        Wrap::PyList
      when PySetType
        Wrap::PySet
      when PyDictType
        Wrap::PyDict
      when PyArrayType
        Wrap::PyArray
      else
        nil
      end
    end

    def python_type_short_name(pyobj)
      Core.pytype_name(pyobj).split(":", 2).last
    end

    def raise_python_type_error(message, context)
      type_error = Core.pygetattr(Core.builtins, "TypeError")
      C::API.call(:PyErr_SetString, type_error.ptr, Core.send(:c_string, message))
      Core.send(:raise_python_error, context)
    end
  end
end
