# frozen_string_literal: true

module PythonCall
  module Wrap
    class PyList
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

      def [](index)
        PythonCall.pyconvert(@element_type, Core.pygetitem(@py, index))
      end

      def []=(index, value)
        Core.pysetitem(@py, index, typed_value(value))
        self
      end

      def each
        return enum_for(:each) unless block_given?

        Core.py_each(@py) do |item|
          yield PythonCall.pyconvert(@element_type, item)
        end
        self
      end

      def insert(index, value)
        Core.pycall(Core.pygetattr(@py, "insert"), Integer(index), typed_value(value))
        self
      end
      alias_method :"insert!", :insert

      def push(*values)
        append = Core.pygetattr(@py, "append")
        values.each do |value|
          Core.pycall(append, typed_value(value))
        end
        self
      end
      alias_method :<<, :push
      alias_method :"push!", :push

      def unshift(*values)
        values.reverse_each do |value|
          insert(0, value)
        end
        self
      end
      alias_method :pushfirst, :unshift
      alias_method :"pushfirst!", :unshift

      def concat(values)
        values.each { |value| push(value) }
        self
      end
      alias_method :"append!", :concat

      def prepend(values)
        Array(values).reverse_each do |value|
          insert(0, value)
        end
        self
      end
      alias_method :"prepend!", :prepend

      def pop(index = PythonCall::UNDEFINED)
        pop_fn = Core.pygetattr(@py, "pop")
        if index.equal?(PythonCall::UNDEFINED)
          PythonCall.pyconvert(@element_type, Core.pycall(pop_fn))
        else
          PythonCall.pyconvert(@element_type, Core.pycall(pop_fn, Integer(index)))
        end
      end

      def shift
        pop(0)
      end
      alias_method :popfirst, :shift
      alias_method :"popfirst!", :shift

      def popat(index)
        pop(Integer(index))
      end
      alias_method :"popat!", :popat

      def reverse!
        Core.pycall(Core.pygetattr(@py, "reverse"))
        self
      end

      def clear
        Core.pycall(Core.pygetattr(@py, "clear"))
        self
      end
      alias_method :"empty!", :clear

      def copy
        self.class.new(Core.pycall(Core.pygetattr(@py, "copy")), element_type: @element_type)
      end
      alias dup copy

      def to_a
        map { |x| x }
      end

      def inspect
        "PyList(#{to_a.inspect})"
      end

      private

      def typed_value(value)
        PythonCall::Convert.coerce_ruby_value(@element_type, value)
      end
    end
  end
end
