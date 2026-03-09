# PythonCall.rb

An early Ruby implementation of PythonCall-style semantics inspired by `PythonCall.jl`.

## Status

Canonical parity document: [SOURCE_SOURCE_PARITY_AUDIT.md](/Users/mike/Git/pythoncall.rb/PythonCall.rb/SOURCE_SOURCE_PARITY_AUDIT.md)

## Usage

`PythonCall.pyconst { ... }` caches a Python object at that Ruby callsite, which is useful for imports you want to reuse. From there, most Python objects can just be used directly from Ruby with `.call`, normal method sends, and `[]`, and you can convert at the edges with `.to_ruby(Type)`. `PythonCall.pyexpr("...", name: value)` and `PythonCall.pyexecdsl("...", env: state, name: value)` are still there when a Python-shaped expression or statement block is clearer than the wrapper surface, and `PythonCall.pyrb(...)` lets Python operate on a live Ruby object when you want aliasing instead of conversion. For stricter wrapped-host behavior, `PythonCall.pyrbraw(...)` now also has `_rb_any` to hop back to the broad wrapper and `_rb_call_nogil(...)` for the Julia-style raw call path. `PythonCall.pyrbisnull(...)` checks whether a wrapped-host value has been released; released wrappers now surface as `<rb NULL>` / `NULL` instead of leaking registry lookup failures. Positional env hashes still work for normal cases, but `env:` is the reliable Ruby form when the backing env is empty.

If `numpy` is installed in the Python environment that `PythonCall.rb` is using, you can pass a Ruby matrix straight into NumPy and work with the result in a fairly Ruby-native style:

```ruby
require "python_call"

NP = PythonCall.import("numpy")

ruby_matrix = [
  [3.0, 1.0],
  [1.0, 3.0]
]

u, singular_values, vt = NP.linalg.svd(ruby_matrix).to_ruby(Array)

u_ruby = u.to_a
singular_values_ruby = singular_values.copy
vt_ruby = vt.to_a

sigma = NP.diag(singular_values_ruby)
reconstructed = NP.matmul(u_ruby, NP.matmul(sigma, vt_ruby))

p singular_values_ruby
# => [4.000000000000001, 1.9999999999999996]

puts NP.allclose(reconstructed, ruby_matrix).to_ruby(Object)
# => true

typed = PythonCall.pyconvert(
  PythonCall.pyarrayof(Float),
  NP.array.call([1, 2, 3], dtype: NP.int64)
)
grid = PythonCall::PyArray.new(NP.array.call([[1, 2], [3, 4]]))

p typed
# => [1.0, 2.0, 3.0]
puts grid == [[1, 2], [3, 4]]
# => true
```

`.to_ruby(Array)` turns the Python SVD tuple into Ruby multiple assignment, and the NumPy arrays come back as `PyArray` wrappers so you can either keep using them with Python or materialize them with `to_a` or `copy`. The `allclose` check passes the Ruby arrays back into NumPy, and `pyarrayof(Float)` shows the typed Ruby-array conversion path for NumPy ndarrays when you want a real Ruby `Array` instead of a wrapper. Broad `pyconvert(Array, ndarray)` now follows that same dtype-aware `PyArray` path too, so object arrays stay `Py`-typed and temporal arrays keep inline `NumpyDates` values instead of falling back to generic iteration.

Imported Python classes also work naturally from Ruby:

```ruby
require "python_call"

Counter = PythonCall.import("collections").Counter
words = %w[ruby python ruby docs ruby python]

counts = Counter.call(words)

p counts.most_common(2).to_a
# => [["ruby", 3], ["python", 2]]

counts.update(docs: 3)

puts counts["docs"].to_i
# => 4

puts counts.isinstance?(Counter)
# => true
```

In practice that means a Python class object can live in Ruby code the same way any other constructor-like object would: import it once into a Ruby constant, call it, use normal Ruby message sends and `[]`, and convert only at the boundary with helpers like `to_i`, `to_a`, and `to_h`. `PythonCall.from("collections", :Counter)` is also available when that reads better, and nested attrs like `PythonCall.from("pathlib", "Path.cwd")` work too.

The pandas wrapper can also stay column-oriented in a Ruby-natural way, which is closer to what Julia exposes through its table wrapper:

