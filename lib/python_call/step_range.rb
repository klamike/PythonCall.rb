# frozen_string_literal: true

module PythonCall
  class StepRange
    include Enumerable

    attr_reader :first, :step, :last

    def initialize(first, step, last)
      @first = Integer(first)
      @step = Integer(step)
      @last = Integer(last)
      raise ArgumentError, "step must not be zero" if @step.zero?
    end

    alias begin first
    alias end last

    def each
      return enum_for(:each) unless block_given?

      value = first
      if step.positive?
        while value <= last
          yield value
          value += step
        end
      else
        while value >= last
          yield value
          value += step
        end
      end

      self
    end

    def size
      return 0 if empty?

      ((last - first) / step).abs + 1
    end
    alias length size

    def empty?
      step.positive? ? first > last : first < last
    end

    def ==(other)
      case other
      when StepRange, Range, Array
        to_a == other.to_a
      else
        false
      end
    end

    def eql?(other)
      other.is_a?(StepRange) && first == other.first && step == other.step && last == other.last
    end

    def hash
      [first, step, last].hash
    end

    def inspect
      "StepRange(#{first}, #{step}, #{last})"
    end
  end
end
