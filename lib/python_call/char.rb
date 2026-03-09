# frozen_string_literal: true

module PythonCall
  class Char
    include Comparable

    attr_reader :value

    def initialize(value)
      @value =
        case value
        when Char
          value.value
        else
          string = String(value)
          raise ArgumentError, "Char expects exactly one Unicode character" unless string.length == 1

          string.dup.freeze
        end
    end

    def <=>(other)
      return nil unless other.is_a?(Char)

      value <=> other.value
    end

    def ==(other)
      other.is_a?(Char) && value == other.value
    end
    alias eql? ==

    def hash
      [self.class, value].hash
    end

    def ord
      value.ord
    end
    alias codepoint ord

    def to_s
      value
    end

    def inspect
      "Char(#{value.inspect})"
    end
  end
end
