# frozen_string_literal: true

module PythonCall
  class TimeDelta
    include Comparable

    attr_reader :total_microseconds

    def initialize(total_microseconds)
      @total_microseconds = Integer(total_microseconds)
    end

    def <=>(other)
      return nil unless other.is_a?(TimeDelta)

      total_microseconds <=> other.total_microseconds
    end

    def to_r
      Rational(total_microseconds, 1_000_000)
    end

    def to_f
      total_microseconds / 1_000_000.0
    end

    def inspect
      "TimeDelta(#{total_microseconds}us)"
    end

    def hash
      total_microseconds.hash
    end

    def eql?(other)
      other.is_a?(TimeDelta) && total_microseconds == other.total_microseconds
    end
  end
end
