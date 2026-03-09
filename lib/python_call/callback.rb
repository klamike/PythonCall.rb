# frozen_string_literal: true

require "fiddle/import"

module PythonCall
  module Callback
    extend self

    METH_VARARGS = 0x0001
    METH_KEYWORDS = 0x0002

    module Types
      extend Fiddle::Importer
      dlload Fiddle.dlopen(nil)

      PyMethodDef = struct [
        "char* ml_name",
        "void* ml_meth",
        "int ml_flags",
        "char* ml_doc"
      ]
    end

    def pyfunc(callable, name: nil, doc: nil)
      PythonCall.init

      return callable if callable.is_a?(Core::Py)

      unless callable.respond_to?(:call)
        raise TypeError, "pyfunc expects a Ruby callable or PythonCall::Py"
      end

      @registry ||= {}
      @next_id ||= 0
      @runtime_error ||= Core.pygetattr(Core.builtins, "RuntimeError")

      @next_id += 1
      id = @next_id

      method_name_ptr = Fiddle::Pointer[(name || "ruby_callback_#{id}") + "\0"]
      method_doc_ptr = Fiddle::Pointer[(doc || "") + "\0"]

      # PythonCall.jl routes callbacks through Julia wrapper types and supports richer
      # typed conversion and kwargs paths. Here we support kwargs by registering
      # a METH_VARARGS|METH_KEYWORDS callback and mapping Python kwargs to Ruby kwargs.
      closure = Fiddle::Closure::BlockCaller.new(
        Fiddle::TYPE_VOIDP,
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP]
      ) do |_self_ptr, args_ptr, kwargs_ptr|
        invoke_callback(id, args_ptr.to_i, kwargs_ptr.to_i)
      end

      method_def = Types::PyMethodDef.malloc
      method_def.ml_name = method_name_ptr
      method_def.ml_meth = closure
      method_def.ml_flags = METH_VARARGS | METH_KEYWORDS
      method_def.ml_doc = method_doc_ptr

      self_ptr = C::API.call(:PyLong_FromLongLong, id)
      if self_ptr.to_i.zero?
        Core.send(:raise_python_error, "PyLong_FromLongLong")
      end

      function_ptr = C::API.call(:PyCFunction_NewEx, method_def.to_ptr, self_ptr, 0)
      C::API.call(:Py_DecRef, self_ptr) unless self_ptr.to_i.zero?

      if function_ptr.to_i.zero?
        Core.send(:raise_python_error, "PyCFunction_NewEx")
      end

      @registry[id] = {
        callable: callable,
        closure: closure,
        method_def: method_def,
        method_name_ptr: method_name_ptr,
        method_doc_ptr: method_doc_ptr
      }

      Core::Py.new(function_ptr)
    end

    private

    def invoke_callback(id, args_ptr, kwargs_ptr)
      entry = @registry[id]
      unless entry
        set_python_runtime_error("unknown callback id #{id}")
        return 0
      end

      args = []
      Core.py_tuple_each(args_ptr) do |arg|
        args << arg
      end

      kwargs = {}
      unless kwargs_ptr.zero?
        # `kwargs_ptr` is a borrowed reference from CPython callback ABI.
        # Increment before wrapping so Ruby-side lifetime management is correct.
        C::API.call(:Py_IncRef, kwargs_ptr)
        kwargs_py = Core::Py.new(kwargs_ptr)
        items = Core.pycall(Core.pygetattr(kwargs_py, "items"))
        Core.py_each(items) do |pair|
          key_sym = PythonCall.pyconvert(String, Core.pygetitem(pair, 0)).to_sym
          kwargs[key_sym] = Core.pygetitem(pair, 1)
        end
      end

      result = if kwargs.empty?
                 entry[:callable].call(*args)
               else
                 entry[:callable].call(*args, **kwargs)
               end
      Core.to_python_ptr(result)
    rescue PyException => e
      restore_python_error(e)
      0
    rescue StandardError => e
      set_python_runtime_error("Ruby callback error: #{e.class}: #{e.message}")
      0
    end

    def set_python_runtime_error(message)
      C::API.call(:PyErr_SetString, @runtime_error.ptr, Fiddle::Pointer[message.to_s + "\0"])
    rescue StandardError
      # As a fallback we clear any pending Python error to avoid poisoning the runtime.
      C::API.call(:PyErr_Clear)
    end

    def restore_python_error(exception)
      type_ptr = incref_or_none(exception.t)
      value_ptr = incref_or_none(exception.v)
      traceback_ptr = incref_or_none(exception.b)
      C::API.call(:PyErr_Restore, type_ptr, value_ptr, traceback_ptr)
    rescue StandardError => e
      set_python_runtime_error("Ruby callback error while restoring Python exception: #{e.class}: #{e.message}")
    end

    def incref_or_none(obj)
      ptr = obj&.ptr || C::API.none_ptr
      C::API.call(:Py_IncRef, ptr)
      ptr
    end
  end
end
