# frozen_string_literal: true

module PythonCall
  module Core
    class Py
      attr_reader :ptr

      def initialize(ptr)
        @ptr = ptr.to_i
        ObjectSpace.define_finalizer(self, self.class.finalizer(@ptr)) unless null?
      end

      def replace_ptr!(ptr)
        ObjectSpace.undefine_finalizer(self)
        @ptr = ptr.to_i
        ObjectSpace.define_finalizer(self, self.class.finalizer(@ptr)) unless null?
        self
      end

      def self.finalizer(ptr)
        proc do
          next if ptr.to_i.zero?

          begin
            # PythonCall.jl tracks finalization state via a dedicated flag set by Py_AtExit.
            # We do not yet hook Py_AtExit from Ruby, so we guard on runtime initialization.
            # Unlike direct decref in finalizer context, we enqueue and drain under GIL.
            next unless PythonCall::C::Context.instance.initialized?

            PythonCall::PyGC.defer_dec_ref(ptr)
          rescue StandardError
            # Finalizers must never raise.
          end
        end
      end

      def null?
        @ptr.zero?
      end

      def call(*args, **kwargs)
        if kwargs.empty?
          Core.pycall(self, *args)
        else
          Core.pycall(self, *args, PythonCall.kwargs(**kwargs))
        end
      end

      def [](*keys)
        key = keys.length == 1 ? keys.first : PythonCall.pytuple(*keys)
        Core.pygetitem(self, key)
      end

      def []=(*parts)
        value = parts.pop
        key = parts.length == 1 ? parts.first : PythonCall.pytuple(*parts)
        Core.pysetitem(self, key, value)
      end

      def +@
        PythonCall.pypos(self)
      end

      def -@
        PythonCall.pyneg(self)
      end

      def ~
        PythonCall.pyinv(self)
      end

      def abs
        PythonCall.pyabs(self)
      end

      def +(other)
        PythonCall.pyadd(self, other)
      end

      def -(other)
        PythonCall.pysub(self, other)
      end

      def *(other)
        PythonCall.pymul(self, other)
      end

      def /(other)
        PythonCall.pytruediv(self, other)
      end

      def %(other)
        PythonCall.pymod(self, other)
      end

      def **(other)
        PythonCall.pypow(self, other)
      end

      def <<(other)
        PythonCall.pylshift(self, other)
      end

      def >>(other)
        PythonCall.pyrshift(self, other)
      end

      def &(other)
        PythonCall.pyand(self, other)
      end

      def ^(other)
        PythonCall.pyxor(self, other)
      end

      def |(other)
        PythonCall.pyor(self, other)
      end

      def each
        return enum_for(:each) unless block_given?

        iterator = PythonCall.pyiter(self)
        begin
          loop do
            value = PythonCall.unsafe_pynext(iterator)
            if PythonCall.pyisnull(value)
              PythonCall.pydel!(value)
              break
            end

            yield value
          end
        ensure
          PythonCall.pydel!(iterator)
        end

        self
      end

      def size
        PythonCall.pylen(self)
      end
      alias length size

      def empty?
        size.zero?
      end

      def include?(item)
        PythonCall.pycontains(self, item)
      end

      def pyattr(name, default = PythonCall::UNDEFINED)
        return Core.pygetattr(self, name) if default.equal?(PythonCall::UNDEFINED)

        Core.pygetattr_default(self, name, default)
      end

      # Ruby may probe the last positional argument with `to_hash` when dispatching
      # methods that accept keyword arguments. Returning `nil` opts out of hash
      # coercion and avoids accidental Python attribute lookups for `to_hash`.
      def to_hash
        nil
      end

      # Ruby's Object#extend collides with Python container methods like list.extend.
      # On Py wrappers, prefer the Python attribute and leave Ruby mixins unsupported.
      def extend(*args, **kwargs)
        attr = pyattr("extend")
        return attr if args.empty? && kwargs.empty?

        if kwargs.empty?
          Core.pycall(attr, *args)
        else
          Core.pycall(attr, *args, PythonCall.kwargs(**kwargs))
        end
      end

      def method_missing(name, *args, **kwargs)
        str = name.to_s

        if str.end_with?("=")
          attr_name = str[0...-1]
          return Core.pysetattr(self, attr_name, args.fetch(0))
        end

        attr = Core.pygetattr(self, str)
        if args.empty? && kwargs.empty?
          return attr
        end

        if kwargs.empty?
          Core.pycall(attr, *args)
        else
          Core.pycall(attr, *args, PythonCall.kwargs(**kwargs))
        end
      end

      def respond_to_missing?(name, include_private = false)
        Core.pyhasattr?(self, name.to_s) || include_private
      rescue StandardError
        false
      end

      def to_ruby(type = Object)
        PythonCall::Convert.pyconvert(type, self)
      end

      def to_i
        to_ruby(Integer)
      end

      def to_f
        to_ruby(Float)
      end

      def to_c
        to_ruby(Complex)
      end

      def to_r
        to_ruby(Rational)
      end

      def to_a
        to_ruby(Array)
      end

      def to_h
        to_ruby(Hash)
      end

      def to_char
        to_ruby(PythonCall::Char)
      end

      def isinstance?(types)
        PythonCall.pyisinstance(self, types)
      end

      def issubclass?(types)
        PythonCall.pyissubclass(self, types)
      end

      def inspect
        return "<py NULL>" if null?

        "<py #{Core.py_to_utf8(Core.pyrepr(self))}>"
      rescue StandardError
        "<py 0x#{ptr.to_s(16)}>"
      end

      def to_s
        Core.py_to_utf8(Core.pystr(self))
      end
    end
  end
end
