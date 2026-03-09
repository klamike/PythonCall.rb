# frozen_string_literal: true

require_relative "python_call/version"
require_relative "python_call/c"
require_relative "python_call/gil"
require_relative "python_call/py_gc"
require_relative "python_call/core"
require_relative "python_call/char"
require_relative "python_call/missing"
require_relative "python_call/named_tuple"
require_relative "python_call/numpy_dates"
require_relative "python_call/pair"
require_relative "python_call/py_expr"
require_relative "python_call/step_range"
require_relative "python_call/time_delta"
require_relative "python_call/time_of_day"
require_relative "python_call/wrap"
require_relative "python_call/convert"
require_relative "python_call/callback"
require_relative "python_call/py_object_array"
require_relative "python_call/ruby_wrap"

module PythonCall
  # PythonCall.jl uses `Py(x)` as both constructor and type. Ruby cannot overload
  # constants as callable constructors, so we expose `py(x)` and keep `Py` as a class.
  Py = Core::Py
  PyArray = Wrap::PyArray
  PyDict = Wrap::PyDict
  PyIO = Wrap::PyIO
  PyIterable = Wrap::PyIterable
  PyList = Wrap::PyList
  PyPandasDataFrame = Wrap::PyPandasDataFrame
  PySet = Wrap::PySet
  PyTable = Wrap::PyTable
  Config = Struct.new(:meta, :auto_sys_last_traceback, :auto_fix_qt_plugin_path, keyword_init: true)
  CONFIG = Config.new(meta: "", auto_sys_last_traceback: true, auto_fix_qt_plugin_path: true)
  PYCONVERT_PRIORITY_WRAP = Convert::PYCONVERT_PRIORITY_WRAP
  PYCONVERT_PRIORITY_ARRAY = Convert::PYCONVERT_PRIORITY_ARRAY
  PYCONVERT_PRIORITY_CANONICAL = Convert::PYCONVERT_PRIORITY_CANONICAL
  PYCONVERT_PRIORITY_NORMAL = Convert::PYCONVERT_PRIORITY_NORMAL
  PYCONVERT_PRIORITY_FALLBACK = Convert::PYCONVERT_PRIORITY_FALLBACK
  KeywordArguments = Struct.new(:hash)
  Slice = Struct.new(:start, :stop, :step)
  TupleValue = Struct.new(:payload, :from_iterable)
  UNDEFINED = Object.new.freeze
  PyNULL = Core::Py.new(0)

  module_function

  def init(executable: ENV["PYTHONCALL_EXE"], library_path: ENV["PYTHONCALL_LIB"])
    C::Context.instance.init!(executable: executable, library_path: library_path)
    PyGC.drain!
    Core.init!
    Convert.init!
    true
  end

  def python_executable_path
    init unless C::Context.instance.initialized?
    C::Context.instance.executable_path
  end

  def python_library_path
    init unless C::Context.instance.initialized?
    C::Context.instance.library_path
  end

  def python_library_handle
    init unless C::Context.instance.initialized?
    handle = C::Context.instance.handle
    handle.respond_to?(:to_i) ? handle.to_i : handle
  end

  def python_version
    init unless C::Context.instance.initialized?
    C::Context.instance.version
  end

  def getptr(obj)
    case obj
    when Core::Py
      obj.ptr
    when Wrap::PyIterable,
        Wrap::PyList,
        Wrap::PyDict,
        Wrap::PySet,
        Wrap::PyArray,
        Wrap::PyIO,
        Wrap::PyTable,
        Wrap::PyPandasDataFrame
      obj.py.ptr
    when PyException
      obj.v&.ptr || C::API.none_ptr
    else
      raise TypeError, "getptr expects a PythonCall Python object"
    end
  end

  def pyisnull(obj)
    getptr(obj).to_i.zero?
  end

  def pynew(ptr = 0)
    Core.pynew(ptr)
  end

  def pycopy!(dst, src)
    init
    Core.pycopy!(dst, src)
  end

  def pydel!(obj)
    init
    Core.pydel!(obj)
  end

  def unsafe_pynext(iter_obj)
    init
    Core.unsafe_pynext(iter_obj)
  end

  def py(value)
    init
    Core.py(value)
  end

  def pyconst(value = UNDEFINED, key: nil, &block)
    init
    raise ArgumentError, "pass either a value or a block, not both" if !value.equal?(UNDEFINED) && block
    raise ArgumentError, "pyconst requires a value or a block" if value.equal?(UNDEFINED) && !block

    cache_key = key || pyconst_callsite_key
    @pyconst_lock ||= Mutex.new
    @pyconst_cache ||= {}

    @pyconst_lock.synchronize do
      cached = @pyconst_cache[cache_key]
      return cached unless cached.nil?

      computed = block ? block.call : value
      @pyconst_cache[cache_key] =
        if computed.is_a?(String)
          Core.pystr_intern!(computed)
        else
          py(computed)
        end
    end
  end

  def pyexpr(source, *args, env: UNDEFINED, **kwargs)
    init
    raise ArgumentError, "pyexpr expects at most one positional env hash" if args.length > 1
    raise ArgumentError, "pyexpr does not accept both a positional env hash and env:" if !env.equal?(UNDEFINED) && !args.empty?

    env = args.first if env.equal?(UNDEFINED)
    env = nil if env.equal?(UNDEFINED)
    PyExpr.eval(source, env, location: caller_locations(1, 1).first, **kwargs)
  end

  def pyexecdsl(source, *args, env: UNDEFINED, **kwargs)
    init
    raise ArgumentError, "pyexecdsl expects at most one positional env hash" if args.length > 1
    raise ArgumentError, "pyexecdsl does not accept both a positional env hash and env:" if !env.equal?(UNDEFINED) && !args.empty?

    env = args.first if env.equal?(UNDEFINED)
    env = nil if env.equal?(UNDEFINED)
    PyExpr.exec(source, env, location: caller_locations(1, 1).first, **kwargs)
  end

  def pyimport(*specs)
    init
    imports = specs.map { |spec| resolve_import_spec(spec) }
    return imports.first if imports.length == 1

    imports
  end

  def import(*specs)
    pyimport(*specs)
  end

  def from(module_name, *attrs)
    init
    raise ArgumentError, "from expects at least one attribute name" if attrs.empty?

    mod = Core.pyimport(module_name)
    imports =
      attrs.flatten.map do |attr|
        attr.to_s.split(".").reduce(mod) { |value, name| Core.pygetattr(value, name) }
      end
    return imports.first if imports.length == 1

    imports
  end

  def pybuiltins
    init
    Core.builtins
  end

  def ispy(obj)
    obj.is_a?(Core::Py) ||
      obj.is_a?(Wrap::PyIterable) ||
      obj.is_a?(Wrap::PyList) ||
      obj.is_a?(Wrap::PyDict) ||
      obj.is_a?(Wrap::PySet) ||
      obj.is_a?(Wrap::PyArray) ||
      obj.is_a?(Wrap::PyIO) ||
      obj.is_a?(Wrap::PyTable) ||
      obj.is_a?(Wrap::PyPandasDataFrame) ||
      obj.is_a?(PyException)
  end

  def kwargs(**hash)
    KeywordArguments.new(hash)
  end

  def missing
    MISSING
  end

  def pyslice(start = nil, stop = nil, step = nil)
    Slice.new(start, stop, step)
  end

  # PythonCall.jl exposes `pytuple(x)` (iterable -> tuple). We keep that for the
  # single-argument form and add a Ruby extension where `pytuple(a, b, c)` creates
  # a tuple of explicit elements.
  def pytuple(*values)
    if values.length == 1
      TupleValue.new(values.first, true)
    else
      TupleValue.new(values, false)
    end
  end

  # We intentionally avoid a `**kwargs` signature here.
  # Ruby may probe the last positional object with `to_hash` during keyword
  # separation, which collides with Python objects that route unknown methods to
  # Python attributes. Use `PythonCall.kwargs(...)` explicitly for kwargs.
  def pycall(callable, *args)
    init
    Core.pycall(callable, *args)
  end

  def pyconvert(type, obj, default = UNDEFINED)
    init
    return Convert.pyconvert(type, obj) if default.equal?(UNDEFINED)

    Convert.pyconvert(type, obj, default)
  end

  def pyunion(*types)
    Convert.union(*types)
  end

  def pyarrayof(type)
    Convert.array_of(type)
  end

  def pyiterabletype(type)
    Convert.pyiterable_type(type)
  end

  def pylisttype(type)
    Convert.pylist_type(type)
  end

  def pysetof(type)
    Convert.set_of(type)
  end

  def pysettype(type)
    Convert.pyset_type(type)
  end

  def pyhashof(key_type, value_type)
    Convert.hash_of(key_type, value_type)
  end

  def pydicttype(key_type, value_type)
    Convert.pydict_type(key_type, value_type)
  end

  def pyarraytype(type = Object, ndim: nil, mutable: nil, linear: nil, raw: nil)
    Convert.pyarray_type(type, ndim: ndim, mutable: mutable, linear: linear, raw_type: raw)
  end

  def pyvectortype(type = Object, mutable: nil, linear: true, raw: nil)
    Convert.pyarray_type(type, ndim: 1, mutable: mutable, linear: linear, raw_type: raw)
  end

  def pymatrixtype(type = Object, mutable: nil, linear: nil, raw: nil)
    Convert.pyarray_type(type, ndim: 2, mutable: mutable, linear: linear, raw_type: raw)
  end

  def pypairof(key_type, value_type)
    Convert.pair_of(key_type, value_type)
  end

  def pytupletype(*types, rest: nil)
    Convert.tuple_of(*types, rest: rest)
  end

  def pynamedtupleof(schema = nil, **kwargs)
    if schema.nil?
      Convert.named_tuple_of(kwargs)
    elsif kwargs.empty?
      Convert.named_tuple_of(schema)
    else
      raise ArgumentError, "pass either a schema hash or keyword types, not both"
    end
  end

  def pyconvert_add_rule(pytypename, target, converter, priority = Convert::PYCONVERT_PRIORITY_NORMAL)
    init
    Convert.pyconvert_add_rule(pytypename, target, converter, priority)
  end

  def pyconvert_return(value)
    value
  end

  def pyconvert_unconverted
    Convert::UNCONVERTED
  end

  def pyisrb(obj)
    init
    RubyWrap.pyisrb(obj)
  end

  def pyrbisnull(obj)
    init
    RubyWrap.pyrbisnull(obj)
  end

  def pyrb(value)
    init
    RubyWrap.pyrb(value)
  end

  def pyrbraw(value)
    init
    RubyWrap.pyrbraw(value)
  end

  def pyrbtype(value)
    init
    RubyWrap.pyrbtype(value)
  end

  def pyrbvalue(obj)
    init
    RubyWrap.pyrbvalue(obj)
  end

  def pybinaryio(io)
    init
    RubyWrap.pybinaryio(io)
  end

  def pytextio(io)
    init
    RubyWrap.pytextio(io)
  end

  def pyfunc(callable, name: nil, qualname: nil, doc: nil, signature: nil, wrap: nil)
    init

    if callable.is_a?(Core::Py) && name.nil? && qualname.nil? && doc.nil? && signature.nil? && wrap.nil?
      return callable
    end

    base = callable.is_a?(Core::Py) ? callable : Callback.pyfunc(callable, name: name, doc: doc)
    wrapped = apply_pyfunc_wrap(base, callable.is_a?(Core::Py) ? wrap : (wrap || default_pyfunc_wrap))

    py_name = name.nil? ? "<lambda>" : name.to_s
    py_qualname = qualname.nil? ? py_name : qualname.to_s
    wrapped.__name__ = py_name
    wrapped.__qualname__ = py_qualname
    wrapped.__doc__ = doc unless doc.nil?
    wrapped.__signature__ = signature unless signature.nil?
    wrapped
  end

  def pytype(obj_or_name, bases = nil, dict = nil)
    init
    type_ctor = Core.pygetattr(Core.builtins, "type")

    if bases.nil? && dict.nil?
      Core.pycall(type_ctor, obj_or_name)
    else
      bases_arg = bases.is_a?(Core::Py) ? bases : pytuple(bases || [])
      dict_arg = dict.is_a?(Core::Py) ? dict : normalize_pytype_dict(dict || {})
      Core.pycall(type_ctor, obj_or_name, bases_arg, dict_arg)
    end
  end

  def pyisinstance(obj, types)
    init
    Core.pyisinstance?(obj, types)
  end

  def pyissubclass(cls, types)
    init
    Core.pyissubclass?(cls, types)
  end

  def pycallable(obj)
    init
    Core.pycallable?(obj)
  end

  def pygetattr(obj, name, default = UNDEFINED)
    init
    return Core.pygetattr(obj, name) if default.equal?(UNDEFINED)

    Core.pygetattr_default(obj, name, default)
  end

  def pysetattr(obj, name, value)
    init
    Core.pysetattr(obj, name, value)
  end

  def pydelattr(obj, name)
    init
    Core.pydelattr(obj, name)
  end

  def pyhasattr(obj, name)
    init
    Core.pyhasattr?(obj, name)
  end

  def pygetitem(obj, key, default = UNDEFINED)
    init
    return Core.pygetitem(obj, key) if default.equal?(UNDEFINED)

    Core.pygetitem_default(obj, key, default)
  end

  def pysetitem(obj, key, value)
    init
    Core.pysetitem(obj, key, value)
  end

  def pydelitem(obj, key)
    init
    Core.pydelitem(obj, key)
  end

  def pyhasitem(obj, key)
    init
    Core.pyhasitem?(obj, key)
  end

  def pylist(value = UNDEFINED)
    init
    list_ctor = Core.pygetattr(Core.builtins, "list")
    return Core.pycall(list_ctor) if value.equal?(UNDEFINED)

    Core.pycall(list_ctor, value)
  end

  def pydict(value = UNDEFINED)
    init
    dict_ctor = Core.pygetattr(Core.builtins, "dict")
    return Core.pycall(dict_ctor) if value.equal?(UNDEFINED)

    Core.pycall(dict_ctor, value)
  end

  def pyset(value = UNDEFINED)
    init
    set_ctor = Core.pygetattr(Core.builtins, "set")
    return Core.pycall(set_ctor) if value.equal?(UNDEFINED)

    Core.pycall(set_ctor, value)
  end

  def pybool(value = false)
    init
    Core.pycall(Core.pygetattr(Core.builtins, "bool"), value)
  end

  def pyint(value = 0)
    init
    Core.pycall(Core.pygetattr(Core.builtins, "int"), value)
  end

  def pyfloat(value = 0.0)
    init
    Core.pycall(Core.pygetattr(Core.builtins, "float"), value)
  end

  def pybytes(value = UNDEFINED)
    init
    return Core.pybytes_from_string(value) if value.is_a?(String)

    bytes_ctor = Core.pygetattr(Core.builtins, "bytes")
    return Core.pycall(bytes_ctor) if value.equal?(UNDEFINED)

    Core.pycall(bytes_ctor, value)
  end

  def pyascii(value)
    init
    Core.pyascii(value)
  end

  def pycomplex(*args)
    init
    Core.pycall(Core.pygetattr(Core.builtins, "complex"), *args)
  end

  def pyfraction(*args)
    init
    fractions = Core.pyimport("fractions")
    Core.pycall(Core.pygetattr(fractions, "Fraction"), *args)
  end

  def pydate(*args)
    init
    datetime = Core.pyimport("datetime")
    Core.pycall(Core.pygetattr(datetime, "date"), *args)
  end

  def pydatetime(*args)
    init
    datetime = Core.pyimport("datetime")
    Core.pycall(Core.pygetattr(datetime, "datetime"), *args)
  end

  def pytime(*args)
    init
    datetime = Core.pyimport("datetime")
    Core.pycall(Core.pygetattr(datetime, "time"), *args)
  end

  def pyfrozenset(value = UNDEFINED)
    init
    ctor = Core.pygetattr(Core.builtins, "frozenset")
    return Core.pycall(ctor) if value.equal?(UNDEFINED)

    Core.pycall(ctor, value)
  end

  def pyrange(*args)
    init
    Core.pycall(Core.pygetattr(Core.builtins, "range"), *args)
  end

  def pycollist(x)
    init
    return py(x) unless x.is_a?(Array)

    py(collist_from_ruby(x))
  end

  def pyrowlist(x)
    init
    return py(x) unless x.is_a?(Array)

    py(rowlist_from_ruby(x))
  end

  def pylen(obj)
    init
    Core.pylen(obj)
  end

  def pyiter(obj)
    init
    Core.pycall(Core.pygetattr(Core.builtins, "iter"), obj)
  end

  def pynext(iter_obj, default = UNDEFINED)
    init
    next_fn = Core.pygetattr(Core.builtins, "next")
    if default.equal?(UNDEFINED)
      Core.pycall(next_fn, iter_obj)
    else
      Core.pycall(next_fn, iter_obj, default)
    end
  end

  def pydir(obj = UNDEFINED)
    init
    if obj.equal?(UNDEFINED)
      Core.pycall(Core.pygetattr(Core.builtins, "dir"))
    else
      Core.pydir(obj)
    end
  end

  def pytruth(obj)
    init
    Core.pytruth(obj)
  end

  def pyhash(obj)
    init
    Core.pyhash(obj)
  end

  def pycontains(container, item)
    init
    Core.pycontains?(container, item)
  end

  def pyin(item, container)
    pycontains(container, item)
  end

  def pyis(lhs, rhs)
    init
    Core.pyis(lhs, rhs)
  end

  def pyrepr(obj)
    init
    Core.pyrepr(obj)
  end

  def pystr(obj)
    init
    Core.pystr(obj)
  end

  def pyall(iterable)
    init
    PythonCall.pyconvert(Object, Core.pycall(Core.pygetattr(Core.builtins, "all"), iterable))
  end

  def pyany(iterable)
    init
    PythonCall.pyconvert(Object, Core.pycall(Core.pygetattr(Core.builtins, "any"), iterable))
  end

  def pynot(obj)
    !pytruth(obj)
  end

  def pyeval(*args)
    init
    type, code, globals, locals = resolve_pyeval_args(args)
    globals_obj, locals_obj = resolve_eval_locals(globals, locals)
    result = Core.pycall(Core.pygetattr(Core.builtins, "eval"), code, globals_obj, locals_obj)
    type.equal?(Core::Py) ? result : pyconvert(type, result)
  end

  def pycompile(*args)
    init
    compile_args =
      case args.length
      when 1
        [args[0], "<string>", "eval"]
      when 2
        [args[0], args[1], "eval"]
      else
        args
      end
    Core.pycall(Core.pygetattr(Core.builtins, "compile"), *compile_args)
  end

  def pyprint(*args)
    init
    Core.pycall(Core.pygetattr(Core.builtins, "print"), *args)
    nil
  end

  def pyhelp(obj = UNDEFINED)
    init
    help_fn = Core.pygetattr(Core.builtins, "help")
    if obj.equal?(UNDEFINED)
      Core.pycall(help_fn)
    else
      Core.pycall(help_fn, obj)
    end
    nil
  end

  def pyabs(x)
    init
    Core.pyabs(x)
  end

  def pyneg(x)
    init
    Core.pyneg(x)
  end

  def pypos(x)
    init
    Core.pypos(x)
  end

  def pyinv(x)
    init
    Core.pyinv(x)
  end

  def pyindex(x)
    init
    Core.pyindex(x)
  end

  def pyadd(x, y)
    init
    Core.pyadd(x, y)
  end

  def pysub(x, y)
    init
    Core.pysub(x, y)
  end

  def pymul(x, y)
    init
    Core.pymul(x, y)
  end

  def pymatmul(x, y)
    init
    Core.pymatmul(x, y)
  end

  def pyfloordiv(x, y)
    init
    Core.pyfloordiv(x, y)
  end

  def pytruediv(x, y)
    init
    Core.pytruediv(x, y)
  end

  def pymod(x, y)
    init
    Core.pymod(x, y)
  end

  def pydivmod(x, y)
    init
    Core.pydivmod(x, y)
  end

  def pypow(x, y, z = nil)
    init
    Core.pypow(x, y, z)
  end

  def pylshift(x, y)
    init
    Core.pylshift(x, y)
  end

  def pyrshift(x, y)
    init
    Core.pyrshift(x, y)
  end

  def pyand(x, y)
    init
    Core.pyand(x, y)
  end

  def pyxor(x, y)
    init
    Core.pyxor(x, y)
  end

  def pyor(x, y)
    init
    Core.pyor(x, y)
  end

  def pyeq(x, y)
    init
    Core.pyeq(x, y)
  end

  def pyne(x, y)
    init
    Core.pyne(x, y)
  end

  def pyle(x, y)
    init
    Core.pyle(x, y)
  end

  def pylt(x, y)
    init
    Core.pylt(x, y)
  end

  def pyge(x, y)
    init
    Core.pyge(x, y)
  end

  def pygt(x, y)
    init
    Core.pygt(x, y)
  end

  def pyiadd(x, y)
    init
    Core.pyiadd(x, y)
  end

  def pyisub(x, y)
    init
    Core.pyisub(x, y)
  end

  def pyimul(x, y)
    init
    Core.pyimul(x, y)
  end

  def pyimatmul(x, y)
    init
    Core.pyimatmul(x, y)
  end

  def pyifloordiv(x, y)
    init
    Core.pyifloordiv(x, y)
  end

  def pyitruediv(x, y)
    init
    Core.pyitruediv(x, y)
  end

  def pyimod(x, y)
    init
    Core.pyimod(x, y)
  end

  def pyipow(x, y, z = nil)
    init
    Core.pyipow(x, y, z)
  end

  def pyilshift(x, y)
    init
    Core.pyilshift(x, y)
  end

  def pyirshift(x, y)
    init
    Core.pyirshift(x, y)
  end

  def pyiand(x, y)
    init
    Core.pyiand(x, y)
  end

  def pyixor(x, y)
    init
    Core.pyixor(x, y)
  end

  def pyior(x, y)
    init
    Core.pyior(x, y)
  end

  def pyexec(*args)
    init
    schema, code, globals, locals = resolve_pyexec_args(args)
    globals_obj, locals_obj = resolve_eval_locals(globals, locals)
    Core.pycall(Core.pygetattr(Core.builtins, "exec"), code, globals_obj, locals_obj)
    extract_pyexec_result(schema, globals_obj, locals_obj)
  end

  def pyclassmethod(callable, name: nil, doc: nil)
    init
    wrapped = callable.is_a?(Core::Py) ? callable : pyfunc(callable, name: name, doc: doc)
    Core.pycall(Core.pygetattr(Core.builtins, "classmethod"), wrapped)
  end

  def pystaticmethod(callable, name: nil, doc: nil)
    init
    wrapped = callable.is_a?(Core::Py) ? callable : pyfunc(callable, name: name, doc: doc)
    Core.pycall(Core.pygetattr(Core.builtins, "staticmethod"), wrapped)
  end

  def pyproperty(get = nil, set: nil, del: nil, doc: nil)
    init

    kwargs_hash = {}
    kwargs_hash[:fget] = wrap_optional_callback_callable(get) unless get.nil?
    kwargs_hash[:fset] = wrap_optional_callback_callable(set) unless set.nil?
    kwargs_hash[:fdel] = wrap_optional_callback_callable(del) unless del.nil?
    kwargs_hash[:doc] = doc unless doc.nil?

    Core.pycall(Core.pygetattr(Core.builtins, "property"), kwargs(**kwargs_hash))
  end

  def pywith(*args, &block)
    init
    callable, obj, default = resolve_pywith_args(args, block)

    manager = obj.is_a?(Core::Py) ? obj : py(obj)
    manager_type = pytype(manager)
    exit_fn = pygetattr(manager_type, "__exit__")
    enter_fn = pygetattr(manager_type, "__enter__")
    value = Core.pycall(enter_fn, manager)
    exited = false

    begin
      callable.call(value)
    rescue PyException => e
      exited = true
      type_obj = e.t || pybuiltins.None
      value_obj = e.v || pybuiltins.None
      traceback_obj = e.b || pybuiltins.None
      if pytruth(Core.pycall(exit_fn, manager, type_obj, value_obj, traceback_obj))
        default
      else
        raise
      end
    ensure
      unless exited
        Core.pycall(exit_fn, manager, pybuiltins.None, pybuiltins.None, pybuiltins.None)
      end
    end
  end

  def pytable(src, format = :pandas, **opts)
    init

    case format.to_sym
    when :pandas
      pytable_pandas(src, **opts)
    when :columns
      pytable_columns(src)
    when :rows
      pytable_rows(src)
    when :rowdicts
      pytable_rowdicts(src)
    else
      raise ArgumentError, "invalid format"
    end
  end

  def wrap_optional_callback_callable(callable)
    return nil if callable.nil?

    callable.is_a?(Core::Py) ? callable : pyfunc(callable)
  end
  private_class_method :wrap_optional_callback_callable

  def apply_pyfunc_wrap(base, wrap)
    return base if wrap == false

    case wrap
    when nil
      base
    when Array
      if wrap.length == 2
        wrapargs, wrapfunc = wrap
        wrapargs = wrapargs.nil? ? [] : Array(wrapargs)
        apply_pyfunc_wrapper(base, wrapfunc, wrapargs)
      else
        raise TypeError, "pyfunc wrap array form must be [wrapargs, wrapfunc]"
      end
    when Core::Py
      Core.pycall(wrap, base)
    when String
      apply_pyfunc_wrapper(base, wrap, [])
    else
      unless wrap.respond_to?(:call)
        raise TypeError, "pyfunc wrap must be PythonCall::Py, String, callable, false, or nil"
      end

      wrapped = wrap.call(base)
      wrapped.is_a?(Core::Py) ? wrapped : Core.py(wrapped)
    end
  end
  private_class_method :apply_pyfunc_wrap

  def apply_pyfunc_wrapper(base, wrapfunc, wrapargs)
    case wrapfunc
    when Core::Py
      Core.pycall(wrapfunc, base, *wrapargs)
    when String
      wrapper = eval_python_callable(wrapfunc)
      Core.pycall(wrapper, base, *wrapargs)
    else
      unless wrapfunc.respond_to?(:call)
        raise TypeError, "pyfunc wrap pair function must be PythonCall::Py, String, or callable"
      end

      wrapped = wrapfunc.call(base, *wrapargs)
      wrapped.is_a?(Core::Py) ? wrapped : Core.py(wrapped)
    end
  end
  private_class_method :apply_pyfunc_wrapper

  def default_pyfunc_wrap
    @default_pyfunc_wrap ||= eval_python_callable("lambda f: (lambda *args, **kwargs: f(*args, **kwargs))")
  end
  private_class_method :default_pyfunc_wrap

  def eval_python_callable(expr)
    main = Core.pyimport("__main__")
    main_dict = main.__dict__
    Core.pycall(Core.pygetattr(Core.builtins, "eval"), expr, main_dict, main_dict)
  end
  private_class_method :eval_python_callable

  def resolve_eval_locals(globals, locals)
    globals_obj =
      if globals.equal?(UNDEFINED)
        Core.pygetattr(Core.pyimport("__main__"), "__dict__")
      else
        normalize_eval_scope(globals, persistent: true)
      end
    locals_obj =
      if locals.equal?(UNDEFINED) || locals.nil?
        globals_obj
      else
        normalize_eval_scope(locals, persistent: false)
      end
    [globals_obj, locals_obj]
  end
  private_class_method :resolve_eval_locals

  def resolve_pyeval_args(args)
    case args.length
    when 1
      [Core::Py, args[0], UNDEFINED, UNDEFINED]
    when 2
      if conversion_target?(args[0])
        [args[0], args[1], UNDEFINED, UNDEFINED]
      else
        [Core::Py, args[0], args[1], UNDEFINED]
      end
    when 3
      if conversion_target?(args[0])
        [args[0], args[1], args[2], nil]
      else
        [Core::Py, args[0], args[1], args[2]]
      end
    when 4
      [args[0], args[1], args[2], args[3]]
    else
      raise ArgumentError, "pyeval expects code, optional globals/locals, and optional leading return type"
    end
  end
  private_class_method :resolve_pyeval_args

  def resolve_pyexec_args(args)
    case args.length
    when 1
      [nil, args[0], UNDEFINED, UNDEFINED]
    when 2
      if pyexec_output_schema?(args[0])
        [args[0], args[1], UNDEFINED, UNDEFINED]
      else
        [nil, args[0], args[1], UNDEFINED]
      end
    when 3
      if pyexec_output_schema?(args[0])
        [args[0], args[1], args[2], nil]
      else
        [nil, args[0], args[1], args[2]]
      end
    when 4
      [args[0], args[1], args[2], args[3]]
    else
      raise ArgumentError, "pyexec expects code, optional globals/locals, and optional leading output schema"
    end
  end
  private_class_method :resolve_pyexec_args

  def normalize_eval_scope(scope, persistent:)
    case scope
    when Module
      persistent ? module_eval_globals(scope) : pydict({})
    when Hash
      pydict(scope.transform_keys(&:to_s))
    else
      scope
    end
  end
  private_class_method :normalize_eval_scope

  def module_eval_globals(mod)
    @module_eval_globals ||= {}
    @module_eval_globals.fetch(mod.object_id) do
      dict = pydict({})
      pysetitem(dict, "__name__", mod.name || "#<Module:#{mod.object_id}>")
      @module_eval_globals[mod.object_id] = dict
    end
  end
  private_class_method :module_eval_globals

  def conversion_target?(obj)
    obj.is_a?(Class) || obj.is_a?(Module) || obj == :boolean
  end
  private_class_method :conversion_target?

  def pyexec_output_schema?(obj)
    obj.nil? || obj.is_a?(Hash) || obj.is_a?(Array) || obj.is_a?(Symbol)
  end
  private_class_method :pyexec_output_schema?

  def extract_pyexec_result(schema, globals_obj, locals_obj)
    return nil if schema.nil? || schema == NilClass

    scope = locals_obj.equal?(globals_obj) ? globals_obj : locals_obj

    case schema
    when String, Symbol
      pygetitem(scope, schema.to_s)
    when Array
      schema.each_with_object({}) { |name, out| out[name.to_sym] = pygetitem(scope, name.to_s) }
    when Hash
      schema.each_with_object({}) do |(name, type), out|
        value = pygetitem(scope, name.to_s)
        out[name.to_sym] = type.nil? ? value : pyconvert(type, value)
      end
    else
      raise ArgumentError, "invalid pyexec output schema"
    end
  end
  private_class_method :extract_pyexec_result

  def resolve_import_spec(spec)
    case spec
    when Hash
      raise ArgumentError, "pyimport expects a single import mapping" unless spec.length == 1

      module_name, attrs = spec.first
      mod = Core.pyimport(module_name)
      if attrs.is_a?(Array)
        attrs.map { |attr| Core.pygetattr(mod, attr) }
      else
        Core.pygetattr(mod, attrs)
      end
    else
      Core.pyimport(spec)
    end
  end
  private_class_method :resolve_import_spec

  def pyconst_callsite_key
    location = caller_locations(2, 1).first
    path = location.absolute_path || location.path
    [path, location.lineno, location.base_label].freeze
  end
  private_class_method :pyconst_callsite_key

  def resolve_pywith_args(args, block)
    if block
      case args.length
      when 1
        [block, args[0], nil]
      when 2
        [block, args[0], args[1]]
      else
        raise ArgumentError, "pywith with a block expects object and optional default"
      end
    else
      case args.length
      when 2
        [args[0], args[1], nil]
      when 3
        [args[0], args[1], args[2]]
      else
        raise ArgumentError, "pywith expects callable, object, and optional default"
      end
    end
  end
  private_class_method :resolve_pywith_args

  def normalize_table_rows(src)
    unless src.is_a?(Array) && src.all? { |row| row.is_a?(Hash) }
      raise ArgumentError, "pytable rows source must be an Array of Hashes"
    end

    src
  end
  private_class_method :normalize_table_rows

  def normalize_pytype_dict(dict)
    return dict if dict.is_a?(Core::Py)
    return dict.transform_keys(&:to_s) if dict.is_a?(Hash)

    unless dict.respond_to?(:each)
      raise TypeError, "pytype dict must be a Python object, Hash, or iterable of pairs/items"
    end

    dict.each_with_object({}) do |item, out|
      if item.is_a?(Core::Py)
        out[pyconvert(String, pygetattr(item, "__name__"))] = item
      elsif item.is_a?(Array) && item.length == 2
        out[item[0].to_s] = item[1]
      else
        raise TypeError, "pytype iterable items must be [name, value] pairs or Python objects with __name__"
      end
    end
  end
  private_class_method :normalize_pytype_dict

  def normalize_table_columns(src)
    unless src.is_a?(Hash)
      raise ArgumentError, "pytable columns source must be a Hash of column names to Arrays"
    end

    src.transform_keys(&:to_s)
  end
  private_class_method :normalize_table_columns

  def table_rows_to_columns(rows)
    names = rows.each_with_object([]) do |row, out|
      row.each_key do |key|
        name = key.to_s
        out << name unless out.include?(name)
      end
    end

    names.each_with_object({}) do |name, out|
      out[name] = rows.map { |row| row[name] || row[name.to_sym] }
    end
  end
  private_class_method :table_rows_to_columns

  def table_columns_to_rows(columns)
    names = columns.keys
    values = columns.values.map { |column| Array(column) }
    values.transpose.map { |row| names.zip(row).to_h }
  end
  private_class_method :table_columns_to_rows

  def pytable_columns(src)
    columns = src.is_a?(Hash) ? normalize_table_columns(src) : table_rows_to_columns(normalize_table_rows(src))
    pydict(columns.transform_values { |values| Array(values) })
  end
  private_class_method :pytable_columns

  def pytable_rowdicts(src)
    rows = src.is_a?(Array) ? normalize_table_rows(src) : table_columns_to_rows(normalize_table_columns(src))
    pylist(rows.map { |row| row.transform_keys(&:to_s) })
  end
  private_class_method :pytable_rowdicts

  def pytable_rows(src)
    rows = src.is_a?(Array) ? normalize_table_rows(src) : table_columns_to_rows(normalize_table_columns(src))
    names = rows.each_with_object([]) do |row, out|
      row.each_key do |key|
        name = key.to_s
        out << name unless out.include?(name)
      end
    end
    namedtuple = pyimport("collections" => "namedtuple")
    row_type = Core.pycall(namedtuple, "Row", pylist(names))
    pylist(rows.map { |row| Core.pycall(row_type, *names.map { |name| row[name] || row[name.to_sym] }) })
  end
  private_class_method :pytable_rows

  def pytable_pandas(src, **opts)
    columns = src.is_a?(Hash) ? normalize_table_columns(src) : table_rows_to_columns(normalize_table_rows(src))
    pandas = pyimport("pandas")
    Core.pycall(Core.pygetattr(pandas, "DataFrame"), pydict(columns), kwargs(**opts))
  end
  private_class_method :pytable_pandas

  def rowlist_from_ruby(x)
    return x unless x.is_a?(Array)

    x.map { |item| rowlist_from_ruby(item) }
  end
  private_class_method :rowlist_from_ruby

  def collist_from_ruby(x)
    return x unless x.is_a?(Array)
    return [] if x.empty?

    unless x.first.is_a?(Array)
      return x.map { |item| collist_from_ruby(item) }
    end

    width = x.first.length
    unless x.all? { |row| row.is_a?(Array) && row.length == width }
      raise ArgumentError, "pycollist expects a rectangular nested Ruby Array"
    end

    (0...width).map do |col_index|
      column = x.map { |row| row[col_index] }
      collist_from_ruby(column)
    end
  end
  private_class_method :collist_from_ruby
end
