# frozen_string_literal: true

require "singleton"

module PythonCall
  class Missing
    include Singleton

    def inspect
      "missing"
    end
    alias to_s inspect

    def dup
      self
    end

    def clone(freeze: nil)
      self
    end
  end

  MISSING = Missing.instance
end
