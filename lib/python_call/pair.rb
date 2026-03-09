# frozen_string_literal: true

module PythonCall
  class Pair
    attr_reader :key, :value

    def initialize(key, value)
      @key = key
      @value = value
    end

    def to_a
      [key, value]
    end

    def to_h
      {key => value}
    end

    def ==(other)
      case other
      when Pair
        key == other.key && value == other.value
      when Array
        other.length == 2 && other[0] == key && other[1] == value
      when Hash
        other.length == 1 && other[key] == value
      else
        false
      end
    end

    def eql?(other)
      other.is_a?(Pair) && key.eql?(other.key) && value.eql?(other.value)
    end

    def hash
      [key, value].hash
    end

    def inspect
      "Pair(#{key.inspect} => #{value.inspect})"
    end
  end
end
