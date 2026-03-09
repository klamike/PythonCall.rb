# frozen_string_literal: true

module PythonCall
  class NamedTuple
    include Enumerable

    attr_reader :names, :values

    def initialize(names:, values:)
      @names = names.map(&:to_sym).freeze
      @values = values.freeze
      raise ArgumentError, "names and values must have equal length" unless @names.length == @values.length
    end

    def each
      return enum_for(:each) unless block_given?

      names.zip(values).each do |name, value|
        yield name, value
      end
      self
    end

    def [](key)
      case key
      when Integer
        values.fetch(key)
      else
        values.fetch(index_for(key))
      end
    end

    def fetch(key, *default)
      if key.is_a?(Integer)
        return values.fetch(key, *default)
      end

      idx = names.index(key.to_sym)
      if idx.nil?
        return yield key if block_given?
        return default.first unless default.empty?

        raise KeyError, "key not found: #{key.inspect}"
      end

      values[idx]
    end

    def keys
      names.dup
    end

    def to_h
      each_with_object({}) do |(name, value), result|
        result[name] = value
      end
    end

    def ==(other)
      case other
      when NamedTuple
        names == other.names && values == other.values
      when Hash
        to_h == other.transform_keys(&:to_sym)
      else
        false
      end
    end

    def eql?(other)
      other.is_a?(NamedTuple) && names.eql?(other.names) && values.eql?(other.values)
    end

    def hash
      [names, values].hash
    end

    def inspect
      entries = each.map { |name, value| "#{name}=#{value.inspect}" }.join(", ")
      "NamedTuple(#{entries})"
    end

    def respond_to_missing?(name, include_private = false)
      names.include?(name) || super
    end

    def method_missing(name, *args, &block)
      return super unless args.empty? && block.nil? && names.include?(name)

      self[name]
    end

    private

    def index_for(key)
      idx = names.index(key.to_sym)
      return idx unless idx.nil?

      raise KeyError, "key not found: #{key.inspect}"
    end
  end
end
