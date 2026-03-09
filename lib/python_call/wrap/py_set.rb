# frozen_string_literal: true

require "set"

module PythonCall
  module Wrap
    class PySet
      include Enumerable

      attr_reader :element_type, :py

      def initialize(py, element_type: Core::Py)
        @py = py.is_a?(Core::Py) ? py : Core.py(py)
        @element_type = element_type
      end

      def length
        Core.pylen(@py)
      end
      alias size length

      def empty?
        length.zero?
      end

      def include?(value)
        typed_value = PythonCall::Convert.try_coerce_ruby_value(@element_type, value)
        return false if PythonCall::Convert.pyconvert_isunconverted(typed_value)

        Core.pycontains?(@py, typed_value)
      end
      alias_method :member?, :include?

      def add(*values)
        add_fn = mutable_method("add")
        values.each do |value|
          Core.pycall(add_fn, typed_value(value))
        end
        self
      end
      alias_method :push, :add
      alias_method :<<, :add
      alias_method :"push!", :add

      def delete(value)
        coerced = PythonCall::Convert.try_coerce_ruby_value(@element_type, value)
        return self if PythonCall::Convert.pyconvert_isunconverted(coerced)

        Core.pycall(mutable_method("discard"), coerced)
        self
      end
      alias_method :discard, :delete
      alias_method :"delete!", :delete

      def pop(value = PythonCall::UNDEFINED, default = PythonCall::UNDEFINED)
        if value.equal?(PythonCall::UNDEFINED)
          raise ArgumentError, "set must be non-empty" if empty?

          return PythonCall.pyconvert(@element_type, Core.pycall(mutable_method("pop")))
        end

        mutable_method("discard")

        matching = each.find { |item| item == value }
        if matching.nil?
          return default unless default.equal?(PythonCall::UNDEFINED)

          raise KeyError, "value not found: #{value.inspect}"
        end

        delete(value)
        matching
      end

      def clear
        Core.pycall(mutable_method("clear"))
        self
      end
      alias_method :"empty!", :clear

      def each
        return enum_for(:each) unless block_given?

        Core.py_each(@py) do |item|
          yield PythonCall.pyconvert(@element_type, item)
        end
        self
      end

      def copy
        self.class.new(Core.pycall(Core.pygetattr(@py, "copy")), element_type: @element_type)
      end
      alias_method :dup, :copy

      def to_set
        Set.new(each.to_a)
      end

      def inspect
        "PySet(#{to_set.inspect})"
      end

      private

      def mutable_method(name)
        if Core.pyhasattr?(@py, name)
          Core.pygetattr(@py, name)
        else
          raise TypeError, "Cannot mutate immutable Python set (likely frozenset)"
        end
      end

      def typed_value(value)
        PythonCall::Convert.coerce_ruby_value(@element_type, value)
      end
    end
  end
end