```ruby
require "python_call"

pandas = PythonCall.import("pandas")
df = pandas.DataFrame.call([[1, 2], [3, 4]], columns: ["x", "x"])
df.index.name = "x"

table = PythonCall.pyconvert(PythonCall::PyPandasDataFrame, df)
p table
# => 2x3 PyPandasDataFrame(columns=["x", "x_2", "x_3"])
p table.column_names
# => ["x", "x_2", "x_3"]
p table.to_columns
# => {"x"=>[0, 1], "x_2"=>[1, 3], "x_3"=>[2, 4]}

messy = pandas.DataFrame.call({"kind" => ["ok", 1, nil], "note" => ["x", Float::NAN, nil]})
p PythonCall.pyconvert(PythonCall::PyPandasDataFrame, messy).to_columns
# => {"kind"=>["ok", 1, missing], "note"=>["x", missing, missing]}
```

Typed conversions can still be precise when Ruby needs a real char analogue instead of a 1-character `String`:

```ruby
require "python_call"

Counter = PythonCall.import("collections").Counter

letter_counts = PythonCall.pyconvert(
  PythonCall.pyhashof(PythonCall::Char, Float),
  Counter.call("ababa")
)

p letter_counts
# => {Char("a")=>3.0, Char("b")=>2.0}
```

Binary `bytes` interop also stays Ruby-natural now that raw Ruby strings map directly to Python `bytes` through `pybytes(...)`:

```ruby
require "python_call"

payload = "\x00\xffrb".b
blob = PythonCall.pybytes(payload)

p PythonCall.pyconvert(String, blob).bytes
# => [0, 255, 114, 98]
```

The `ctypes` bridge can also give you either the raw pointer or an explicit Ruby `String` view, depending on the target you ask for:

```ruby
require "python_call"

greeting = PythonCall.pyconvert(
  String,
  PythonCall.pyeval("__import__('ctypes').c_char_p(b'hello')")
)

p greeting.b
# => "hello"
```

Typed tuple targets can also stay Ruby-natural. `pytupletype(..., rest: T)` is the Ruby analogue of Julia's tuple-vararg conversion family:

```ruby
require "python_call"

parts = PythonCall.import("pathlib").PurePosixPath.call("/tmp/demo.txt").parts

p parts.to_ruby(PythonCall.pytupletype(String, rest: String))
# => ["/", "tmp", "demo.txt"]
```

The partial `NumpyDates` analogue is also usable directly when you want to work with numpy-style units on the Ruby side:

