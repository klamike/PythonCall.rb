# frozen_string_literal: true

module PythonCall
  class UndefRefError < StandardError
    def initialize(message = "undefined reference")
      super
    end
  end

  class PyObjectArray
    include Enumerable

    UNDEFINED = Object.new.freeze

    attr_reader :shape

    def initialize(source = nil, *dims)
      if source == :undef
        @shape = normalize_shape(dims)
        @data = build_undefined_storage(@shape)
      else
        raise ArgumentError, "unexpected dimensions for PyObjectArray source" unless dims.empty?

        @data = normalize_nested(source)
        @shape = infer_shape(@data)
      end
    end

    def ndim
      @shape.length
    end

    def length
      @shape.empty? ? 0 : @shape.reduce(1, :*)
    end
    alias size shape

    def empty?
      length.zero?
    end

    def isassigned?(*indices)
      access(@data, normalize_indices(indices), allow_undefined: true) != UNDEFINED
    rescue ArgumentError, IndexError
      false
    end
    alias isassigned isassigned?

    def [](*indices)
      access(@data, normalize_indices(indices))
    end

    def []=(*indices_and_value)
      raise ArgumentError, "wrong number of arguments" if indices_and_value.length < 2

      value = normalize_value(indices_and_value.pop)
      indices = normalize_indices(indices_and_value)
      parent = indices[0...-1].reduce(@data) { |memo, index| memo.fetch(index) }
      parent[indices[-1]] = value
    end

    def each
      return enum_for(:each) unless block_given?

      each_leaf(@data) { |value| yield value }
      self
    end

    def to_a
      deep_dup(@data)
    end

    def inspect
      "PyObjectArray(shape=#{@shape.inspect})"
    end

    private

    def normalize_shape(dims)
      shape = dims.flatten.map { |dim| Integer(dim) }
      raise ArgumentError, "PyObjectArray dimensions must be non-empty" if shape.empty?
      raise ArgumentError, "PyObjectArray dimensions must be non-negative" if shape.any?(&:negative?)

      shape
    end

    def build_undefined_storage(shape)
      size = shape.first
      return Array.new(size, UNDEFINED) if shape.length == 1

      Array.new(size) { build_undefined_storage(shape[1..]) }
    end

    def normalize_nested(value)
      if value.is_a?(Array)
        value.map { |item| normalize_nested(item) }
      else
        normalize_value(value)
      end
    end

    def normalize_value(value)
      value.is_a?(Core::Py) ? value : PythonCall.py(value)
    end

    def infer_shape(value)
      return [] unless value.is_a?(Array)
      return [0] if value.empty?

      child_shapes = value.map { |item| infer_shape(item) }
      unless child_shapes.uniq.length == 1
        raise ArgumentError, "PyObjectArray source must be rectangular"
      end

      [value.length] + child_shapes.first
    end

    def normalize_indices(indices)
      raise ArgumentError, "wrong number of indices" if indices.empty?
      raise ArgumentError, "wrong number of indices" unless indices.length == ndim

      indices.map { |index| Integer(index) }
    end

    def access(value, indices, allow_undefined: false)
      index, *rest = indices
      item = value.fetch(index)
      if rest.empty?
        return item if item != UNDEFINED || allow_undefined

        raise UndefRefError
      end

      access(item, rest, allow_undefined: allow_undefined)
    end

    def each_leaf(value, &block)
      if value.is_a?(Array)
        value.each { |item| each_leaf(item, &block) }
      else
        raise UndefRefError if value == UNDEFINED

        block.call(value)
      end
    end

    def deep_dup(value)
      if value.is_a?(Array)
        value.map { |item| deep_dup(item) }
      else
        raise UndefRefError if value == UNDEFINED

        value
      end
    end
  end

  class PyObjectVector < PyObjectArray
    def initialize(source = nil, *dims)
      super
      raise ArgumentError, "PyObjectVector must be one-dimensional" unless ndim == 1
    end

    def delete_at!(index)
      @data.fetch(Integer(index))
      @data.delete_at(Integer(index))
      @shape = [@data.length]
      self
    end
    alias deleteat! delete_at!
  end

  class PyObjectMatrix < PyObjectArray
    def initialize(source = nil, *dims)
      super
      raise ArgumentError, "PyObjectMatrix must be two-dimensional" unless ndim == 2
    end
  end
end
