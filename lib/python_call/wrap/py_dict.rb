# frozen_string_literal: true

module PythonCall
  module Wrap
    class PyDict
      include Enumerable

      attr_reader :key_type, :py, :value_type

      def initialize(py, key_type: Core::Py, value_type: Core::Py)
        @py = py.is_a?(Core::Py) ? py : Core.py(py)
        @key_type = key_type
        @value_type = value_type
      end

      def length
        Core.pylen(@py)
      end
      alias size length

      def empty?
        length.zero?
      end

      def [](key)
        coerced_key = typed_key(key)
        raise KeyError, "key not found: #{key.inspect}" unless Core.pycontains?(@py, coerced_key)

        PythonCall.pyconvert(@value_type, Core.pygetitem(@py, coerced_key))
      end

      def []=(key, value)
        Core.pysetitem(@py, typed_key(key), typed_value(value))
        self
      end
      alias_method :store, :[]=

      def each
        return enum_for(:each) unless block_given?

        items = Core.pycall(Core.pygetattr(@py, "items"))
        Core.py_each(items) do |pair|
          key = PythonCall.pyconvert(@key_type, Core.pygetitem(pair, 0))
          value = PythonCall.pyconvert(@value_type, Core.pygetitem(pair, 1))
          yield key, value
        end

        self
      end

      def each_key
        return enum_for(:each_key) unless block_given?

        Core.py_each(@py) do |key|
          yield PythonCall.pyconvert(@key_type, key)
        end

        self
      end

      def each_value
        return enum_for(:each_value) unless block_given?

        values = Core.pycall(Core.pygetattr(@py, "values"))
        Core.py_each(values) do |value|
          yield PythonCall.pyconvert(@value_type, value)
        end

        self
      end

      def key?(key)
        typed_key = PythonCall::Convert.try_coerce_ruby_value(@key_type, key)
        return false if PythonCall::Convert.pyconvert_isunconverted(typed_key)

        Core.pycontains?(@py, typed_key)
      end
      alias_method :has_key?, :key?
      alias_method :include?, :key?
      alias_method :member?, :key?

      def haskey(key)
        key?(key)
      end

      def fetch(key, default = PythonCall::UNDEFINED)
        return self[key] if key?(key)
        return yield key if block_given?
        return default unless default.equal?(PythonCall::UNDEFINED)

        raise KeyError, "key not found: #{key.inspect}"
      end

      def get(key, default = PythonCall::UNDEFINED)
        return self[key] if key?(key)
        return yield if block_given?

        raise ArgumentError, "missing default value" if default.equal?(PythonCall::UNDEFINED)

        materialize_default(default)
      end

      def get!(key, default = PythonCall::UNDEFINED)
        return self[key] if key?(key)

        value =
          if block_given?
            yield
          else
            raise ArgumentError, "missing default value" if default.equal?(PythonCall::UNDEFINED)

            materialize_default(default)
          end

        self[key] = value
        value
      end

      def fetch_or_store(key, default = PythonCall::UNDEFINED, &block)
        get!(key, default, &block)
      end

      def delete(key)
        return yield key if block_given? && !key?(key)
        return nil unless key?(key)

        coerced_key = typed_key(key)
        value = PythonCall.pyconvert(@value_type, Core.pygetitem(@py, coerced_key))
        Core.pydelitem(@py, coerced_key)
        value
      end

      def delete!(key)
        Core.pydelitem(@py, typed_key(key)) if key?(key)
        self
      end

      def clear
        Core.pycall(Core.pygetattr(@py, "clear"))
        self
      end
      alias_method :"empty!", :clear

      def copy
        self.class.new(
          Core.pycall(Core.pygetattr(@py, "copy")),
          key_type: @key_type,
          value_type: @value_type
        )
      end
      alias_method :dup, :copy

      def keys
        each_key.to_a
      end

      def values
        each_value.to_a
      end

      def to_h
        result = {}
        each do |key, value|
          result[key] = value
        end
        result
      end

      def inspect
        "PyDict(#{to_h.inspect})"
      end

      private

      def materialize_default(default)
        default.is_a?(Class) ? default.new : default
      end

      def typed_key(value)
        PythonCall::Convert.coerce_ruby_value(@key_type, value)
      end

      def typed_value(value)
        PythonCall::Convert.coerce_ruby_value(@value_type, value)
      end
    end
  end
end