```ruby
require "python_call"

numpy = PythonCall.import("numpy")
stamp = PythonCall::NumpyDates::DateTime64.new(
  "2024-01-02 03:04:05.123456",
  :us,
  format: "%Y-%m-%d %H:%M:%S.%N"
)
inline_stamp = PythonCall::NumpyDates::InlineDateTime64[:us].new(
  "2024-01-02 03:04:05.123456",
  format: "%Y-%m-%d %H:%M:%S.%N"
)
calendar = PythonCall.pyconvert(
  PythonCall::NumpyDates::DatesInstant,
  numpy.datetime64.call("2024-01-02", "D")
)
clock = PythonCall.pyconvert(
  PythonCall::NumpyDates::DatesInstant,
  numpy.datetime64.call("2024-01-02T03:04:05", "s")
)
quarter = PythonCall.pyconvert(PythonCall::NumpyDates::Month, numpy.timedelta64.call(3, "M"))
clock_period = PythonCall.pyconvert(
  PythonCall::NumpyDates::DatesPeriod,
  numpy.timedelta64.call(15, "m")
)
fine = PythonCall.pyconvert(PythonCall::NumpyDates::Picosecond, numpy.timedelta64.call(2500, "ps"))
delay = PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Minute.new(15))
timeout = PythonCall.pyconvert(
  PythonCall::NumpyDates::Millisecond,
  PythonCall.pyeval("__import__('datetime').timedelta(seconds=1, microseconds=250000)")
)
inline_second_type = PythonCall.pyrb(PythonCall::NumpyDates::InlineDateTime64)["s", 5]
generic_inline_type = PythonCall.pyrb(PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS])
point_type = PythonCall.pyrb(PythonCall.pynamedtupleof(x: Integer, y: Integer))
timeline = PythonCall::PyArray.new(
  numpy.array.call([numpy.datetime64.call("2024-01-02T03:04:05", "s")])
)
delays = PythonCall.pyconvert(
  PythonCall.pyarraytype(PythonCall::NumpyDates::InlineTimeDelta64[:ms]),
  numpy.array.call([numpy.timedelta64.call(1500, "ms")])
)

p stamp.to_unit(:ms)
# => PythonCall::NumpyDates::DateTime64("2024-01-02T03:04:05+00:00", PythonCall::NumpyDates::MILLISECONDS)
puts stamp.to_i
# => 1704164645123456
p inline_stamp.class
# => PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::MICROSECONDS]
p PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS]
# => PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS]
puts PythonCall::NumpyDates.unit_symbol(stamp)
# => :us
p PythonCall::NumpyDates.unitparam(PythonCall::NumpyDates::InlineDateTime64[:s, 5])
# => ["s", 5]
p PythonCall::NumpyDates.rescale(2001, :ms, :s)
# => [2, 1]
puts calendar.iso8601
# => 2024-01-02
puts clock.strftime("%F %T")
# => 2024-01-02 03:04:05
p quarter
# => PythonCall::NumpyDates::Month(3)
p clock_period
# => PythonCall::NumpyDates::Minute(15)
p fine
# => PythonCall::NumpyDates::Picosecond(2500)
p delay.to_second
# => PythonCall::NumpyDates::Second(900)
p PythonCall::NumpyDates::TimeDelta64.new(1800, [:s, 2])
# => PythonCall::NumpyDates::TimeDelta64(1800, (PythonCall::NumpyDates::SECONDS, 2))
p timeout
# => PythonCall::NumpyDates::Millisecond(1250)
puts timeline[0].class
# => PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::SECONDS]
p [timeline.element_type, timeline.raw_type]
# => [PythonCall::NumpyDates::InlineDateTime64, PythonCall::NumpyDates::InlineDateTime64]
puts numpy.dtype(inline_second_type).name
# => datetime64[5s]
puts numpy.dtype(generic_inline_type).name
# => datetime64
p PythonCall.pyconvert(Array, numpy.dtype(point_type).names)
# => ["x", "y"]
delays[0] = PythonCall::TimeDelta.new(2_000_000)
p delays[0]
# => PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::MILLISECONDS](2000)
generic_delays = PythonCall.pyconvert(
  PythonCall.pyarraytype(PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS]),
  numpy.array.call([numpy.timedelta64.call(1500, "ms")])
)
generic_delays[0] = PythonCall::TimeDelta.new(2_000_000)
p generic_delays[0]
# => PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS](2000)
```

When the Ruby side is clearer than the Python side, `rb(...)` inside `pyexpr` / `pyexecdsl` can splice a real Ruby expression into the DSL. For multi-line host code, `rb do ... end` keeps that splice looking like normal Ruby:

```ruby
require "python_call"

settings = {factor: "2"}
total = PythonCall.pyexpr(<<~RUBY, values: [1, 2, 3], settings: settings)
  begin
    factor = rb(settings.fetch(:factor, "1"))
    grouped = rb do
      values.each_slice(2).map { |first, second| (first.to_i + second.to_i) * Integer(factor) }
    end
    sum(grouped)
  end
RUBY

puts total.to_i
# => 12
```

That keeps the Ruby collection transform in ordinary Ruby syntax, including Kernel conversion calls like `Integer(...)`, numbered block params like `_1`, `begin` / `rescue`, `nil` handling, and active DSL locals like `factor` reading back as ordinary Ruby values inside `rb(...)`, then hands the result straight back to Python for the final computation. Shorter host splices can also use ordinary Ruby block-pass, block-capturing callables, and defaulted/keyword lambdas directly, for example `PythonCall.pyexpr("rb([1, 2, 3].map(&:succ))")`, `PythonCall.pyexpr("rb((->(&blk) { blk.call(3) }).call { _1 * 2 })")`, and `PythonCall.pyexpr("rb((->(x:, y: 1) { x + y }).call(x: 2))")`.

When the whole Python-side computation reads better as Ruby control flow, `pyexpr` also accepts `begin` / `if` / `for` / `while` forms directly and returns the final Python value:

```ruby
require "python_call"

total = PythonCall.pyexpr(<<~RUBY, xs: [1, 2, 3])
  begin
    total = 0
    for value in xs
      total = total + value
    end
    if total > 5
      total
    else
      0
    end
  end
RUBY

puts total.to_i
# => 6
```

`pyexpr` also writes identifier assignment back through `env:` and now accepts `+=`-style updates, so small stateful snippets can stay expression-shaped too:

