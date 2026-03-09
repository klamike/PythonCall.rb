# frozen_string_literal: true

require_relative "core/py"
require "set"

module PythonCall
  class PyException < StandardError
    attr_reader :context

    def initialize(type_object: nil, value_object: nil, traceback: nil, normalized: true, context: nil)
      @_t = type_object
      @_v = value_object
      @_b = traceback
      @_normalized = normalized
      @context = context
      @type_name = nil
      @value_message = nil
      super(build_message)
    end

    def self.from_python_value(value, context: nil)
      if value.nil?
        new(context: context)
      elsif PythonCall.pyisinstance(value, PythonCall.pybuiltins.BaseException)
        type_object = PythonCall.pytype(value)
        traceback = PythonCall.pygetattr(value, "__traceback__", PythonCall.pybuiltins.None)
        new(type_object: type_object, value_object: value, traceback: traceback, context: context)
      else
        raise ArgumentError, "expecting a Python exception"
      end
    end

    def t
      normalize!
      @_t
    end

    def v
      normalize!
      @_v
    end

    def b
      normalize!
      @_b
    end

    def type
      @type_name ||= begin
        normalize!
        compute_type_name(@_t)
      end
    end

    def value
      @value_message ||= begin
        normalize!
        compute_value_message(@_v)
      end
    end

    def traceback
      b
    end

    def type_object
      t
    end

    def value_object
      v
    end

    def ispy?
      true
    end

    def to_py
      v
    end

    def formatted_traceback
      normalize!
      return nil if @_t.nil? || @_v.nil?

      traceback = PythonCall.pyimport("traceback")
      lines = if @_b.nil? || PythonCall.pyis(@_b, PythonCall.pybuiltins.None)
                PythonCall.pycall(traceback.format_exception_only, @_t, @_v)
              else
                PythonCall.pycall(traceback.format_exception, @_t, @_v, @_b)
              end
      PythonCall.pyconvert(Array, lines).join
    rescue StandardError
      nil
    end

    private

    def build_message
      if type && value
        "Python: #{type}: #{value}"
      elsif type
        "Python: #{type}"
      else
        "Python: error"
      end
    end

    def normalize!
      return if @_normalized

      @_t, @_v, @_b = Core.normalize_exception_triplet(@_t, @_v, @_b)
      @_normalized = true
    end

    def compute_type_name(type_object)
      return nil if type_object.nil?

      if PythonCall.pyhasattr(type_object, "__name__")
        PythonCall.pyconvert(String, PythonCall.pygetattr(type_object, "__name__"))
      else
        PythonCall.pyconvert(String, PythonCall.pystr(type_object))
      end
    rescue StandardError
      nil
    end

    def compute_value_message(value_object)
      return nil if value_object.nil?

      PythonCall.pyconvert(String, PythonCall.pystr(value_object))
    rescue StandardError
      nil
    end
  end

  class PythonError < PyException
  end

  module Core
    extend self

    PTR_PACK = Fiddle::SIZEOF_VOIDP == 8 ? "Q" : "L"
    RICH_COMPARE_OPS = {
      lt: 0,
      le: 1,
      eq: 2,
      ne: 3,
      gt: 4,
      ge: 5
    }.freeze

    attr_reader :builtins

    def init!
      C::Context.instance.init!
      @builtins ||= pyimport("builtins")
      @main ||= pyimport("__main__")
      @main_dict ||= pygetattr(@main, "__dict__")
      @attribute_error ||= pygetattr(@builtins, "AttributeError")
      @index_error ||= pygetattr(@builtins, "IndexError")
      @key_error ||= pygetattr(@builtins, "KeyError")
      @overflow_error ||= pygetattr(@builtins, "OverflowError")
      install_runtime_helpers!
      true
    end

    def py(value)
      Py.new(to_python_ptr(value))
    end

    def pynew(ptr = 0)
      Py.new(ptr.to_i)
    end

    def pycopy!(dst, src)
      raise TypeError, "pycopy! destination must be a PythonCall::Py" unless dst.is_a?(Py)
      raise ArgumentError, "pycopy! destination must be NULL" unless dst.null?

      dst.replace_ptr!(to_python_ptr(src))
    end

    def pydel!(obj)
      raise TypeError, "pydel! expects a PythonCall::Py" unless obj.is_a?(Py)

      ptr = obj.ptr
      C::API.call(:Py_DecRef, ptr) unless ptr.to_i.zero?
      obj.replace_ptr!(0)
    end

    def pyimport(name)
      init! unless C::Context.instance.initialized?

      ptr = C::API.call(:PyImport_ImportModule, c_string(name.to_s))
      check_not_null(ptr, "PyImport_ImportModule(#{name})")
      Py.new(ptr)
    end

    def pygetattr(obj, name)
      ptr = C::API.call(:PyObject_GetAttrString, to_pointer(obj), c_string(name.to_s))
      check_not_null(ptr, "PyObject_GetAttrString(#{name})")
      Py.new(ptr)
    end

    def pysetattr(obj, name, value)
      value_ptr = to_python_ptr(value)
      begin
        rc = C::API.call(:PyObject_SetAttrString, to_pointer(obj), c_string(name.to_s), value_ptr)
      ensure
        C::API.call(:Py_DecRef, value_ptr) unless value_ptr.to_i.zero?
      end
      check_status_zero(rc, "PyObject_SetAttrString(#{name})")
      nil
    end

    def pydelattr(obj, name)
      if C::API.available?(:PyObject_DelAttrString)
        rc = C::API.call(:PyObject_DelAttrString, to_pointer(obj), c_string(name.to_s))
        check_status_zero(rc, "PyObject_DelAttrString(#{name})")
      else
        pycall(pygetattr(builtins, "delattr"), obj, name)
      end
      nil
    end

    def pyhasattr?(obj, name)
      ptr = C::API.call(:PyObject_GetAttrString, to_pointer(obj), c_string(name.to_s))
      if ptr.to_i.zero?
        return false if clear_if_error_matches?(@attribute_error)

        raise_python_error("PyObject_GetAttrString(#{name})")
      end

      C::API.call(:Py_DecRef, ptr)
      true
    end

    def pygetattr_default(obj, name, default)
      ptr = C::API.call(:PyObject_GetAttrString, to_pointer(obj), c_string(name.to_s))
      if ptr.to_i.zero?
        return default if clear_if_error_matches?(@attribute_error)

        raise_python_error("PyObject_GetAttrString(#{name})")
      end

      Py.new(ptr)
    end

    def pygetitem(obj, key)
      key_ptr = to_python_ptr(key)
      begin
        ptr = C::API.call(:PyObject_GetItem, to_pointer(obj), key_ptr)
      ensure
        C::API.call(:Py_DecRef, key_ptr) unless key_ptr.to_i.zero?
      end
      check_not_null(ptr, "PyObject_GetItem")
      Py.new(ptr)
    end

    def pygetitem_default(obj, key, default)
      key_ptr = to_python_ptr(key)
      begin
        ptr = C::API.call(:PyObject_GetItem, to_pointer(obj), key_ptr)
      ensure
        C::API.call(:Py_DecRef, key_ptr) unless key_ptr.to_i.zero?
      end

      if ptr.to_i.zero?
        return default if clear_if_error_matches?(@key_error, @index_error)

        raise_python_error("PyObject_GetItem")
      end

      Py.new(ptr)
    end

    def pysetitem(obj, key, value)
      key_ptr = to_python_ptr(key)
      value_ptr = to_python_ptr(value)
      begin
        rc = C::API.call(:PyObject_SetItem, to_pointer(obj), key_ptr, value_ptr)
      ensure
        C::API.call(:Py_DecRef, key_ptr) unless key_ptr.to_i.zero?
        C::API.call(:Py_DecRef, value_ptr) unless value_ptr.to_i.zero?
      end
      check_status_zero(rc, "PyObject_SetItem")
      nil
    end

    def pydelitem(obj, key)
      key_ptr = to_python_ptr(key)
      begin
        rc = C::API.call(:PyObject_DelItem, to_pointer(obj), key_ptr)
      ensure
        C::API.call(:Py_DecRef, key_ptr) unless key_ptr.to_i.zero?
      end
      check_status_zero(rc, "PyObject_DelItem")
      nil
    end

    def pyhasitem?(obj, key)
      key_ptr = to_python_ptr(key)
      begin
        ptr = C::API.call(:PyObject_GetItem, to_pointer(obj), key_ptr)
      ensure
        C::API.call(:Py_DecRef, key_ptr) unless key_ptr.to_i.zero?
      end

      if ptr.to_i.zero?
        return false if clear_if_error_matches?(@key_error, @index_error)

        raise_python_error("PyObject_GetItem")
      end

      C::API.call(:Py_DecRef, ptr)
      true
    end

    def pycall(callable, *args)
      kwargs = extract_kwargs!(args)
      callable_ptr = to_python_ptr(callable)
      args_tuple = build_args_tuple(args)
      kwargs_dict = build_kwargs(kwargs)

      begin
        ptr = C::API.call(:PyObject_Call, callable_ptr, args_tuple, kwargs_dict)
      ensure
        C::API.call(:Py_DecRef, callable_ptr) unless callable_ptr.to_i.zero?
        C::API.call(:Py_DecRef, args_tuple) unless args_tuple.to_i.zero?
        C::API.call(:Py_DecRef, kwargs_dict) unless kwargs_dict.to_i.zero?
      end

      check_not_null(ptr, "PyObject_Call")
      Py.new(ptr)
    end

    def pycallable?(obj)
      with_python_ptr(obj) do |ptr|
        C::API.call(:PyCallable_Check, ptr) != 0
      end
    end

    def pystr(obj)
      with_python_ptr(obj) do |obj_ptr|
        ptr = C::API.call(:PyObject_Str, obj_ptr)
        check_not_null(ptr, "PyObject_Str")
        Py.new(ptr)
      end
    end

    def pystr_intern!(obj)
      py_obj = obj.is_a?(Py) ? obj : py(obj.to_s)
      storage = Fiddle::Pointer.malloc(Fiddle::SIZEOF_VOIDP)
      storage[0, Fiddle::SIZEOF_VOIDP] = [py_obj.ptr].pack(PTR_PACK)
      C::API.call(:PyUnicode_InternInPlace, storage)
      py_obj.replace_ptr!(storage[0, Fiddle::SIZEOF_VOIDP].unpack1(PTR_PACK))
    end

    def pyrepr(obj)
      with_python_ptr(obj) do |obj_ptr|
        ptr = C::API.call(:PyObject_Repr, obj_ptr)
        check_not_null(ptr, "PyObject_Repr")
        Py.new(ptr)
      end
    end

    def pyascii(obj)
      with_python_ptr(obj) do |obj_ptr|
        ptr = C::API.call(:PyObject_ASCII, obj_ptr)
        check_not_null(ptr, "PyObject_ASCII")
        Py.new(ptr)
      end
    end

    def pytruth(obj)
      with_python_ptr(obj) do |obj_ptr|
        value = C::API.call(:PyObject_IsTrue, obj_ptr)
        check_status_non_negative(value, "PyObject_IsTrue")
        value != 0
      end
    end

    def pylen(obj)
      with_python_ptr(obj) do |obj_ptr|
        value = C::API.call(:PyObject_Length, obj_ptr).to_i
        check_status_non_negative(value, "PyObject_Length")
        value
      end
    end

    def pyhash(obj)
      with_python_ptr(obj) do |obj_ptr|
        value = C::API.call(:PyObject_Hash, obj_ptr)
        if value == -1 && C::API.call(:PyErr_Occurred).to_i != 0
          raise_python_error("PyObject_Hash")
        end
        value
      end
    end

    def pycontains?(container, item)
      with_python_ptr(container) do |container_ptr|
        item_ptr = to_python_ptr(item)
        begin
          value = C::API.call(:PySequence_Contains, container_ptr, item_ptr)
        ensure
          C::API.call(:Py_DecRef, item_ptr) unless item_ptr.to_i.zero?
        end
        check_status_non_negative(value, "PySequence_Contains")
        value != 0
      end
    end

    def pydir(obj)
      with_python_ptr(obj) do |obj_ptr|
        ptr = C::API.call(:PyObject_Dir, obj_ptr)
        check_not_null(ptr, "PyObject_Dir")
        Py.new(ptr)
      end
    end

    def pyis(lhs, rhs)
      with_python_ptr(lhs) do |lhs_ptr|
        with_python_ptr(rhs) do |rhs_ptr|
          lhs_ptr.to_i == rhs_ptr.to_i
        end
      end
    end

    def pyisinstance?(obj, types)
      with_python_ptr(obj) do |obj_ptr|
        with_python_ptr(types) do |types_ptr|
          value = C::API.call(:PyObject_IsInstance, obj_ptr, types_ptr)
          check_status_non_negative(value, "PyObject_IsInstance")
          value != 0
        end
      end
    end

    def pyissubclass?(cls, types)
      with_python_ptr(cls) do |cls_ptr|
        with_python_ptr(types) do |types_ptr|
          value = C::API.call(:PyObject_IsSubclass, cls_ptr, types_ptr)
          check_status_non_negative(value, "PyObject_IsSubclass")
          value != 0
        end
      end
    end

    def pyabs(obj)
      apply_unary_api(:PyNumber_Absolute, obj, "PyNumber_Absolute")
    end

    def pyneg(obj)
      apply_unary_api(:PyNumber_Negative, obj, "PyNumber_Negative")
    end

    def pypos(obj)
      apply_unary_api(:PyNumber_Positive, obj, "PyNumber_Positive")
    end

    def pyinv(obj)
      apply_unary_api(:PyNumber_Invert, obj, "PyNumber_Invert")
    end

    def pyindex(obj)
      apply_unary_api(:PyNumber_Index, obj, "PyNumber_Index")
    end

    def pyadd(lhs, rhs)
      apply_binary_api(:PyNumber_Add, lhs, rhs, "PyNumber_Add")
    end

    def pysub(lhs, rhs)
      apply_binary_api(:PyNumber_Subtract, lhs, rhs, "PyNumber_Subtract")
    end

    def pymul(lhs, rhs)
      apply_binary_api(:PyNumber_Multiply, lhs, rhs, "PyNumber_Multiply")
    end

    def pymatmul(lhs, rhs)
      apply_binary_api(:PyNumber_MatrixMultiply, lhs, rhs, "PyNumber_MatrixMultiply")
    end

    def pyfloordiv(lhs, rhs)
      apply_binary_api(:PyNumber_FloorDivide, lhs, rhs, "PyNumber_FloorDivide")
    end

    def pytruediv(lhs, rhs)
      apply_binary_api(:PyNumber_TrueDivide, lhs, rhs, "PyNumber_TrueDivide")
    end

    def pymod(lhs, rhs)
      apply_binary_api(:PyNumber_Remainder, lhs, rhs, "PyNumber_Remainder")
    end

    def pydivmod(lhs, rhs)
      apply_binary_api(:PyNumber_Divmod, lhs, rhs, "PyNumber_Divmod")
    end

    def pypow(lhs, rhs, mod = nil)
      apply_ternary_api(:PyNumber_Power, lhs, rhs, mod, "PyNumber_Power")
    end

    def pylshift(lhs, rhs)
      apply_binary_api(:PyNumber_Lshift, lhs, rhs, "PyNumber_Lshift")
    end

    def pyrshift(lhs, rhs)
      apply_binary_api(:PyNumber_Rshift, lhs, rhs, "PyNumber_Rshift")
    end

    def pyand(lhs, rhs)
      apply_binary_api(:PyNumber_And, lhs, rhs, "PyNumber_And")
    end

    def pyxor(lhs, rhs)
      apply_binary_api(:PyNumber_Xor, lhs, rhs, "PyNumber_Xor")
    end

    def pyor(lhs, rhs)
      apply_binary_api(:PyNumber_Or, lhs, rhs, "PyNumber_Or")
    end

    def pyeq(lhs, rhs)
      apply_rich_compare(:eq, lhs, rhs)
    end

    def pyne(lhs, rhs)
      apply_rich_compare(:ne, lhs, rhs)
    end

    def pyle(lhs, rhs)
      apply_rich_compare(:le, lhs, rhs)
    end

    def pylt(lhs, rhs)
      apply_rich_compare(:lt, lhs, rhs)
    end

    def pyge(lhs, rhs)
      apply_rich_compare(:ge, lhs, rhs)
    end

    def pygt(lhs, rhs)
      apply_rich_compare(:gt, lhs, rhs)
    end

    def pyiadd(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceAdd, lhs, rhs, "PyNumber_InPlaceAdd")
    end

    def pyisub(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceSubtract, lhs, rhs, "PyNumber_InPlaceSubtract")
    end

    def pyimul(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceMultiply, lhs, rhs, "PyNumber_InPlaceMultiply")
    end

    def pyimatmul(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceMatrixMultiply, lhs, rhs, "PyNumber_InPlaceMatrixMultiply")
    end

    def pyifloordiv(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceFloorDivide, lhs, rhs, "PyNumber_InPlaceFloorDivide")
    end

    def pyitruediv(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceTrueDivide, lhs, rhs, "PyNumber_InPlaceTrueDivide")
    end

    def pyimod(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceRemainder, lhs, rhs, "PyNumber_InPlaceRemainder")
    end

    def pyipow(lhs, rhs, mod = nil)
      apply_ternary_api(:PyNumber_InPlacePower, lhs, rhs, mod, "PyNumber_InPlacePower")
    end

    def pyilshift(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceLshift, lhs, rhs, "PyNumber_InPlaceLshift")
    end

    def pyirshift(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceRshift, lhs, rhs, "PyNumber_InPlaceRshift")
    end

    def pyiand(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceAnd, lhs, rhs, "PyNumber_InPlaceAnd")
    end

    def pyixor(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceXor, lhs, rhs, "PyNumber_InPlaceXor")
    end

    def pyior(lhs, rhs)
      apply_binary_api(:PyNumber_InPlaceOr, lhs, rhs, "PyNumber_InPlaceOr")
    end

    def pytype_name(obj)
      cls = pygetattr(obj, "__class__")
      mod = py_to_utf8(pygetattr(cls, "__module__"))
      name = py_to_utf8(pygetattr(cls, "__name__"))
      "#{mod}:#{name}"
    end

    def py_mro_names(obj)
      list = pycall(@helper_mro_names, obj)
      py_list_of_strings_to_ruby(list)
    end

    def py_each(obj)
      iter_ptr = C::API.call(:PyObject_GetIter, to_pointer(obj))
      check_not_null(iter_ptr, "PyObject_GetIter")

      begin
        loop do
          item_ptr = C::API.call(:PyIter_Next, iter_ptr)
          if item_ptr.to_i.zero?
            err = C::API.call(:PyErr_Occurred)
            raise_python_error("PyIter_Next") unless err.to_i.zero?
            break
          end

          yield Py.new(item_ptr)
        end
      ensure
        C::API.call(:Py_DecRef, iter_ptr)
      end
    end

    def unsafe_pynext(iter_obj)
      ptr = C::API.call(:PyIter_Next, to_pointer(iter_obj))
      if ptr.to_i.zero?
        err = C::API.call(:PyErr_Occurred)
        raise_python_error("PyIter_Next") unless err.to_i.zero?
      end
      pynew(ptr)
    end

    def py_tuple_each(tuple_obj)
      tuple_ptr = to_pointer(tuple_obj)
      size = C::API.call(:PyTuple_Size, tuple_ptr).to_i
      index = 0
      while index < size
        item_ptr = C::API.call(:PyTuple_GetItem, tuple_ptr, index)
        check_not_null(item_ptr, "PyTuple_GetItem")
        # Borrowed reference from CPython API; increment before wrapping.
        C::API.call(:Py_IncRef, item_ptr)
        yield Py.new(item_ptr)
        index += 1
      end
    end

    def py_to_integer(obj)
      value = C::API.call(:PyLong_AsLongLong, to_pointer(obj))
      if value == -1 && C::API.call(:PyErr_Occurred).to_i != 0
        unless clear_if_error_matches?(@overflow_error)
          raise_python_error("PyLong_AsLongLong")
        end

        return py_to_big_integer(obj)
      end
      value
    end

    def py_to_float(obj)
      value = C::API.call(:PyFloat_AsDouble, to_pointer(obj))
      if value == -1.0 && C::API.call(:PyErr_Occurred).to_i != 0
        raise_python_error("PyFloat_AsDouble")
      end
      value
    end

    def py_to_utf8(obj)
      utf8_ptr = C::API.call(:PyUnicode_AsUTF8, to_pointer(obj))
      check_not_null(utf8_ptr, "PyUnicode_AsUTF8")
      C::API.pointer_to_string(utf8_ptr).force_encoding(Encoding::UTF_8)
    end

    def pybytes_from_string(value)
      bytes = value.b
      data = bytes.empty? ? 0 : Fiddle::Pointer[bytes]
      ptr = C::API.call(:PyBytes_FromStringAndSize, data, bytes.bytesize)
      check_not_null(ptr, "PyBytes_FromStringAndSize")
      Py.new(ptr)
    end

    def py_list_of_strings_to_ruby(obj)
      size = C::API.call(:PyList_Size, to_pointer(obj)).to_i
      result = []
      index = 0
      while index < size
        item_ptr = C::API.call(:PyList_GetItem, to_pointer(obj), index)
        check_not_null(item_ptr, "PyList_GetItem")
        C::API.call(:Py_IncRef, item_ptr)
        result << py_to_utf8(Py.new(item_ptr))
        index += 1
      end
      result
    end

    def py_to_big_integer(obj)
      int_type = pygetattr(@builtins, "int")
      int_obj = pycall(int_type, obj)
      str_obj = pystr(int_obj)
      Integer(py_to_utf8(str_obj), 10)
    ensure
      pydel!(int_type) if defined?(int_type) && int_type.is_a?(Py)
      pydel!(int_obj) if defined?(int_obj) && int_obj.is_a?(Py)
      pydel!(str_obj) if defined?(str_obj) && str_obj.is_a?(Py)
    end

    def to_python_ptr(value)
      init! unless C::Context.instance.initialized?

      case value
      when Py
        C::API.call(:Py_IncRef, value.ptr)
        value.ptr
      when PyException
        ptr = value.v&.ptr || C::API.none_ptr
        C::API.call(:Py_IncRef, ptr)
        ptr
      when PythonCall::Wrap::PyIterable,
          PythonCall::Wrap::PyList,
          PythonCall::Wrap::PyDict,
          PythonCall::Wrap::PySet,
          PythonCall::Wrap::PyArray,
          PythonCall::Wrap::PyIO
        C::API.call(:Py_IncRef, value.py.ptr)
        value.py.ptr
      when nil
        ptr = C::API.none_ptr
        C::API.call(:Py_IncRef, ptr)
        ptr
      when true
        C::API.call(:PyBool_FromLong, 1)
      when false
        C::API.call(:PyBool_FromLong, 0)
      when Integer
        ptr = C::API.call(:PyLong_FromLongLong, value)
        check_not_null(ptr, "PyLong_FromLongLong")
      when Float
        ptr = C::API.call(:PyFloat_FromDouble, value)
        check_not_null(ptr, "PyFloat_FromDouble")
      when PythonCall::Char
        ptr = C::API.call(:PyUnicode_FromString, c_string(value.to_s))
        check_not_null(ptr, "PyUnicode_FromString")
      when String, Symbol
        ptr = C::API.call(:PyUnicode_FromString, c_string(value.to_s))
        check_not_null(ptr, "PyUnicode_FromString")
      when PythonCall::Slice
        build_slice(value)
      when PythonCall::TupleValue
        if value.from_iterable
          build_tuple_from_iterable(value.payload)
        else
          build_tuple(value.payload)
        end
      when Array
        build_list(value)
      when Set
        pycall(pygetattr(builtins, "set"), value.to_a).ptr
      when Hash
        build_dict(value)
      else
        wrapped = PythonCall::RubyWrap.pyrb(value)
        C::API.call(:Py_IncRef, wrapped.ptr)
        wrapped.ptr
      end
    end

    private

    def extract_kwargs!(args)
      return {} if args.empty?

      last = args.last
      if last.is_a?(PythonCall::KeywordArguments)
        args.pop
        last.hash
      else
        {}
      end
    end

    def install_runtime_helpers!
      return if @helper_mro_names

      code = <<~PY
        def _pythoncall_rb_mro_names(obj):
            import collections.abc
            import io
            import numbers
            is_type = isinstance(obj, type)
            cls = obj if is_type else type(obj)
            mro = list(cls.__mro__)
            names = []
            for t in mro:
                mod = getattr(t, "__module__", "builtins")
                name = getattr(t, "__name__", type(t).__name__)
                names.append([f"{mod}:{name}"])
            for ty, name in (
                (numbers.Number, "numbers:Number"),
                (numbers.Complex, "numbers:Complex"),
                (numbers.Real, "numbers:Real"),
                (numbers.Rational, "numbers:Rational"),
                (numbers.Integral, "numbers:Integral"),
                (collections.abc.Iterable, "collections.abc:Iterable"),
                (collections.abc.Sequence, "collections.abc:Sequence"),
                (collections.abc.Set, "collections.abc:Set"),
                (collections.abc.Mapping, "collections.abc:Mapping"),
                (io.IOBase, "io:IOBase"),
            ):
                insert_at = None
                try:
                    if issubclass(cls, ty):
                        for idx, base in enumerate(mro):
                            if issubclass(base, ty):
                                insert_at = idx
                except TypeError:
                    pass
                if insert_at is not None and name not in names[insert_at]:
                    names[insert_at].append(name)
            inserted = False
            for idx in range(len(mro) - 1, -1, -1):
                if hasattr(mro[idx], "__array_struct__"):
                    names[idx].append("<arraystruct>")
                    inserted = True
                    break
            if not inserted and not is_type and hasattr(obj, "__array_struct__"):
                names[0].append("<arraystruct>")
            inserted = False
            for idx in range(len(mro) - 1, -1, -1):
                if hasattr(mro[idx], "__array_interface__"):
                    names[idx].append("<arrayinterface>")
                    inserted = True
                    break
            if not inserted and not is_type and hasattr(obj, "__array_interface__"):
                names[0].append("<arrayinterface>")
            inserted = False
            for idx in range(len(mro) - 1, -1, -1):
                if hasattr(mro[idx], "__array__"):
                    names[idx].append("<array>")
                    inserted = True
                    break
            if not inserted and not is_type and hasattr(obj, "__array__"):
                names[0].append("<array>")
            if not is_type:
                try:
                    memoryview(obj)
                    names[0].append("<buffer>")
                except (TypeError, ValueError, BufferError):
                    pass
            return [name for group in names for name in group]
      PY

      pycall(pygetattr(@builtins, "exec"), code, @main_dict, @main_dict)
      @helper_mro_names = pygetattr(@main, "_pythoncall_rb_mro_names")
    end

    def build_args_tuple(args)
      build_tuple(args)
    end

    def build_kwargs(kwargs)
      return 0 if kwargs.nil? || kwargs.empty?

      dict_ptr = C::API.call(:PyDict_New)
      check_not_null(dict_ptr, "PyDict_New")

      kwargs.each do |key, value|
        value_ptr = to_python_ptr(value)
        begin
          rc = C::API.call(:PyDict_SetItemString, dict_ptr, c_string(key.to_s), value_ptr)
        ensure
          # PyDict_SetItemString does not steal references.
          C::API.call(:Py_DecRef, value_ptr) unless value_ptr.to_i.zero?
        end
        if rc != 0
          C::API.call(:Py_DecRef, dict_ptr)
          raise_python_error("PyDict_SetItemString")
        end
      end

      dict_ptr
    end

    def build_list(values)
      list_ptr = C::API.call(:PyList_New, values.length)
      check_not_null(list_ptr, "PyList_New")

      values.each_with_index do |value, index|
        value_ptr = to_python_ptr(value)
        rc = C::API.call(:PyList_SetItem, list_ptr, index, value_ptr)
        if rc != 0
          # PyList_SetItem steals only on success.
          C::API.call(:Py_DecRef, value_ptr)
          C::API.call(:Py_DecRef, list_ptr)
          raise_python_error("PyList_SetItem")
        end
      end

      list_ptr
    end

    def build_slice(slice)
      start_ptr = to_python_ptr(slice.start)
      stop_ptr = to_python_ptr(slice.stop)
      step_ptr = to_python_ptr(slice.step)

      begin
        ptr = C::API.call(:PySlice_New, start_ptr, stop_ptr, step_ptr)
      ensure
        C::API.call(:Py_DecRef, start_ptr) unless start_ptr.to_i.zero?
        C::API.call(:Py_DecRef, stop_ptr) unless stop_ptr.to_i.zero?
        C::API.call(:Py_DecRef, step_ptr) unless step_ptr.to_i.zero?
      end

      check_not_null(ptr, "PySlice_New")
    end

    def build_tuple(values)
      tuple_ptr = C::API.call(:PyTuple_New, values.length)
      check_not_null(tuple_ptr, "PyTuple_New")

      values.each_with_index do |value, index|
        value_ptr = to_python_ptr(value)
        rc = C::API.call(:PyTuple_SetItem, tuple_ptr, index, value_ptr)
        if rc != 0
          # PyTuple_SetItem steals only on success.
          C::API.call(:Py_DecRef, value_ptr)
          C::API.call(:Py_DecRef, tuple_ptr)
          raise_python_error("PyTuple_SetItem")
        end
      end

      tuple_ptr
    end

    def build_tuple_from_iterable(iterable)
      tuple_ctor = pygetattr(builtins, "tuple")
      pycall(tuple_ctor, iterable).ptr
    end

    def build_dict(hash)
      dict_ptr = C::API.call(:PyDict_New)
      check_not_null(dict_ptr, "PyDict_New")

      hash.each do |key, value|
        key_ptr = to_python_ptr(key)
        value_ptr = to_python_ptr(value)
        begin
          rc = C::API.call(:PyDict_SetItem, dict_ptr, key_ptr, value_ptr)
        ensure
          C::API.call(:Py_DecRef, key_ptr) unless key_ptr.to_i.zero?
          C::API.call(:Py_DecRef, value_ptr) unless value_ptr.to_i.zero?
        end
        if rc != 0
          C::API.call(:Py_DecRef, dict_ptr)
          raise_python_error("PyDict_SetItem")
        end
      end

      dict_ptr
    end

    def to_pointer(value)
      return value.ptr if value.is_a?(Py)
      return value.to_i if value.is_a?(Integer)

      to_python_ptr(value)
    end

    def c_string(str)
      Fiddle::Pointer[str + "\0"]
    end

    def check_not_null(ptr, context)
      return ptr unless ptr.to_i.zero?

      raise_python_error(context)
    end

    def check_status_zero(status, context)
      return status if status.to_i.zero?

      raise_python_error(context)
    end

    def check_status_non_negative(status, context)
      return status if status.to_i >= 0

      raise_python_error(context)
    end

    def raise_python_error(context)
      type_ref = alloc_ptr_ref
      value_ref = alloc_ptr_ref
      tb_ref = alloc_ptr_ref

      C::API.call(:PyErr_Fetch, type_ref, value_ref, tb_ref)
      C::API.call(:PyErr_NormalizeException, type_ref, value_ref, tb_ref)

      raise PythonError.new(
        type_object: py_from_ptr_ref(type_ref),
        value_object: py_from_ptr_ref(value_ref),
        traceback: py_from_ptr_ref(tb_ref),
        context: context
      )
    end

    def normalize_exception_triplet(type_object, value_object, traceback_object)
      type_ref = alloc_ptr_ref_from(type_object)
      value_ref = alloc_ptr_ref_from(value_object)
      tb_ref = alloc_ptr_ref_from(traceback_object)
      C::API.call(:PyErr_NormalizeException, type_ref, value_ref, tb_ref)
      [
        py_from_ptr_ref(type_ref),
        py_from_ptr_ref(value_ref),
        py_from_ptr_ref(tb_ref)
      ]
    end

    def pointer_to_error_text(ptr)
      return nil if ptr.nil? || ptr.zero?

      str_ptr = C::API.call(:PyObject_Str, ptr)
      return "<unprintable>" if str_ptr.to_i.zero?

      begin
        utf8_ptr = C::API.call(:PyUnicode_AsUTF8, str_ptr)
        return "<unprintable>" if utf8_ptr.to_i.zero?

        C::API.pointer_to_string(utf8_ptr)
      ensure
        C::API.call(:Py_DecRef, str_ptr) unless str_ptr.to_i.zero?
      end
    rescue StandardError
      "<unprintable>"
    end

    def alloc_ptr_ref
      Fiddle::Pointer.malloc(Fiddle::SIZEOF_VOIDP).tap do |ptr|
        ptr[0, Fiddle::SIZEOF_VOIDP] = [0].pack(PTR_PACK)
      end
    end

    def read_ptr_ref(ptr)
      ptr[0, Fiddle::SIZEOF_VOIDP].unpack1(PTR_PACK)
    end

    def py_from_ptr_ref(ptr_ref)
      ptr = read_ptr_ref(ptr_ref)
      ptr.zero? ? nil : Py.new(ptr)
    end

    def alloc_ptr_ref_from(obj)
      ptr_ref = alloc_ptr_ref
      ptr = obj.nil? ? 0 : to_python_ptr(obj)
      ptr_ref[0, Fiddle::SIZEOF_VOIDP] = [ptr].pack(PTR_PACK)
      ptr_ref
    end

    def error_matches?(exception)
      C::API.call(:PyErr_ExceptionMatches, to_pointer(exception)) != 0
    end

    def clear_if_error_matches?(*exceptions)
      if exceptions.any? { |exception| error_matches?(exception) }
        C::API.call(:PyErr_Clear)
        true
      else
        false
      end
    end

    def with_python_ptr(value)
      if value.is_a?(Py)
        yield value.ptr
      elsif value.is_a?(PyException)
        yield value.v&.ptr || C::API.none_ptr
      elsif value.is_a?(PythonCall::Wrap::PyIterable) ||
          value.is_a?(PythonCall::Wrap::PyList) ||
          value.is_a?(PythonCall::Wrap::PyDict) ||
          value.is_a?(PythonCall::Wrap::PySet) ||
          value.is_a?(PythonCall::Wrap::PyArray) ||
          value.is_a?(PythonCall::Wrap::PyIO)
        yield value.py.ptr
      else
        ptr = to_python_ptr(value)
        begin
          yield ptr
        ensure
          C::API.call(:Py_DecRef, ptr) unless ptr.to_i.zero?
        end
      end
    end

    def with_python_ptrs(*values, &block)
      ptrs = []
      walk = lambda do |index|
        if index >= values.length
          block.call(*ptrs)
        else
          with_python_ptr(values[index]) do |ptr|
            ptrs << ptr
            begin
              walk.call(index + 1)
            ensure
              ptrs.pop
            end
          end
        end
      end
      walk.call(0)
    end

    def apply_unary_api(api_name, obj, context)
      with_python_ptrs(obj) do |obj_ptr|
        ptr = C::API.call(api_name, obj_ptr)
        check_not_null(ptr, context)
        Py.new(ptr)
      end
    end

    def apply_binary_api(api_name, lhs, rhs, context)
      with_python_ptrs(lhs, rhs) do |lhs_ptr, rhs_ptr|
        ptr = C::API.call(api_name, lhs_ptr, rhs_ptr)
        check_not_null(ptr, context)
        Py.new(ptr)
      end
    end

    def apply_ternary_api(api_name, x, y, z, context)
      with_python_ptrs(x, y, z) do |x_ptr, y_ptr, z_ptr|
        ptr = C::API.call(api_name, x_ptr, y_ptr, z_ptr)
        check_not_null(ptr, context)
        Py.new(ptr)
      end
    end

    def apply_rich_compare(op, lhs, rhs)
      with_python_ptrs(lhs, rhs) do |lhs_ptr, rhs_ptr|
        ptr = C::API.call(:PyObject_RichCompare, lhs_ptr, rhs_ptr, RICH_COMPARE_OPS.fetch(op))
        check_not_null(ptr, "PyObject_RichCompare(#{op})")
        Py.new(ptr)
      end
    end
  end
end
