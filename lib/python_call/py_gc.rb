# frozen_string_literal: true

module PythonCall
  module PyGC
    extend self

    def defer_dec_ref(ptr)
      ref = ptr.to_i
      return if ref.zero?
      return unless C::Context.instance.initialized?

      pending_mutex.synchronize do
        pending << ref
      end
      nil
    rescue StandardError
      # Finalizers must never raise.
      nil
    end

    def drain!
      return 0 unless C::Context.instance.initialized?

      refs = pending_mutex.synchronize do
        list = pending.dup
        pending.clear
        list
      end
      return 0 if refs.empty?

      GIL.with_gil do
        refs.each do |ref|
          C::API.call(:Py_DecRef, ref)
        end
      end

      refs.length
    rescue StandardError
      0
    end

    def pending_count
      pending_mutex.synchronize { pending.length }
    end

    private

    def pending
      @pending ||= []
    end

    def pending_mutex
      @pending_mutex ||= Mutex.new
    end
  end
end