```ruby
require "python_call"

state = {}
PythonCall.pyexpr(<<~RUBY, env: state)
  begin
    total = 40
    total += 2
  end
RUBY

puts state[:total].to_i
# => 42
```

For comprehension-like transforms, `pyexpr` now has Ruby-native block helpers instead of fake Python syntax, including a lazy `iterfor(...)` form for generator-style pipelines:

```ruby
require "python_call"

total = PythonCall.pyexpr(<<~RUBY, xs: [1, 2, 3, 4])
  sum(iterfor(xs) do |x|
    rb(x.to_i * 10) if x % 2 == 0
  end)
RUBY

puts total.to_i
# => 60
```

The expression DSL also handles Python-style splats cleanly, so Ruby arrays and hashes can feed straight into calls and literals without extra wrapper noise:

```ruby
require "python_call"

highest = PythonCall.pyexpr("max(*numbers)", numbers: [1, 2, 3])
settings = PythonCall.pyexpr("dict(base: 1, **extra)", extra: {docs: 3, ruby: 4})

puts highest.to_i
# => 3

p settings.to_h
# => {"base"=>1, "docs"=>3, "ruby"=>4}
```

When you want the DSL to hand a plain Ruby scalar back immediately, the Ruby-native builtins `rbbool`, `rblen`, `rbhash`, `rbstr`, `rbrepr`, `rbascii`, and `rbbytes` mirror Julia's host-converting `jl*` helpers:

```ruby
require "python_call"

size = PythonCall.pyexpr("rblen [1, 2, 3]")
preview = PythonCall.pyexpr("rbrepr 'café'")
is_list = PythonCall.pyexpr("isinstance [1, 2, 3], list")

puts size
# => 3
puts preview
# => 'café'
puts is_list
# => true
```

Python context managers also lower cleanly into Ruby block syntax:

```ruby
require "python_call"

text = PythonCall.pyexecdsl(<<~RUBY)
  import io
  with io.StringIO("ruby\npython\n") do |f|
    first = f.readline().strip()
    second = f.readline().strip()
    first + " + " + second
  end
RUBY

puts text.to_ruby(String)
# => ruby + python
```

When you want Python to mutate a live Ruby object instead of a converted copy, wrap it explicitly:

```ruby
require "python_call"

matrix = [
  [1, 2],
  [3, 4]
]
py_matrix = PythonCall.pyrb(matrix)

p py_matrix.shape.to_a
# => [2, 2]

puts py_matrix[1, 0].to_i
# => 3

py_matrix[0, 1] = 9
p matrix
# => [[1, 9], [3, 4]]

p py_matrix.reshape(4).to_a
# => [1, 9, 3, 4]
```

Python methods that collide with Ruby names can still stay readable through `pyattr(...)`, which is useful for wrapped live Ruby containers:

```ruby
require "python_call"

numbers = [4, -6, 2, -3, 7, -6, 1]
py_numbers = PythonCall.pyrb(numbers)

py_numbers.extend(PythonCall.pylist([9, -8]))
py_numbers.sort(key: PythonCall.pybuiltins.pyattr("abs"), reverse: true)

p numbers
# => [9, -8, 7, -6, -6, 4, -3, 2, 1]
```

Wrapped Ruby objects also expose Ruby bang methods to Python through `_b` suffixes, so mutating host methods still stay reachable from the Python side:

```ruby
require "python_call"

text = "ruby"
py_text = PythonCall.pyrb(text)

py_text.upcase_b

puts text
# => RUBY
```

Broad wrapped Ruby values also expose a small Julia-style helper layer when that is the most direct fit:

```ruby
require "python_call"

math = PythonCall.pyrb(Math)

puts math.__name__.to_ruby(String)
# => Math

p math._repr_mimebundle_.call.to_h
# => {"text/plain"=>"Math"}
```

Wrapped Ruby objects also participate in Python operators, and the `Py` wrapper now exposes the common arithmetic/bitwise operators directly so that can still read like Ruby:

```ruby
require "python_call"

Point = Struct.new(:x, :y) do
  def +(other)
    self.class.new(x + other.x, y + other.y)
  end
end

sum = (PythonCall.pyrb(Point.new(1, 2)) + PythonCall.pyrb(Point.new(3, 4))).to_ruby(Object)

p [sum.x, sum.y]
# => [4, 6]
```

This is initial scaffolding. The current implementation supports:

