# frozen_string_literal: true

require "monitor"

module PythonCall
  module GIL
    extend self

    def with_gil
      return yield unless C::Context.instance.initialized?

      lock.synchronize do
        state = C::API.call(:PyGILState_Ensure)
        begin
          yield
        ensure
          C::API.call(:PyGILState_Release, state)
        end
      end
    end

    alias synchronize with_gil

    def without_gil
      unless C::Context.instance.initialized? &&
             C::API.available?(:PyEval_SaveThread) &&
             C::API.available?(:PyEval_RestoreThread)
        return yield
      end

      state = C::API.call(:PyEval_SaveThread)
      begin
        yield
      ensure
        C::API.call(:PyEval_RestoreThread, state)
      end
    end

    private

    def lock
      @lock ||= Monitor.new
    end
  end
end
