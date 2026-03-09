# frozen_string_literal: true

module PythonCall
  module C
    module API
      extend self

      TYPE_VOID = Fiddle::TYPE_VOID
      TYPE_INT = Fiddle::TYPE_INT
      TYPE_LONG_LONG = Fiddle::TYPE_LONG_LONG
      TYPE_DOUBLE = Fiddle::TYPE_DOUBLE
      TYPE_SIZE_T = Fiddle::TYPE_SIZE_T
      TYPE_SSIZE_T = Fiddle::TYPE_SSIZE_T
      TYPE_VOIDP = Fiddle::TYPE_VOIDP

      module Types
        extend Fiddle::Importer
        dlload Fiddle.dlopen(nil)

        PyObjectHead = struct [
          "ssize_t ob_refcnt",
          "void* ob_type"
        ]

        PyBuffer = struct [
          "void* buf",
          "void* obj",
          "ssize_t len",
          "ssize_t itemsize",
          "int readonly",
          "int ndim",
          "char* format",
          "void* shape",
          "void* strides",
          "void* suboffsets",
          "void* internal"
        ]

        PyArrayInterface = struct [
          "int two",
          "int nd",
          "char typekind",
          "int itemsize",
          "int flags",
          "void* shape",
          "void* strides",
          "void* data",
          "void* descr"
        ]
      end

      PyBUF_SIMPLE = 0x0000
      PyBUF_WRITABLE = 0x0001
      PyBUF_FORMAT = 0x0004
      PyBUF_ND = 0x0008
      PyBUF_STRIDES = 0x0010 | PyBUF_ND
      PyBUF_INDIRECT = 0x0100 | PyBUF_STRIDES
      PyBUF_RECORDS_RO = PyBUF_STRIDES | PyBUF_FORMAT
      PyBUF_FULL_RO = PyBUF_INDIRECT | PyBUF_FORMAT
      NPY_ARRAY_C_CONTIGUOUS = 0x0001
      NPY_ARRAY_F_CONTIGUOUS = 0x0002
      NPY_ARRAY_ALIGNED = 0x0100
      NPY_ARRAY_NOTSWAPPED = 0x0200
      NPY_ARRAY_WRITEABLE = 0x0400
      NPY_ARR_HAS_DESCR = 0x0800

      REQUIRED_FUNCTIONS = {
        Py_IsInitialized: [[], TYPE_INT],
        PyGILState_Ensure: [[], TYPE_INT],
        PyGILState_Release: [[TYPE_INT], TYPE_VOID],
        Py_InitializeEx: [[TYPE_INT], TYPE_VOID],
        Py_FinalizeEx: [[], TYPE_INT],
        Py_GetVersion: [[], TYPE_VOIDP],
        Py_IncRef: [[TYPE_VOIDP], TYPE_VOID],
        Py_DecRef: [[TYPE_VOIDP], TYPE_VOID],
        PyErr_Occurred: [[], TYPE_VOIDP],
        PyErr_Clear: [[], TYPE_VOID],
        PyErr_SetString: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOID],
        PyErr_Fetch: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOID],
        PyErr_NormalizeException: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOID],
        PyErr_Restore: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOID],
        PyErr_ExceptionMatches: [[TYPE_VOIDP], TYPE_INT],
        PyImport_ImportModule: [[TYPE_VOIDP], TYPE_VOIDP],
        PyObject_GetAttrString: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyObject_SetAttrString: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyObject_HasAttrString: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyObject_IsInstance: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyObject_IsSubclass: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyCallable_Check: [[TYPE_VOIDP], TYPE_INT],
        PyObject_Call: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyObject_ASCII: [[TYPE_VOIDP], TYPE_VOIDP],
        PyObject_Str: [[TYPE_VOIDP], TYPE_VOIDP],
        PyObject_Repr: [[TYPE_VOIDP], TYPE_VOIDP],
        PyObject_IsTrue: [[TYPE_VOIDP], TYPE_INT],
        PyObject_Length: [[TYPE_VOIDP], TYPE_SIZE_T],
        PyObject_Hash: [[TYPE_VOIDP], TYPE_LONG_LONG],
        PyObject_Dir: [[TYPE_VOIDP], TYPE_VOIDP],
        PyObject_RichCompare: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_INT], TYPE_VOIDP],
        PyObject_GetItem: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyObject_SetItem: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyObject_DelItem: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyObject_GetBuffer: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_INT], TYPE_INT],
        PyBuffer_Release: [[TYPE_VOIDP], TYPE_VOID],
        PyObject_GetIter: [[TYPE_VOIDP], TYPE_VOIDP],
        PyIter_Next: [[TYPE_VOIDP], TYPE_VOIDP],
        PySequence_Contains: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyNumber_Negative: [[TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Positive: [[TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Absolute: [[TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Invert: [[TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Index: [[TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Add: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Subtract: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Multiply: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_MatrixMultiply: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_FloorDivide: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_TrueDivide: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Remainder: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Divmod: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Power: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Lshift: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Rshift: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_And: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Xor: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_Or: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceAdd: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceSubtract: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceMultiply: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceMatrixMultiply: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceFloorDivide: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceTrueDivide: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceRemainder: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlacePower: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceLshift: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceRshift: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceAnd: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceXor: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyNumber_InPlaceOr: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyTuple_New: [[TYPE_SIZE_T], TYPE_VOIDP],
        PyTuple_Size: [[TYPE_VOIDP], TYPE_SIZE_T],
        PyTuple_GetItem: [[TYPE_VOIDP, TYPE_SIZE_T], TYPE_VOIDP],
        PyTuple_SetItem: [[TYPE_VOIDP, TYPE_SIZE_T, TYPE_VOIDP], TYPE_INT],
        PySlice_New: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyCapsule_GetName: [[TYPE_VOIDP], TYPE_VOIDP],
        PyCapsule_GetPointer: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyCFunction_NewEx: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_VOIDP],
        PyDict_New: [[], TYPE_VOIDP],
        PyDict_SetItem: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyDict_SetItemString: [[TYPE_VOIDP, TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyLong_FromLongLong: [[TYPE_LONG_LONG], TYPE_VOIDP],
        PyLong_AsLongLong: [[TYPE_VOIDP], TYPE_LONG_LONG],
        PyFloat_FromDouble: [[TYPE_DOUBLE], TYPE_VOIDP],
        PyFloat_AsDouble: [[TYPE_VOIDP], TYPE_DOUBLE],
        PyBool_FromLong: [[TYPE_LONG_LONG], TYPE_VOIDP],
        PyBytes_FromStringAndSize: [[TYPE_VOIDP, TYPE_SSIZE_T], TYPE_VOIDP],
        PyUnicode_FromString: [[TYPE_VOIDP], TYPE_VOIDP],
        PyUnicode_AsUTF8: [[TYPE_VOIDP], TYPE_VOIDP],
        PyUnicode_InternInPlace: [[TYPE_VOIDP], TYPE_VOID],
        PyList_New: [[TYPE_SIZE_T], TYPE_VOIDP],
        PyList_SetItem: [[TYPE_VOIDP, TYPE_SIZE_T, TYPE_VOIDP], TYPE_INT],
        PyList_GetItem: [[TYPE_VOIDP, TYPE_SIZE_T], TYPE_VOIDP],
        PyList_Size: [[TYPE_VOIDP], TYPE_SIZE_T]
      }.freeze

      OPTIONAL_FUNCTIONS = {
        PyObject_DelAttrString: [[TYPE_VOIDP, TYPE_VOIDP], TYPE_INT],
        PyEval_SaveThread: [[], TYPE_VOIDP],
        PyEval_RestoreThread: [[TYPE_VOIDP], TYPE_VOID]
      }.freeze

      def load!(handle)
        @handle = handle
        @functions = {}

        REQUIRED_FUNCTIONS.each do |name, (arg_types, return_type)|
          @functions[name] = bind!(name, arg_types, return_type)
        end

        OPTIONAL_FUNCTIONS.each do |name, (arg_types, return_type)|
          @functions[name] = bind(name, arg_types, return_type)
        end

        # PythonCall.jl keeps a rich context struct with many cached pointers.
        # In Ruby we keep this minimal table first and grow it as features land.
        @none_ptr = symbol_address("_Py_NoneStruct")
      end

      def loaded?
        !@functions.nil?
      end

      def none_ptr
        @none_ptr
      end

      def available?(name)
        @functions.key?(name) && !@functions[name].nil?
      end

      def call(name, *args)
        fn = @functions.fetch(name)
        fn.call(*args)
      end

      def pointer_to_string(ptr)
        return nil if ptr.nil? || ptr.to_i.zero?

        Fiddle::Pointer.new(ptr.to_i).to_s
      end

      private

      def bind!(name, arg_types, return_type)
        bind(name, arg_types, return_type, required: true)
      end

      def bind(name, arg_types, return_type, required: false)
        addr = symbol_address(name)
        if addr.nil?
          raise "Missing required libpython symbol: #{name}" if required

          return nil
        end
        Fiddle::Function.new(addr, arg_types, return_type)
      end

      def symbol_address(name)
        @handle[name.to_s]
      rescue Fiddle::DLError
        nil
      end
    end
  end
end