- Discovering `libpython` from a Python executable.
- Initializing CPython from Ruby.
- Importing modules and calling Python callables, with Ruby-native convenience aliases `import(...)` and `from(module, *names)` on top of `pyimport(...)`.
- A `Py` wrapper type with explicit conversion through `pyconvert`.
- Runtime metadata helpers (`python_executable_path`, `python_library_path`, `python_library_handle`, `python_version`) plus Julia-style `Py` lifecycle helpers (`pynew`, `pycopy!`, `pydel!`, `PyNULL`, `unsafe_pynext`).
- A Ruby-native `pyconst` helper that approximates Julia `@pyconst` with lazy callsite caching, exact wrapper reuse, and Python string interning.
- A Ruby-native `pyexpr(...)` helper that provides an expression-oriented lowering analogue for part of Julia `@py`, including builtin-name resolution, expression-side assignment and `+=`-style updates with `env:` write-back, operators, expression-side `begin` / `if` / `while` / `for`, parenthesized and bare command calls, Ruby-native comprehension helpers like `listfor` / `tuplefor` / `setfor` / `dictfor` / lazy `iterfor`, Python-style `*args` / `**kwargs` splats in calls and literals, helper commands like `import` / `from` / `rb` / `rbbool` / `rblen` / `rbhash` / `rbstr` / `rbrepr` / `rbascii` / `rbbytes` / `all` / `any` / `callable` / `hasattr` / `isinstance` / `issubclass` / `setattr` / `delattr` / `print` / `help` / `pycompile` / `pyeval` / `pyexec`, unquoted bare-name and dotted-path import forms like `import collections.abc` and `from pathlib, Path.cwd`, attrs/items, slices, short-circuit logic, string interpolation, `__FILE__` / `__LINE__`, literal-string compile caching for the `pycompile` / `pyeval` / `pyexec` helper path, and a broader `rb(...)` / `rb do ... end` host-expression subset covering namespaced constants, `self`, `defined?`, safe navigation `&.`, bare Ruby methods and Kernel conversion calls like `raise` and `Integer(...)`, Ruby `and` / `or`, `if` / `unless` modifiers, `while` / `until` / `for`, `next` / `break` / `redo`, multiple assignment, `begin` / `rescue` / `ensure`, `case`, assignment expressions, hash splats, indexing splats, numbered block params like `_1`, ordinary Ruby block destructuring and `*rest` args, block-capturing lambdas/procs via `&blk`, and `Proc.new { ... }`.
- A Ruby-native `pyexecdsl(...)` helper that provides a statement/block lowering analogue for more of Julia `@py`, including env-backed assignment, attr/item mutation, `if` / `elsif` / `unless`, `while`, `for`, `with(...) do |x| ... end` context-manager lowering, bare statement-form `import` / `from` bindings including unquoted module names, dotted module paths, and dotted imported attrs, `rb(...)` / `rb do ... end` host-expression splices, Ruby-native multi-binding import equivalents, and `del` / `import` / `from` helper commands in Ruby-valid syntax. Use `env:` when you need an explicitly empty backing env hash.
- Ruby-host wrapper helpers (`pyrb`, `pyrbraw`, `pyrbtype`, `pyrbvalue`, `pyrbisnull`, `pyisrb`) for explicit alias-preserving handoff of live Ruby objects into Python, including array-like helpers on wrapped Ruby arrays such as `shape`, `ndim`, `copy`, `reshape`, `to_numpy`, and Python-style tuple indexing, explicit NULL-state checks for released wrappers, plus broad wrapped-host helpers like `__name__`, `_rb_raw`, `_rb_display`, `_rb_help`, `_repr_mimebundle_`, generic operator/reverse-iteration dunders, wrapped-host `_rb_call_nogil(...)`, and stricter raw-wrapper helpers like `_rb_any`.
- Wrapped Ruby type objects now expose a partial `__numpy_dtype__` analogue for the Ruby-side scalar and inline `NumpyDates` types that have honest numpy dtype counterparts.
- Ruby-native `Py` conveniences for natural host-side use, including `to_i`, `to_f`, `to_c`, `to_r`, `to_a`, `to_h`, `isinstance?`, `issubclass?`, `pyattr(...)` for Ruby/Python method-name collisions, multi-index `[]` / `[]=`, Python-forwarding `extend(...)` on wrapped Python containers, common arithmetic/bitwise operators like `+`, `-`, `*`, `/`, `%`, `**`, `<<`, `>>`, `&`, `|`, `^`, unary `+` / `-` / `~`, `abs`, and collection-style hooks such as `each`, `size`, `empty?`, and `include?`.
- Core `py*` helpers (`pytype`, `pyisinstance`, `pyissubclass`, `pylist`, `pydict`, `pyset`, `pyrange`, `pygetattr`/`pysetattr`/`pydelattr`, `pygetitem`/`pysetitem`/`pydelitem`, `pyiter`/`pynext`, `pyeval`/`pyexec`, `pycompile`, `pyprint`, and scalar constructors like `pybool`/`pyint`/`pyfloat`/`pybytes`).
- Wrapper-first conversion defaults for mutable containers (`PyList`, `PyDict`) with expanded mutation/copy/get/delete helper coverage.
- General-key Ruby `Hash` conversion to Python `dict` (not string-keys only).
- Wrapper-first conversion for Python sets (`PySet`) and array/buffer objects (`PyArray`), including expanded set mutation/copy/pop helpers, immutable-`frozenset` guards, and `PyArray` source support for `Py_buffer`, `__array_interface__`, and `__array_struct__`, including Julia-style `__array_interface__` object-data / `None`-data handling.
- `PyArray` scalar codec support for `float16`, complex-half `c4`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex numbers, and scalar numpy `datetime64` / `timedelta64` dtypes including generic `timedelta64`, with direct write-back from Ruby `Float`, `String`, `Array`, `Hash`, `PythonCall::NamedTuple`, `Complex`, `DateTime`, `PythonCall::NumpyDates::DateTime64`, `PythonCall::TimeDelta`, and `PythonCall::NumpyDates::TimeDelta64` values. Zero-dimensional numpy scalar objects now go through that same scalar codec layer before falling back to Python-level extraction.
- `PyArray` layout helpers (`size`, `empty?`, `mutable?`, `pointer`, `element_strides`, `c_contiguous?`, `f_contiguous?`, `contiguous?`, `linear?`) plus internal mixed `int`/`slice` subview support for strided buffer-backed arrays. `linear?` now follows Julia's column-major notion of linear indexing instead of generic contiguity.
- Buffered `PyIO` wrappers with Julia-style line buffering, line and pushback helpers, `position`, `skip`, `fd`, `readpartial` / `sysread` / `syswrite`, byte-count `write` semantics, and finalizer-driven flush/close behavior.
- A closer `pybinaryio` / `pytextio` bridge for wrapped Ruby `IO`, including Julia-style text newline normalization, `read(None)` support, contiguous/writable buffer checks for `readinto`, contiguous-buffer checks for binary `write`, and logical-length `write` return values.
- `PyObjectArray`, `PyObjectVector`, and `PyObjectMatrix` compatibility containers with Julia-style undef-slot behavior on read, `size` / `isassigned?`, and vector `delete_at!`.
- Python `range` conversion to Ruby `StepRange` (canonical) and unit-step `Range` targets.
- Python `namedtuple` preferred conversion to `PythonCall::NamedTuple`, while plain tuples still convert to Ruby `Array`.
- Python `datetime.time` and `datetime.timedelta` preferred conversion to Ruby analogue value types (`PythonCall::TimeOfDay`, `PythonCall::TimeDelta`), plus explicit `datetime.timedelta -> NumpyDates::Microsecond` / `Millisecond` / `Second` / `Nanosecond` targets with Julia-style exactness and overflow checks.
- A Ruby analogue of Julia `Missing` via `PythonCall::Missing` / `PythonCall::MISSING`, including `None`, `NaN`, and `pandas.NA` conversion paths where Julia uses `Missing`.
- Iterable-to-`PythonCall::Pair` conversion for exact two-element inputs.
- Ruby analogue union conversion targets via `PythonCall.pyunion(...)`.
- Partial Julia-style fast-path conversion for exact scalar/range targets.
- Concrete-Python-type keyed `pyconvert` rule caching plus a Ruby analogue of `pyconvert_preferred_type` in `PythonCall::Convert`.
- Broader numeric fallback conversions across Python `bool` / `int` / `float` / `complex` / `fractions.Fraction` values, including exactness checks, arbitrary-precision Python `int` fallback to Ruby `Integer`, `NaN -> nil` for explicit `NilClass` requests, and `NaN -> PythonCall::MISSING` for explicit `PythonCall::Missing` requests.
- `ctypes` simple scalar conversion coverage for integer, float, wide-char, and pointer wrapper values.
- `numpy` scalar conversion coverage for boolean, integer, float, complex, `datetime64`, and `timedelta64` values including generic/NaT `timedelta64`, with a partial Ruby analogue of Julia `NumpyDates` that now includes `DatesInstant` and `DatesPeriod` family targets for standard datetime/timedelta conversions, direct constructors from `Date`, `DateTime`, `TimeDelta`, `NaT` strings, formatted datetime strings, symbolic/unit-constant coercion, public `value` / `unit` / `unit_symbol` / `nan?` helpers, Ruby-natural `to_i` accessors on the temporal value types, inline datetime/timedelta classes, Julia-style `Int64` / `NaT` overflow discipline in the shared arithmetic path with distinct `NumpyDates::OverflowError` / `InexactError`, Julia-style `fldmod`/floor-based unit rescaling and millisecond `DateTime` conversion semantics for sub-millisecond units, unit rescaling, and a Ruby-native period family (`Year` / `Month` / `Week` / `Day` / `Hour` / `Minute` / `Second` / `Millisecond` / `Microsecond` / `Nanosecond` / `Picosecond` / `Femtosecond` / `Attosecond`) for exact `numpy.timedelta64` period conversion.
- Ruby-native typed collection conversion targets via `PythonCall.pyarrayof(...)`, `PythonCall.pysetof(...)`, `PythonCall.pyhashof(...)`, and `PythonCall.pypairof(...)`.
- Ruby-native typed tuple and namedtuple conversion targets via `PythonCall.pytupletype(...)` / `PythonCall.pytupletype(..., rest: T)` and `PythonCall.pynamedtupleof(...)`.
- Ruby-native typed wrapper targets via `PythonCall.pyiterabletype(...)`, `PythonCall.pylisttype(...)`, `PythonCall.pydicttype(...)`, and `PythonCall.pysettype(...)`.
- A Ruby-native typed `PyArray` target family via `PythonCall.pyarraytype(...)`, `PythonCall.pyvectortype(...)`, and `PythonCall.pymatrixtype(...)`, including `T` / `N` / mutability / linearity / raw-type constraints.
- Partial nested typed-target intersection in `pyconvert` rule selection for those Ruby-native target descriptors.
- `PyArray` indexing with multi-dimensional keys, Ruby `Range` slices, and `PythonCall.pyslice(...)`.
- Explicit Python tuple construction with `PythonCall.pytuple(...)`.
- A mutable `CONFIG` object aligned with PythonCall.jl's current config shape.
- Ruby callback bridging via `pyfunc` (positional and keyword arguments).
- Descriptor helpers: `pyclassmethod`, `pystaticmethod`, and `pyproperty`.
- Basic GIL helper (`PythonCall::GIL.with_gil`) and deferred decref draining (`PythonCall::PyGC`).

