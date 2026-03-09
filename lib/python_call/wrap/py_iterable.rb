# frozen_string_literal: true

module PythonCall
  module Wrap
    class PyIterable
      include Enumerable

      attr_reader :element_type, :py

      def initialize(py, element_type: Core::Py)
        @py = py.is_a?(Core::Py) ? py : Core.py(py)
        @element_type = element_type
      end

      def each
        return enum_for(:each) unless block_given?

        Core.py_each(@py) do |item|
          yield PythonCall.pyconvert(@element_type, item)
        end
        self
      end

      def to_a
        each.to_a
      end

      def inspect
        "PyIterable(#{@py.inspect})"
      end
    end
  end
end
