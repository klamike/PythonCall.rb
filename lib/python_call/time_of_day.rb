# frozen_string_literal: true

module PythonCall
  class TimeOfDay
    include Comparable

    attr_reader :hour, :minute, :second, :microsecond

    def initialize(hour, minute, second, microsecond = 0)
      @hour = Integer(hour)
      @minute = Integer(minute)
      @second = Integer(second)
      @microsecond = Integer(microsecond)
    end

    def <=>(other)
      return nil unless other.is_a?(TimeOfDay)

      [hour, minute, second, microsecond] <=> [other.hour, other.minute, other.second, other.microsecond]
    end

    def millisecond
      microsecond / 1_000
    end

    def microsecond_remainder
      microsecond % 1_000
    end

    def to_r
      Rational(hour * 3_600 + minute * 60 + second, 1) + Rational(microsecond, 1_000_000)
    end

    def inspect
      if microsecond.zero?
        format("TimeOfDay(%02d:%02d:%02d)", hour, minute, second)
      else
        format("TimeOfDay(%02d:%02d:%02d.%06d)", hour, minute, second, microsecond)
      end
    end

    def hash
      [hour, minute, second, microsecond].hash
    end

    def eql?(other)
      other.is_a?(TimeOfDay) &&
        hour == other.hour &&
        minute == other.minute &&
        second == other.second &&
        microsecond == other.microsecond
    end
  end
end