## Design goal

Stay as close as practical to the `PythonCall.jl` architecture:

- `PythonCall::C` for low-level C API binding and context.
- `PythonCall::Core` for `Py` object behavior and Python operations.
- `PythonCall::Convert` for prioritized conversion rules.
- `PythonCall::Wrap` for mutable wrapper types.

## Current differences from PythonCall.jl

- `PyArray` now supports `Py_buffer`, `__array_interface__`, and `__array_struct__`, plus scalar `float16`, complex-half `c4`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex, and numpy date/time dtypes including generic `timedelta64`, along with stricter Julia-style metadata rejection/fallback behavior for unsupported `__array_interface__` prefixes and unsupported pure `__array_interface__` byte-string / pointer and pure `__array_struct__` byte-string / 16-byte-int cases, and a descriptor-based analogue of Julia's typed `PyArray{T,N,M,L,R}` family via `pyarraytype` / `pyvectortype` / `pymatrixtype`, but it still does not expose Julia's literal parametric aliases or full host-array traits.
- Some advanced slice/index patterns are still limited for indirect buffers and unsupported Python indexing forms, even though mixed `int`/`slice` subviews now work for strided buffer-backed arrays.
- Ruby `Range` slices are translated to Python `slice` objects (`a..b` maps to `slice(a, b+1)` for integer bounds).
- `PythonCall.pytuple(x)` supports PythonCall.jl's iterable form, and Ruby adds an extension `pytuple(a, b, c)` for explicit tuple elements.
- Plain Python tuples still map to Ruby `Array`, but Python namedtuples now prefer a Ruby `PythonCall::NamedTuple` analogue because Ruby has no built-in `Tuple` / `NamedTuple` split.
- Julia `Union{...}` conversion targets surface as `PythonCall.pyunion(...)` in Ruby.
- Julia parametric collection, wrapper, and tuple targets such as `Vector{T}`, `PyList{T}`, `PyDict{K,V}`, `PySet{T}`, `PyIterable{T}`, `Set{T}`, `Dict{K,V}`, `Pair{K,V}`, `Tuple{...}`, and `NamedTuple{...}` surface as Ruby helper descriptors like `PythonCall.pyarrayof(T)`, `PythonCall.pylisttype(T)`, `PythonCall.pydicttype(K, V)`, `PythonCall.pysettype(T)`, `PythonCall.pyiterabletype(T)`, `PythonCall.pyhashof(K, V)`, `PythonCall.pytupletype(...)`, `PythonCall.pytupletype(..., rest: T)`, and `PythonCall.pynamedtupleof(...)`.
- Julia's `pyisjl` / `pyjl*` wrapped-host-value helpers surface in Ruby as `pyisrb` / `pyrb*`, because the wrapped host values are Ruby objects, not Julia values.
- Canonical mutable wrapper conversions now default to `Py`-typed elements/keys/values, which is closer to Julia's `PyList{Py}` / `PyDict{Py,Py}` / `PySet{Py}` defaults than the earlier eager `Object` conversion.
- Julia `Missing` cannot be copied literally, but Ruby now has a dedicated analogue singleton `PythonCall::MISSING` instead of collapsing every missing-value case into `nil`.
- Ruby has no direct equivalent of Julia `Dates.Time` or a built-in unit-typed duration family, so Python `datetime.time` and broad `datetime.timedelta` conversion map to Ruby analogue value types (`PythonCall::TimeOfDay`, `PythonCall::TimeDelta`) even though Ruby now also supports explicit `NumpyDates::Microsecond` / `Millisecond` / `Second` / `Nanosecond` targets for `datetime.timedelta`.
- Ruby now has a partial `PythonCall::NumpyDates` analogue for scalar `numpy.datetime64` / `numpy.timedelta64` conversion and basic `PyArray` dtype integration, and it now also has richer direct constructors, formatted datetime-string parsing, symbolic/unit-constant coercion, inline datetime/timedelta classes, unit rescaling, and a Ruby-native analogue of Julia's `Dates.Year` / `Month` / `Day`-style period family, extended through `Picosecond` / `Femtosecond` / `Attosecond`, for exact `numpy.timedelta64` conversion, but it still lacks Julia's full `NumpyDates` unit family and typed array-dtype family.
- Timezone-aware `datetime.datetime` values are now rejected for `DateTime` conversion, matching Julia's non-lossy conversion rule.
- `pyfunc` now passes raw `Py` arguments by default and supports wrap-pair forms, but its callback/result plumbing still differs materially from PythonCall.jl's `JlWrap`-based implementation.
- Top-level `PythonCall.pycall` uses explicit `PythonCall.kwargs(...)` sentinel for keyword arguments.
- Ruby now has non-macro replacements for part of Julia's macro surface via `pyconst`, `pyexpr`, and partial `pyexecdsl`, including a broader but still partial `rb` host-expression escape as the Ruby analogue of Julia `@jl`, Ruby-view hostification for active DSL locals when broad conversion exists, Ruby-native `rbbool` / `rblen` / `rbhash` / `rbstr` / `rbrepr` / `rbascii` / `rbbytes` helpers plus host-returning builtin forms like `all` / `any` / `callable` / `hasattr` / `isinstance` / `issubclass` / `setattr` / `delattr` / `print` / `help`, Python-style splats in DSL calls/literals, cached literal helper forms for `pycompile` / `pyeval` / `pyexec`, `rb do ... end` multiline host splices, implicit numbered block params like `_1` inside those host splices, ordinary Ruby block-pass, block-capturing lambda/proc params via `&blk`, `Proc.new { ... }`, defaulted/keyword lambda, `**kwrest`, and proc-default forms, Ruby-like block destructuring/rest behavior, and Ruby-native multi-binding / dotted-attr import equivalents, but full `@jl`-style splicing and broader compat integrations are still not implemented.
- GIL/GC behavior is still a minimal bootstrap compared to PythonCall.jl's dedicated `GIL` and queued `GC` subsystems.
