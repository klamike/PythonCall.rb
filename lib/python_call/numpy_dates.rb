# frozen_string_literal: true

require "date"

module PythonCall
  module NumpyDates
    NAT = -(1 << 63)
    INT64_MAX = (1 << 63) - 1
    UNSPECIFIED = Object.new.freeze
    YEARS = "Y"
    MONTHS = "M"
    WEEKS = "W"
    DAYS = "D"
    HOURS = "h"
    MINUTES = "m"
    SECONDS = "s"
    MILLISECONDS = "ms"
    MICROSECONDS = "us"
    NANOSECONDS = "ns"
    PICOSECONDS = "ps"
    FEMTOSECONDS = "fs"
    ATTOSECONDS = "as"
    UNBOUND_UNITS = nil
    EPOCH = DateTime.civil(1970, 1, 1, 0, 0, 0, 0)
    NAT_STRINGS = %w[NaT nat NAT NaN nan NAN].freeze
    UNITS = [YEARS, MONTHS, WEEKS, DAYS, HOURS, MINUTES, SECONDS, MILLISECONDS, MICROSECONDS, NANOSECONDS, PICOSECONDS, FEMTOSECONDS, ATTOSECONDS].freeze
    DEFAULT_DATETIME_UNIT = NANOSECONDS
    DEFAULT_TIMEDELTA_UNIT = MICROSECONDS
    FIXED_DAY_RATIONALS = {
      "W" => Rational(7, 1),
      "D" => Rational(1, 1),
      "h" => Rational(1, 24),
      "m" => Rational(1, 1_440),
      "s" => Rational(1, 86_400),
      "ms" => Rational(1, 86_400_000),
      "us" => Rational(1, 86_400_000_000),
      "ns" => Rational(1, 86_400_000_000_000),
      "ps" => Rational(1, 86_400_000_000_000_000),
      "fs" => Rational(1, 86_400_000_000_000_000_000),
      "as" => Rational(1, 86_400_000_000_000_000_000_000)
    }.freeze
    FIXED_MICROSECOND_RATIONALS = {
      "W" => Rational(604_800_000_000, 1),
      "D" => Rational(86_400_000_000, 1),
      "h" => Rational(3_600_000_000, 1),
      "m" => Rational(60_000_000, 1),
      "s" => Rational(1_000_000, 1),
      "ms" => Rational(1_000, 1),
      "us" => Rational(1, 1),
      "ns" => Rational(1, 1_000),
      "ps" => Rational(1, 1_000_000),
      "fs" => Rational(1, 1_000_000_000),
      "as" => Rational(1, 1_000_000_000_000)
    }.freeze
    FIXED_ATTOSECOND_MULTIPLIERS = {
      "W" => 604_800_000_000_000_000_000_000,
      "D" => 86_400_000_000_000_000_000_000,
      "h" => 3_600_000_000_000_000_000_000,
      "m" => 60_000_000_000_000_000_000,
      "s" => 1_000_000_000_000_000_000,
      "ms" => 1_000_000_000_000_000,
      "us" => 1_000_000_000_000,
      "ns" => 1_000_000_000,
      "ps" => 1_000_000,
      "fs" => 1_000,
      "as" => 1
    }.freeze

    class Error < RangeError
    end

    class OverflowError < Error
    end

    class InexactError < Error
    end

    module_function

    def normalize_unit(unit)
      return nil if unit.nil?
      return DAYS if unit == Date || (unit.is_a?(Date) && !unit.is_a?(DateTime))
      return MILLISECONDS if unit == DateTime || unit.is_a?(DateTime)
      return MICROSECONDS if defined?(PythonCall::TimeDelta) && (unit == PythonCall::TimeDelta || unit.is_a?(PythonCall::TimeDelta))
      return unit.unit if unit.is_a?(Class) && unit < Period
      return unit.unit if unit.is_a?(Period)

      value = unit.is_a?(Symbol) ? unit.inspect.delete_prefix(":") : unit.to_s
      raise ArgumentError, "unsupported numpy time unit #{unit.inspect}" unless UNITS.include?(value)

      value
    end

    def parse_dtype_name(name, kind)
      return [nil, 1] if name == kind

      match = /\A#{Regexp.escape(kind)}\[(?:(\d+))?([A-Za-z]+)\]\z/.match(name)
      raise ArgumentError, "unsupported numpy dtype #{name.inspect}" if match.nil?

      [normalize_unit(match[2]), Integer(match[1] || 1)]
    end

    def int64(value, allow_nat: false)
      integer = Integer(value)
      raise OverflowError, "numpy int64 overflow" if integer < NAT || integer > INT64_MAX
      raise OverflowError, "numpy int64 overflow" if !allow_nat && integer == NAT

      integer
    end

    def checked_add(lhs, rhs)
      int64(Integer(lhs) + Integer(rhs))
    end

    def checked_sub(lhs, rhs)
      int64(Integer(lhs) - Integer(rhs))
    end

    def checked_mul(lhs, rhs)
      int64(Integer(lhs) * Integer(rhs))
    end

    def descriptor(unit, step = 1)
      return "generic" if unit.nil?

      step == 1 ? unit : "#{step}#{unit}"
    end

    UNIT_CONSTANT_NAME_BY_UNIT = {
      YEARS => "YEARS",
      MONTHS => "MONTHS",
      WEEKS => "WEEKS",
      DAYS => "DAYS",
      HOURS => "HOURS",
      MINUTES => "MINUTES",
      SECONDS => "SECONDS",
      MILLISECONDS => "MILLISECONDS",
      MICROSECONDS => "MICROSECONDS",
      NANOSECONDS => "NANOSECONDS",
      PICOSECONDS => "PICOSECONDS",
      FEMTOSECONDS => "FEMTOSECONDS",
      ATTOSECONDS => "ATTOSECONDS"
    }.freeze

    def unit_constant_literal(unit)
      return "PythonCall::NumpyDates::UNBOUND_UNITS" if unit.nil?

      "PythonCall::NumpyDates::#{UNIT_CONSTANT_NAME_BY_UNIT.fetch(unit)}"
    end

    def unitparam_literal(unit, step)
      return "nil" if unit.nil?

      if step == 1
        unit_constant_literal(unit)
      else
        "(#{unit_constant_literal(unit)}, #{step})"
      end
    end

    def inline_type_label(base_name, unit, step)
      if step == 1
        "#{base_name}[#{unit_constant_literal(unit)}]"
      else
        "#{base_name}[#{unit_constant_literal(unit)}, #{step}]"
      end
    end

    def inspect_value_literal(display, raw_value, nat: false)
      return display.inspect if nat || display != raw_value.to_s

      display
    end

    def unit(value)
      normalized_unit, = unitpair(value)
      normalized_unit
    end

    def unit_symbol(value)
      normalized_unit = unit(value)
      normalized_unit.nil? ? nil : normalized_unit.to_sym
    end

    def value(value)
      return value.value if value.respond_to?(:value)

      raise TypeError, "expected a NumpyDates value-like object"
    end

    def unitpair(unit, step = 1)
      return [unit.unit, 1] if unit.is_a?(Class) && unit < Period && step == 1
      return unit.unitpair if unit.is_a?(Period) && step == 1
      return [unit.unit, unit.step] if unit.respond_to?(:unit) && unit.respond_to?(:step) && step == 1
      if unit.is_a?(Class) && unit.respond_to?(:inline_pair) && step == 1
        pair = unit.inline_pair
        return pair unless pair.nil?
      end

      normalize_pair(unit, step)
    end

    def unitparam(unit, step = 1)
      normalized_unit, normalized_step = unitpair(unit, step)
      normalized_step == 1 ? normalized_unit : [normalized_unit, normalized_step]
    end

    def type_unitpair(type_or_value)
      unitpair(type_or_value)
    end

    def defaultunit(value)
      return [value.unit, value.step] if value.respond_to?(:unit) && value.respond_to?(:step)
      return [value.unit, 1] if value.is_a?(Period)
      if value.is_a?(Class) && value.respond_to?(:inline_pair)
        pair = value.inline_pair
        return pair unless pair.nil?
      end
      return value.unit if value.is_a?(Class) && value < Period
      return DAYS if value == Date || (value.is_a?(Date) && !value.is_a?(DateTime))
      return MILLISECONDS if value == DateTime || value.is_a?(DateTime)
      return MICROSECONDS if defined?(PythonCall::TimeDelta) && (value == PythonCall::TimeDelta || value.is_a?(PythonCall::TimeDelta))

      DEFAULT_DATETIME_UNIT
    end

    def period_class_for(unit)
      normalized_unit, = unitpair(unit)
      PERIOD_CLASS_BY_UNIT[normalized_unit]
    rescue ArgumentError
      nil
    end

    def period_classes
      PERIOD_CLASSES
    end

    def dates_period_class_for(unit)
      normalized_unit, = unitpair(unit)
      DATES_PERIOD_CLASS_BY_UNIT[normalized_unit]
    rescue ArgumentError
      nil
    end

    def dates_period_classes
      DATES_PERIOD_CLASSES
    end

    def normalize_pair(unit, step = 1)
      if unit.is_a?(Array)
        raise ArgumentError, "numpy unit pair must have exactly two elements" unless unit.length == 2

        unit, step = unit
      end

      step = int64(step)
      raise ArgumentError, "numpy unit step must be positive" unless step.positive?

      [normalize_unit(unit), step]
    end

    def nat?(value)
      return value.nat? if value.respond_to?(:nat?)

      Integer(value) == NAT
    rescue ArgumentError, TypeError
      false
    end
    alias nan? nat?
    alias isnan nan?
    module_function :nat?, :nan?, :isnan

    def nat_string?(value)
      NAT_STRINGS.include?(value)
    end

    def default_datetime_pair(value)
      unit = defaultunit(value)
      unit.is_a?(Array) ? unit : unitpair(unit)
    end

    def default_timedelta_pair(value)
      unit = defaultunit(value)
      unit.is_a?(Array) ? unit : unitpair(unit)
    end

    def unitscale(from_unit, to_unit)
      u0 = normalize_unit(from_unit)
      u1 = normalize_unit(to_unit)
      raise RangeError, "cannot convert generic numpy time unit" if u0.nil? || u1.nil?
      return [1, 1] if u0 == u1

      if u0 == "Y"
        return [12, 1] if u1 == "M"
        raise RangeError, "cannot convert numpy time unit #{u0.inspect} to #{u1.inspect}"
      end

      if u0 == "M"
        return [1, 12] if u1 == "Y"
        raise RangeError, "cannot convert numpy time unit #{u0.inspect} to #{u1.inspect}"
      end

      if u1 == "Y" || u1 == "M"
        raise RangeError, "cannot convert numpy time unit #{u0.inspect} to #{u1.inspect}"
      end

      multiplier = FIXED_ATTOSECOND_MULTIPLIERS.fetch(u0)
      divisor = FIXED_ATTOSECOND_MULTIPLIERS.fetch(u1)
      factor = multiplier.gcd(divisor)

      [multiplier / factor, divisor / factor]
    end

    def rescale(value, from_unit, from_step_or_to_unit, to_unit = UNSPECIFIED, to_step = 1)
      value = int64(value)
      return [value, 0] if value.zero?

      if to_unit.equal?(UNSPECIFIED)
        from_unit, from_step = unitpair(from_unit)
        to_unit, to_step = unitpair(from_step_or_to_unit)
      else
        from_unit, from_step = normalize_pair(from_unit, from_step_or_to_unit)
        to_unit, to_step = normalize_pair(to_unit, to_step)
      end

      multiplier, divisor = unitscale(from_unit, to_unit)
      raw = checked_mul(checked_mul(value, from_step), multiplier)
      raw.divmod(checked_mul(to_step, divisor))
    end

    def months_from_epoch(value, unit, step)
      amount = checked_mul(value, step)
      case unit
      when "Y"
        checked_mul(amount, 12)
      when "M"
        amount
      else
        raise RangeError, "numpy datetime64 unit #{unit.inspect} is not month-based"
      end
    end

    def day_offset(value, unit, step)
      scale = FIXED_DAY_RATIONALS.fetch(unit) do
        raise RangeError, "numpy datetime64 unit #{unit.inspect} is not a fixed-size day fraction"
      end
      checked_mul(value, step) * scale
    end

    def microseconds(value, unit, step)
      scale = FIXED_MICROSECOND_RATIONALS.fetch(unit) do
        raise RangeError, "numpy timedelta64 unit #{unit.inspect} is not representable as TimeDelta"
      end
      amount = checked_mul(value, step) * scale
      raise InexactError, "numpy timedelta64 #{descriptor(unit, step).inspect} is not exact in microseconds" unless amount.denominator == 1

      int64(amount.numerator)
    end

    def parse_datetime_string(value, format = nil)
      return NAT if nat_string?(value)

      if format.nil?
        DateTime.parse(value)
      else
        DateTime.strptime(value, format.to_s)
      end
    rescue ArgumentError => e
      raise ArgumentError, "cannot parse #{value.inspect} as numpy datetime64: #{e.message}"
    end

    def encode_datetime_value(value, unit, step = 1)
      return NAT if value.nil? || value == PythonCall::MISSING
      return NAT if value.respond_to?(:nat?) && value.nat?

      DateTime64.new(value, unit, step).value
    end

    def encode_timedelta_value(value, unit, step = 1)
      return NAT if value.nil? || value == PythonCall::MISSING
      return NAT if value.respond_to?(:nat?) && value.nat?

      TimeDelta64.new(value, unit, step).value
    end

    def datetime_value(value, unit, step, format: nil)
      return NAT if nat_string?(value)

      case value
      when Integer
        int64(value, allow_nat: true)
      when DateTime64
        return value.value if value.unit == unit && value.step == step
        return NAT if value.nat?
        return int64(value.value, allow_nat: true) if value.unit.nil?

        rescale(value.value, value.unit, value.step, unit, step).first
      else
        value = parse_datetime_string(value, format) if value.is_a?(String)
        datetime = value.is_a?(Date) && !value.is_a?(DateTime) ? value.to_datetime : (value.respond_to?(:to_datetime) ? value.to_datetime : nil)
        raise TypeError, "cannot encode #{value.inspect} as numpy datetime64" unless datetime.is_a?(DateTime)

        case unit
        when "Y"
          int64(checked_sub(datetime.year, 1970).div(step))
        when "M"
          year_offset = checked_sub(datetime.year, 1970)
          month_offset = checked_add(checked_mul(year_offset, 12), checked_sub(datetime.month, 1))
          int64(month_offset.div(step))
        else
          scale = FIXED_DAY_RATIONALS.fetch(unit) * step
          int64(((datetime - EPOCH) / scale).floor)
        end
      end
    end

    def timedelta_value(value, unit, step)
      return NAT if nat_string?(value)

      case value
      when Integer
        int64(value, allow_nat: true)
      when Period
        return int64(value.value, allow_nat: true) if value.unit == unit && step == 1

        raw, remainder = rescale(value.value, value.unit, 1, unit, step)
        raise InexactError, "numpy timedelta64 #{descriptor(unit, step).inspect} is not exact for #{value.inspect}" unless remainder.zero?

        raw
      when TimeDelta64
        return value.value if value.unit == unit && value.step == step
        return NAT if value.nat?
        return int64(value.value, allow_nat: true) if value.unit.nil?

        raw, remainder = rescale(value.value, value.unit, value.step, unit, step)
        raise InexactError, "numpy timedelta64 #{descriptor(unit, step).inspect} is not exact for #{value.inspect}" unless remainder.zero?

        raw
      when PythonCall::TimeDelta
        scale = FIXED_MICROSECOND_RATIONALS.fetch(unit) do
          raise RangeError, "numpy timedelta64 unit #{unit.inspect} is not representable as TimeDelta"
        end * step
        raw = Rational(value.total_microseconds, 1) / scale
        raise InexactError, "numpy timedelta64 #{descriptor(unit, step).inspect} is not exact for #{value.inspect}" unless raw.denominator == 1

        int64(raw.numerator, allow_nat: true)
      else
        raise TypeError, "cannot encode #{value.inspect} as numpy timedelta64"
      end
    end

    def datetime_display_value(value, unit, step)
      return "NaT" if nat?(value)
      return value.to_s if unit.nil?

      if unit == "Y" || unit == "M" || unit == "W" || unit == "D"
        date = DateTime64.new(value, unit, step).to_date
        return date.to_s if DateTime64.new(date, unit, step).value == value
      else
        datetime = DateTime64.new(value, unit, step).to_datetime
        return datetime.to_s if DateTime64.new(datetime, unit, step).value == value
      end
      value.to_s
    rescue RangeError, ArgumentError
      value.to_s
    end

    class Period
      include Comparable

      attr_reader :value

      class << self
        attr_reader :unit

        def unitpair
          [unit, 1]
        end
      end

      def initialize(value)
        @value = Integer(value)
      end

      def <=>(other)
        return nil unless other.is_a?(self.class)

        value <=> other.value
      end

      def unit
        self.class.unit
      end

      def unitpair
        [unit, 1]
      end

      def to_i
        value
      end

      def inspect
        "#{self.class}(#{value})"
      end
      alias to_s inspect

      def eql?(other)
        other.is_a?(self.class) && value == other.value
      end
      alias == eql?

      def hash
        [self.class, value].hash
      end
    end

    module DatesPeriod
    end

    {
      Year: YEARS,
      Month: MONTHS,
      Week: WEEKS,
      Day: DAYS,
      Hour: HOURS,
      Minute: MINUTES,
      Second: SECONDS,
      Millisecond: MILLISECONDS,
      Microsecond: MICROSECONDS,
      Nanosecond: NANOSECONDS,
      Picosecond: PICOSECONDS,
      Femtosecond: FEMTOSECONDS,
      Attosecond: ATTOSECONDS
    }.each do |name, unit|
      klass = Class.new(Period)
      klass.instance_variable_set(:@unit, unit)
      klass.include(DatesPeriod) if [YEARS, MONTHS, WEEKS, DAYS, HOURS, MINUTES, SECONDS, MILLISECONDS, MICROSECONDS, NANOSECONDS].include?(unit)
      const_set(name, klass)
    end

    PERIOD_CLASS_BY_UNIT = {
      YEARS => Year,
      MONTHS => Month,
      WEEKS => Week,
      DAYS => Day,
      HOURS => Hour,
      MINUTES => Minute,
      SECONDS => Second,
      MILLISECONDS => Millisecond,
      MICROSECONDS => Microsecond,
      NANOSECONDS => Nanosecond,
      PICOSECONDS => Picosecond,
      FEMTOSECONDS => Femtosecond,
      ATTOSECONDS => Attosecond
    }.freeze
    DATES_PERIOD_CLASS_BY_UNIT = {
      YEARS => Year,
      MONTHS => Month,
      WEEKS => Week,
      DAYS => Day,
      HOURS => Hour,
      MINUTES => Minute,
      SECONDS => Second,
      MILLISECONDS => Millisecond,
      MICROSECONDS => Microsecond,
      NANOSECONDS => Nanosecond
    }.freeze
    PERIOD_CLASSES = PERIOD_CLASS_BY_UNIT.values.freeze
    DATES_PERIOD_CLASSES = DATES_PERIOD_CLASS_BY_UNIT.values.freeze
    PERIOD_METHOD_BY_UNIT = {
      YEARS => :to_year,
      MONTHS => :to_month,
      WEEKS => :to_week,
      DAYS => :to_day,
      HOURS => :to_hour,
      MINUTES => :to_minute,
      SECONDS => :to_second,
      MILLISECONDS => :to_millisecond,
      MICROSECONDS => :to_microsecond,
      NANOSECONDS => :to_nanosecond,
      PICOSECONDS => :to_picosecond,
      FEMTOSECONDS => :to_femtosecond,
      ATTOSECONDS => :to_attosecond
    }.freeze

    module DatesInstant
    end

    Date.include(DatesInstant) unless Date < DatesInstant
    DateTime.include(DatesInstant) unless DateTime < DatesInstant

    INSTANT_CLASSES = [Date, DateTime].freeze

    def instant_classes
      INSTANT_CLASSES
    end

    def instant_class_for(unit)
      normalized_unit, = unitpair(unit)
      return nil if normalized_unit.nil?
      return Date if [YEARS, MONTHS, WEEKS, DAYS].include?(normalized_unit)

      DateTime
    rescue ArgumentError
      nil
    end

    class DateTime64
      attr_reader :value, :unit, :step

      def initialize(value, unit = UNSPECIFIED, step = 1, format: nil)
        @unit, @step =
          if unit.equal?(UNSPECIFIED)
            NumpyDates.default_datetime_pair(value)
          else
            NumpyDates.normalize_pair(unit, step)
          end
        raise ArgumentError, "numpy datetime64 integer values require an explicit unit" if value.is_a?(Integer) && unit.equal?(UNSPECIFIED)

        @value = NumpyDates.datetime_value(value, @unit, @step, format: format)
      end

      def nat?
        NumpyDates.nat?(value)
      end
      alias nan? nat?

      def to_i
        value
      end

      def to_unit(unit, step = 1)
        unit, step = NumpyDates.normalize_pair(unit, step)
        return self if unit == @unit && step == @step
        return self.class.new(NumpyDates::NAT, unit, step) if nat?

        self.class.new(self, unit, step)
      end

      def to_datetime
        raise RangeError, "Cannot convert NaT to DateTime" if nat?
        raise RangeError, "Cannot convert generic numpy datetime64 to DateTime" if unit.nil?

        return NumpyDates::EPOCH >> NumpyDates.months_from_epoch(value, unit, step) if unit == "Y" || unit == "M"

        milliseconds, = NumpyDates.rescale(value, unit, step, NumpyDates::MILLISECONDS, 1)
        NumpyDates::EPOCH + Rational(milliseconds, 86_400_000)
      end

      def to_date
        to_datetime.to_date
      end

      def to_instant(target = NumpyDates::DatesInstant)
        return to_date if target == Date
        return to_datetime if target == DateTime

        unless target.nil? || target == NumpyDates::DatesInstant
          raise TypeError, "expected Date, DateTime, or NumpyDates::DatesInstant"
        end

        target_class = NumpyDates.instant_class_for([unit, step])
        raise RangeError, "Cannot convert generic numpy datetime64 to DatesInstant" if target_class.nil?

        target_class == Date ? to_date : to_datetime
      end

      def to_s
        NumpyDates.datetime_display_value(value, unit, step)
      end

      def inspect
        body = NumpyDates.inspect_value_literal(to_s, value, nat: nat?)
        "PythonCall::NumpyDates::DateTime64(#{body}, #{NumpyDates.unitparam_literal(unit, step)})"
      end

      def ==(other)
        other.respond_to?(:value) &&
          other.respond_to?(:unit) &&
          other.respond_to?(:step) &&
          value == other.value &&
          unit == other.unit &&
          step == other.step
      end
      alias eql? ==

      def hash
        [value, unit, step].hash
      end
    end

    class TimeDelta64
      attr_reader :value, :unit, :step

      def initialize(value, unit = UNSPECIFIED, step = 1)
        @unit, @step =
          if unit.equal?(UNSPECIFIED)
            NumpyDates.default_timedelta_pair(value)
          else
            NumpyDates.normalize_pair(unit, step)
          end
        raise ArgumentError, "numpy timedelta64 integer values require an explicit unit" if value.is_a?(Integer) && unit.equal?(UNSPECIFIED)

        @value = NumpyDates.timedelta_value(value, @unit, @step)
      end

      def nat?
        NumpyDates.nat?(value)
      end
      alias nan? nat?

      def to_i
        value
      end

      def to_unit(unit, step = 1)
        unit, step = NumpyDates.normalize_pair(unit, step)
        return self if unit == @unit && step == @step
        return self.class.new(NumpyDates::NAT, unit, step) if nat?

        self.class.new(self, unit, step)
      end

      def to_time_delta
        raise RangeError, "Cannot convert NaT to TimeDelta" if nat?
        raise RangeError, "Cannot convert generic numpy timedelta64 to TimeDelta" if unit.nil?

        PythonCall::TimeDelta.new(NumpyDates.microseconds(value, unit, step))
      end

      def to_period(period_class = nil)
        raise RangeError, "Cannot convert NaT to Period" if nat?
        raise RangeError, "Cannot convert generic numpy timedelta64 to Period" if unit.nil?

        target_class =
          if period_class.nil? || period_class == NumpyDates::Period
            NumpyDates.period_class_for(unit)
          elsif period_class == NumpyDates::DatesPeriod
            NumpyDates.dates_period_class_for(unit)
          elsif period_class.is_a?(Class) && period_class < NumpyDates::Period
            period_class
          else
            raise TypeError, "expected NumpyDates::Period, NumpyDates::DatesPeriod, or a NumpyDates::Period class"
          end
        raise RangeError, "Cannot convert numpy timedelta64 #{NumpyDates.descriptor(unit, step).inspect} to Period" if target_class.nil?

        raw, remainder = NumpyDates.rescale(value, unit, step, target_class.unit, 1)
        raise InexactError, "numpy timedelta64 #{NumpyDates.descriptor(unit, step).inspect} is not exact for #{target_class}" unless remainder.zero?

        target_class.new(raw)
      end

      NumpyDates::PERIOD_METHOD_BY_UNIT.each_value do |method_name|
        define_method(method_name) do
          suffix = method_name.to_s.delete_prefix("to_")
          target_class = NumpyDates.const_get(suffix[0].upcase + suffix[1..])
          to_period(target_class)
        end
      end

      def to_s
        nat? ? "NaT" : value.to_s
      end

      def inspect
        body = NumpyDates.inspect_value_literal(to_s, value, nat: nat?)
        "PythonCall::NumpyDates::TimeDelta64(#{body}, #{NumpyDates.unitparam_literal(unit, step)})"
      end

      def ==(other)
        other.respond_to?(:value) &&
          other.respond_to?(:unit) &&
          other.respond_to?(:step) &&
          value == other.value &&
          unit == other.unit &&
          step == other.step
      end
      alias eql? ==

      def hash
        [value, unit, step].hash
      end
    end

    class InlineDateTime64 < DateTime64
      class << self
        def inline_pair
          return [@inline_unit, @inline_step] if instance_variable_defined?(:@inline_unit)

          nil
        end

        def for(unit, step = 1)
          normalized_unit, normalized_step = NumpyDates.normalize_pair(unit, step)
          @inline_types ||= {}
          @inline_types[[normalized_unit, normalized_step]] ||= begin
            label = NumpyDates.inline_type_label(name, normalized_unit, normalized_step)
            Class.new(self).tap do |klass|
              klass.instance_variable_set(:@inline_unit, normalized_unit)
              klass.instance_variable_set(:@inline_step, normalized_step)
              klass.define_singleton_method(:name) { label }
              klass.define_singleton_method(:inspect) { label }
              klass.define_singleton_method(:to_s) { label }
            end
          end
        end
        alias [] for

        def new(value, unit = UNSPECIFIED, step = 1, format: nil)
          if self == InlineDateTime64
            if unit.equal?(UNSPECIFIED) && value.is_a?(Integer)
              raise ArgumentError, "inline datetime64 integer values require an explicit unit"
            end

            target_unit, target_step =
              if unit.equal?(UNSPECIFIED)
                NumpyDates.default_datetime_pair(value)
              else
                NumpyDates.normalize_pair(unit, step)
              end
            return self[target_unit, target_step].new(value, format: format)
          end

          super
        end
      end

      def initialize(value, unit = UNSPECIFIED, step = 1, format: nil)
        inline_pair = self.class.inline_pair
        raise TypeError, "InlineDateTime64 must be instantiated via a unit-specialized type" if inline_pair.nil?

        inline_unit, inline_step = inline_pair

        unless unit.equal?(UNSPECIFIED)
          requested_unit, requested_step = NumpyDates.normalize_pair(unit, step)
          if requested_unit != inline_unit || requested_step != inline_step
            raise ArgumentError, "inline datetime64 unit #{NumpyDates.descriptor(requested_unit, requested_step).inspect} does not match #{self.class}"
          end
        end

        super(value, inline_unit, inline_step, format: format)
      end

      def inspect
        "#{self.class}(#{NumpyDates.inspect_value_literal(to_s, value, nat: nat?)})"
      end
    end

    class InlineTimeDelta64 < TimeDelta64
      class << self
        def inline_pair
          return [@inline_unit, @inline_step] if instance_variable_defined?(:@inline_unit)

          nil
        end

        def for(unit, step = 1)
          normalized_unit, normalized_step = NumpyDates.normalize_pair(unit, step)
          @inline_types ||= {}
          @inline_types[[normalized_unit, normalized_step]] ||= begin
            label = NumpyDates.inline_type_label(name, normalized_unit, normalized_step)
            Class.new(self).tap do |klass|
              klass.instance_variable_set(:@inline_unit, normalized_unit)
              klass.instance_variable_set(:@inline_step, normalized_step)
              klass.define_singleton_method(:name) { label }
              klass.define_singleton_method(:inspect) { label }
              klass.define_singleton_method(:to_s) { label }
            end
          end
        end
        alias [] for

        def new(value, unit = UNSPECIFIED, step = 1)
          if self == InlineTimeDelta64
            if unit.equal?(UNSPECIFIED) && value.is_a?(Integer)
              raise ArgumentError, "inline timedelta64 integer values require an explicit unit"
            end

            target_unit, target_step =
              if unit.equal?(UNSPECIFIED)
                NumpyDates.default_timedelta_pair(value)
              else
                NumpyDates.normalize_pair(unit, step)
              end
            return self[target_unit, target_step].new(value)
          end

          super
        end
      end

      def initialize(value, unit = UNSPECIFIED, step = 1)
        inline_pair = self.class.inline_pair
        raise TypeError, "InlineTimeDelta64 must be instantiated via a unit-specialized type" if inline_pair.nil?

        inline_unit, inline_step = inline_pair

        unless unit.equal?(UNSPECIFIED)
          requested_unit, requested_step = NumpyDates.normalize_pair(unit, step)
          if requested_unit != inline_unit || requested_step != inline_step
            raise ArgumentError, "inline timedelta64 unit #{NumpyDates.descriptor(requested_unit, requested_step).inspect} does not match #{self.class}"
          end
        end

        super(value, inline_unit, inline_step)
      end

      def inspect
        "#{self.class}(#{NumpyDates.inspect_value_literal(to_s, value, nat: nat?)})"
      end
    end
  end
end
