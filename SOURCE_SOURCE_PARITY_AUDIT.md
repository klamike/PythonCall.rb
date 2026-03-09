# PythonCall.rb Parity Source of Truth

Updated: 2026-03-09

## Canonical status

- This is the canonical parity document for `PythonCall.rb`.
- It supersedes `PARITY_BACKLOG.md` and `SOURCE_PARITY_ANALYSIS.md`.
- `README.md` remains a short project summary; parity claims there should stay brief and defer here.

## Scope and method

- Compared `PythonCall.jl/src/**/*`, `PythonCall.jl/pysrc/juliacall/**/*`, and `PythonCall.jl/test/**/*` against `PythonCall.rb/lib/**/*` and `PythonCall.rb/spec/**/*`.
- Used the actual source trees as the source of truth. Historical notes and backlog documents were treated as non-authoritative.
- Derived the export snapshot from `PythonCall.jl/src/API/exports.jl` and the actual Ruby top-level surface.
- Counted the current source trees at:
  - `PythonCall.jl`: `73` Julia source files, `7` `pysrc/juliacall` support files, `14` Julia test files, about `13,678` source LOC and `3,977` test LOC.
- `PythonCall.rb`: `31` Ruby library files and `2` spec files, about `16,120` library LOC and `3,882` spec LOC.
- Verified that `PythonCall.jl/src/C/find_libpython.py` and `PythonCall.rb/lib/python_call/c/find_libpython.py` are byte-for-byte identical.

## Current snapshot

- `122/132` Julia exports now have a same-named top-level Ruby entrypoint or constant.
- `127/132` Julia exports now have either a same-named top-level Ruby entrypoint/constant or an intentional Ruby-native rename.
- The five same-name mismatches beyond the macros are the wrapped-host-value helpers, which Ruby now exposes as `pyisrb`, `pyrb`, `pyrbraw`, `pyrbtype`, and `pyrbvalue` instead of Julia's `pyisjl`, `pyjl`, `pyjlraw`, `pyjltype`, and `pyjlvalue`.
- The only still-missing exported features are the five macro surfaces:
  - `@py`
  - `@pyconst`
  - `@pyconvert`
  - `@pyeval`
  - `@pyexec`
- All `127` non-macro exported features from `PythonCall.jl` are now present in Ruby, but five intentionally use Ruby-native names.
- Julia `@pyconst` now has a Ruby-native non-macro replacement via `PythonCall.pyconst`.
- Julia `@py` now has partial Ruby-native non-macro replacements via `PythonCall.pyexpr` and `PythonCall.pyexecdsl`.
- Latest smoke verification:
  - Command: `bundle exec rspec spec/smoke_spec.rb`
  - Result: `136 examples, 0 failures`

## Executive summary

- `PythonCall.rb` has full non-macro feature coverage, but it no longer has full same-name non-macro export coverage because some Julia-facing names are intentionally renamed for Ruby.
- The remaining gaps are now mostly architectural and behavioral rather than missing features; the remaining naming differences are deliberate Ruby-native surfaces.
- Ruby is materially closer than the original backlog implied:
  - broad top-level API surface is present
  - mutable container wrappers are canonical for broad conversion
  - `Convert` now has concrete-Python-type keyed canonical rule caching, invalidation, a Ruby analogue of `pyconvert_preferred_type`, Julia-style repeated-rule dedup, union targets, typed target descriptors, typed wrapper descriptors, partial nested target intersections, partial fast-path behavior, a Ruby analogue of Julia `Missing`, and large-int fallback
  - Ruby now has a `pyconst` helper that approximates Julia `@pyconst` with lazy callsite caching, exact wrapper reuse, and Python string interning
  - Ruby now has `pyexpr` plus partial `pyexecdsl` DSL helpers that cover a real subset of `PyMacro.jl` lowering: builtin-name precedence, operators, parenthesized and bare command calls, Ruby-native comprehension helpers (`listfor`, `tuplefor`, `setfor`, `dictfor`, and lazy `iterfor` as the generator-style analogue), Python-style `*args` / `**kwargs` splats in calls and literals, a broader but still partial `rb` host-expression escape as the Ruby analogue of Julia `@jl`, including reads from active DSL locals with Ruby-view hostification when broad conversion exists, plus `self`, `defined?`, safe navigation `&.`, bare Ruby methods and Kernel conversion calls like `raise` and `Integer(...)`, Ruby `and`/`or`, `if`/`unless` modifiers, `while`/`until`/`for`, `next`/`break`/`redo`, multiple assignment, `begin`/`rescue`/`ensure`, numbered block params like `_1`, ordinary Ruby block-pass forms like `&:to_i` / `&method(:Integer)`, stabby lambdas like `->(x) { ... }`, block-capturing callable params via `&blk`, `Proc.new { ... }`, defaulted/keyword lambda params, `**kwrest`, and proc defaults, Ruby-native `rbbool` / `rblen` / `rbhash` / `rbstr` / `rbrepr` / `rbascii` / `rbbytes` helpers mirroring Julia's host-converting `jl*` builtins, host-returning builtin forms like `all` / `any` / `callable` / `hasattr` / `isinstance` / `issubclass` / `setattr` / `delattr` / `print` / `help`, multiline `rb do ... end` host splices, attrs/items, slices, short-circuiting, interpolation, caller placeholders, env-backed assignment and Python-side `+=`-style updates, expression-side `begin` / `if` / `while` / `for`, Ruby-valid helper commands for import/from/delete, dotted imported attrs, Ruby-like host-block destructuring/rest semantics, and literal-string compile caching for `pycompile` / `pyeval` / `pyexec`
  - `numpy` simple scalars and scalar `datetime64` / `timedelta64` values now have a partial Ruby-side analogue path, including direct memory reads for the registered plain numeric scalar families and raw temporal payloads instead of always routing through `PyArray`, Ruby `NumpyDates::DatesInstant` and `NumpyDates::DatesPeriod` family targets for standard temporal conversions, generic `timedelta64` / `NaT`, plus a richer direct-construction, `value`/`to_i`, unit-coercion, public `rescale`, `unit`, and `unit_symbol` helpers, Julia-style `Int64` / `NaT` overflow discipline in shared arithmetic, Julia-style `fldmod`/floor-based unit rescaling plus millisecond `DateTime` conversion semantics, closer Julia-style `show`/`inspect` formatting for runtime and inline temporal values including tuple-style scaled-unit display, formatted-string-parsing, explicit `UNBOUND_UNITS` inline temporal types, and Ruby-natural typed temporal `PyArray` writes from both host temporal values and raw generic-inline payloads, plus unit-rescaling and exact period-conversion slice of `NumpyDates`
  - `PyArray` now uses a real `Py_buffer` plus `__array_interface__` and `__array_struct__`, with scalar `float16`, complex-half `c4`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex, and numpy temporal dtype codecs including generic `timedelta64`, internal strided subviews, Julia-style `__array_interface__` object-data / `None`-data handling, stricter Julia-style metadata rejection/fallback for unsupported `__array_interface__` prefixes and unsupported pure `__array_interface__` byte-string / pointer and pure `__array_struct__` byte-string / 16-byte-int cases, basic layout-trait helpers, a Julia-style column-major `linear?` predicate, a descriptor-based analogue of the typed `PyArray` family, broad wrapper element-type inference from dtype including dtype-specific inline temporal classes instead of collapsing all temporal wrappers to the generic runtime class, explicit `PyArray#copy` host materialization that now works correctly for multidimensional wrappers, host-array equality against Ruby arrays and peer `PyArray` wrappers, and array-backed `pyconvert(Array, ...)` / `pyconvert(pyarrayof(...), ...)` paths that now prioritize `PyArray`-style materialization over generic iterable fallback
  - `PyIO` is buffered, closer to Julia semantics, now exposes `skip`, `position`, `fd`, `readpartial` / `sysread` / `syswrite`, `gets` / `each_line` / `getbyte` / `ungetc`, Julia-style line buffering, byte-count `write` behavior, and `PyIO.open` block cleanup that releases the held Python handle
  - the Ruby `pybinaryio` / `pytextio` bridge now matches `src/JlWrap/io.jl` more closely for text newline normalization, `read(None)`, `readinto` buffer validation, binary `write` buffer validation, invalid `whence` rejection, and logical-length `write` results
  - Python `str` conversion now returns UTF-8 Ruby strings instead of binary-encoded buffers
  - Ruby now has an explicit `PythonCall::Char` analogue for Julia `Char`, including exact one-codepoint `pyconvert` behavior for Python `str`
  - host-wrapper / callback support is materially broader
- The largest remaining gaps are:
  - no full `PyMacro` DSL or lowering layer beyond the current `pyexpr` plus partial `pyexecdsl`
  - no full `NumpyDates` subsystem or typed array-dtype family
  - no `pysrc/juliacall`-style Python companion runtime
  - no Julia-style `C` pointer/const/free-threaded support layers
  - no full `Convert` parity for `src/Convert/numpy.jl`
  - no Ruby analogue of Julia's full parametric target lattice from `typeintersect`
  - no full generated typed wrapper family analogous to Julia's exported `PyArray{T,N,M,L,R}` alias matrix, and no typed `PyIO` family
  - no subsystem-level parity test harness comparable to Julia's

## What materially exists now

These are the areas where the Ruby port is already meaningfully closer to the Julia sources than earlier notes suggested.

- `pyimport` supports Julia import shapes in Ruby-native syntax.
- Ruby also now exposes `import(...)` and `from(module, *names)` convenience aliases over `pyimport(...)` for more natural host-side usage.
- `pywith`, `pytable`, `PyIO`, `PyIterable`, `PyTable`, `PyPandasDataFrame`, `pybinaryio`, `pytextio`, `pyisrb`, `pyrb`, `pyrbraw`, `pyrbtype`, `pyrbvalue`, `pyrbisnull`, `PyObjectArray`, `PyObjectVector`, and `PyObjectMatrix` all exist at top level.
- `PyException` is now a real wrapped Python exception object instead of an alias.
- `pyeval` and `pyexec` have typed function forms and persistent globals keyed by Ruby modules.
- `pyconst` now approximates `@pyconst` with lazy callsite caching, explicit `key:` override support, and Python string interning.
- `pyexpr` now provides a real expression-oriented lowering analogue for part of `@py`, including builtin-name precedence, attrs/items, calls with kwargs, Ruby-native comprehension helpers (`listfor`, `tuplefor`, `setfor`, `dictfor`, and lazy `iterfor`), Python-style `*args` / `**kwargs` splats in calls and literals, bare and parenthesized helper-command calls, unquoted bare-name and dotted-path import forms, dotted imported attrs, a broader but still partial `rb` host-expression escape with access to active DSL locals via Ruby-view hostification when broad conversion exists, slice lowering, short-circuit boolean logic, interpolation, `__FILE__` / `__LINE__`, literal-string compile caching for the `pycompile` / `pyeval` / `pyexec` helper path, namespaced constants, `self`, `defined?`, safe navigation `&.`, bare Ruby methods and Kernel conversion calls like `raise` and `Integer(...)`, Ruby `and` / `or`, `if` / `unless` modifiers, `while` / `until` / `for`, `next` / `break` / `redo`, multiple assignment, `begin` / `rescue` / `ensure`, numbered block params like `_1`, ordinary Ruby block-pass forms like `&:to_i` / `&method(:Integer)`, stabby lambdas like `->(x) { ... }`, block-capturing callable params via `&blk`, `Proc.new { ... }`, defaulted/keyword lambda params, `**kwrest`, proc defaults, and `case` / assignment expressions inside `rb(...)` or `rb do ... end`.
- `pyexecdsl` now provides a real statement/block lowering analogue for another `@py` slice, including env-backed assignment, attr/item mutation, `if` / `elsif` / `unless`, `while`, `for`, `with(...) do |x| ... end` context-manager lowering, `rb(...)` / `rb do ... end` host-expression splices, and `del` / `import` / `from` helper commands, plus Ruby-native multi-binding import equivalents through bare statement-form bindings, unquoted module names and dotted module paths, dotted imported attrs, keyword alias imports, positional alias pairs, and Ruby-like host block destructuring/rest semantics inside `rb`.
- `Py` now has Ruby-natural explicit conversion and type-check helpers such as `to_i`, `to_f`, `to_c`, `to_r`, `to_a`, `to_h`, `isinstance?`, and `issubclass?`, plus direct arithmetic/bitwise operator methods (`+`, `-`, `*`, `/`, `%`, `**`, `<<`, `>>`, `&`, `|`, `^`, unary `+` / `-` / `~`, and `abs`), a `pyattr(...)` escape hatch for Ruby/Python method-name collisions, a Python-forwarding `extend(...)` override for container parity, and non-colliding collection hooks such as `each`, `size`, `empty?`, and `include?`, which makes ordinary wrapper usage read more like Ruby and reduces pressure to overuse the DSL.
- `pyexpr` and `pyexecdsl` now accept an explicit `env:` keyword for the backing environment, which is the reliable Ruby form when the env hash is empty and would otherwise be swallowed by Ruby keyword-argument parsing.
- `pytype` accepts iterable method/property definitions in addition to plain hashes.
- `pyfunc` passes raw `Py` arguments by default, supports wrap-pair forms, and restores `PyException` values back into Python error state.
- Unsupported Ruby-to-Python values fall back to wrapped Ruby values instead of hard-failing.
- `Convert` sees extra abstract Python types such as `collections.abc.*`, `numbers.*`, and `io.IOBase`, which is a real step toward Julia's rule-selection strategy.
- `Convert` now covers:
  - rule caching and invalidation
  - concrete-Python-type keyed canonical rule caching
  - a Ruby analogue of `pyconvert_preferred_type`
  - `pyconvert(..., default)`
  - wrapped-Ruby round-tripping
  - exact Python `str -> PythonCall::Char` conversion for one-codepoint Unicode scalars
  - array special names (`<array>`, `<arrayinterface>`, `<arraystruct>`, `<buffer>`)
  - Python `fractions.Fraction`
  - numpy scalar bool / int / uint / float / complex values
  - scalar `numpy.datetime64` / `numpy.timedelta64` via a partial Ruby `NumpyDates` analogue, including a `DatesInstant` family target for `datetime64`
  - `ctypes` integer / float / wide-char / pointer simple scalars, plus Ruby-native `String` targets for `c_char_p` / `c_wchar_p`
  - Python `datetime.date`, `datetime.time`, `datetime.datetime`, `datetime.timedelta`
  - Python namedtuple preference
  - Python range preference
  - iterable-to-`Pair`
  - Ruby analogue `Missing` via `PythonCall::Missing` / `PythonCall::MISSING`
  - large Python `int` fallback to arbitrary-precision Ruby `Integer`
- `PyArray` now uses a real `Py_buffer` plus direct scalar access for `float16`, complex-half `c4`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex, object, pointer, and scalar numpy temporal dtypes including generic `timedelta64`, it has internal strided subview support for mixed `int`/`slice` indexing, Julia-style `__array_interface__` object-data / `None`-data handling plus rejection of unsupported `mask` / non-zero `offset`, unsupported no-prefix / byte-swapped typestrs, and unsupported pure `__array_interface__` byte-string / pointer dtypes, Julia-style fallback from unsupported pure `__array_struct__` byte-string / 16-byte-int cases into `__array_interface__`, basic layout-trait helpers (`pointer`, contiguity, element-strides, mutability, Julia-style column-major linearity), a descriptor-based analogue of the typed `PyArray` family, and it also accepts non-buffer objects that expose `__array_interface__` or `__array_struct__`.
- `PyIO` now has buffered read/write behavior, closer text `tell` restrictions, broader line helpers, `skip`, `position`, `fd`, `readpartial` / `sysread` / `syswrite`, `gets` / `each_line` / `getbyte` / `ungetc`, Julia-style line-buffering behavior, byte-count `write` semantics, finalizer-driven flush/close behavior, and block-form cleanup that releases the held Python handle.
- The `JlWrap` compatibility layer is materially closer now: wrapped Ruby values support `pyconvert(Object, wrapped)`, explicit NULL-state checks via `pyrbisnull` / `_rb_isnull`, Julia-style `<rb NULL>` / `NULL` representation for released wrappers, routed `__setattr__`, Python-correct missing-attribute behavior instead of leaking Ruby callback errors, Python-safe `_b` name translation for Ruby bang methods on getattr/dir/`__name__`, length/containment hooks, generic unary/binary/reverse/comparison/hash operator dunders closer to `any.jl`, broad wrapped-host `__reversed__` support closer to `any.jl`, broader wrapped-host tuple indexing and `_rb_call_nogil(...)` support closer to `any.jl`, broad-wrapper helpers like `__name__`, `_rb_raw`, `_rb_display`, `_rb_help`, and `_repr_mimebundle_`, richer Ruby-IO bridging including text newline normalization, `read(None)`, stricter `readinto` / binary `write` buffer validation, logical-length `write` results, raw-wrapper result propagation, raw `_rb_any` / `_rb_call_nogil(...)` helpers and tuple indexing closer to `raw.jl`, specialized wrapped container/module/type classes, a real wrapped-number hierarchy registered into Python's `numbers` ABCs, a closer wrapped-type slice with explicit type `__getitem__` plus a partial `__numpy_dtype__` analogue for Ruby scalar, typed tuple/namedtuple descriptors, and inline `NumpyDates` types, and a first real wrapped-array slice with `shape`, `ndim`, shape-based truthiness, column-major vector reshape behavior, honest `copy=False` rejection for NumPy export, recursive `copy`, `reshape`, `to_numpy`, and tuple indexing for nested Ruby arrays.

## What must stay different

These are parity-preserving host-language differences. They should remain different even when conceptual behavior matches.

- `Py(x)` cannot be ported literally. Julia uses the type name `Py` as a constructor; Ruby constants are not callable, so `PythonCall.py(x)` must remain the constructor surface while `Py` remains the wrapper class.
- Julia macro syntax cannot be copied literally. Ruby needs method or DSL replacements for `@py`, `@pyeval`, `@pyexec`, `@pyconvert`, and `@pyconst`.
- Julia's `@jl` host-expression escape cannot be copied literally either. Ruby should expose that surface as `rb(...)`, not `jl(...)`, because the spliced host expressions are Ruby expressions.
- Julia's `@jl` variable semantics cannot be copied literally either. When `rb(...)` reads a DSL local that is currently backed by a Python value, Ruby should expose the ordinary Ruby view if broad conversion already exists, because host-side Ruby code like `Integer(factor)` should not have to peel a `Py` wrapper by hand.
- Ruby DSL env passing cannot be copied literally either. Because Ruby can swallow an empty trailing hash into keyword parsing, the explicit `env:` keyword is the correct empty-env surface for `pyexpr` / `pyexecdsl`.
- Julia `Union{...}` syntax cannot be copied literally either. Ruby needs a helper surface such as `PythonCall.pyunion(...)` for composed conversion targets.
- Julia parametric collection, wrapper, and tuple target syntax cannot be copied literally either. Ruby needs helper descriptors such as `PythonCall.pyarrayof(T)`, `PythonCall.pylisttype(T)`, `PythonCall.pydicttype(K, V)`, `PythonCall.pysettype(T)`, `PythonCall.pyiterabletype(T)`, `PythonCall.pyhashof(K, V)`, `PythonCall.pypairof(K, V)`, `PythonCall.pytupletype(...)`, `PythonCall.pytupletype(..., rest: T)`, and `PythonCall.pynamedtupleof(...)`.
- Julia's `typeintersect` behavior over parametric and `UnionAll` targets cannot be copied literally either. Ruby helper descriptors do not form the same type lattice, so dispatcher parity is limited to the Ruby-representable target model.
- Python tuple conversion cannot be 1:1. Julia has native `Tuple` and `NamedTuple` types and Ruby does not, so plain immutable Python tuples need to stay mapped to a Ruby-native representation such as `Array`, while Python namedtuples need a Ruby-side analogue type.
- Julia `Missing` cannot be copied literally. Ruby now has a dedicated analogue singleton `PythonCall::MISSING`; that analogue is the correct long-term shape rather than collapsing every missing-data case into `nil`.
- Julia `Char` cannot be copied literally. Ruby has no native character scalar type, so exact `str -> Char` parity needs a dedicated analogue value type, `PythonCall::Char`.
- Julia `NumpyDates.DatesInstant` cannot be copied literally. Ruby has no first-class `Date | DateTime` union-target syntax, so that family should stay represented as the explicit analogue module `PythonCall::NumpyDates::DatesInstant`.
- Julia `Dates.Time` and unit-typed durations cannot be copied literally. Ruby needs analogue value types for Python `datetime.time` and `datetime.timedelta`, such as `PythonCall::TimeOfDay` and `PythonCall::TimeDelta`.
- Wrapper indexing must stay Ruby-native. Julia wrappers are 1-based because Julia is 1-based; Ruby wrappers should stay 0-based.
- Julia `Pair` and `Tuple` import syntax cannot be copied literally. `pyimport(m => k)` and `pyimport(m => (k1, k2))` need Ruby-native `Hash` and `Array` forms.
- `pytable` cannot be a literal `Tables.jl` port. Ruby needs Ruby-native table inputs such as `Hash` of columns and `Array<Hash>` of rows.
- Julia's `pyjl*` wrappers cannot keep their literal names in Ruby. The wrapped host values are Ruby objects, so the correct public surface is `pyisrb` / `pyrb` / `pyrbraw` / `pyrbtype` / `pyrbvalue`.
- A Python-facing host-runtime package, if added, cannot be a literal `juliacall` port. It would need Ruby-specific naming and packaging even if it serves a similar role.

## What is not implemented yet

### Entire missing or still-mostly-missing subsystems

- `src/PyMacro/PyMacro.jl`: Ruby now has `pyexpr` plus partial `pyexecdsl`, including a broader but still partial `rb` host-expression analogue for Julia `@jl` with access to active DSL locals via Ruby-view hostification when broad conversion exists, plus `self`, `defined?`, safe navigation `&.`, bare Ruby methods and Kernel conversion calls like `raise` and `Integer(...)`, Ruby `and`/`or`, `if`/`unless` modifiers, `while`/`until`/`for`, `next`/`break`/`redo`, multiple assignment, `begin`/`rescue`/`ensure`, numbered block params like `_1`, ordinary Ruby block-pass forms like `&:to_i` / `&method(:Integer)`, stabby lambdas like `->(x) { ... }`, block-capturing callable params via `&blk`, `Proc.new { ... }`, defaulted/keyword lambda params, `**kwrest`, and proc defaults, Ruby-native comprehension helpers (`listfor`, `tuplefor`, `setfor`, `dictfor`, and lazy `iterfor`), Python-style `*args` / `**kwargs` splats in calls and literals, Ruby-native `rbbool` / `rblen` / `rbhash` / `rbstr` / `rbrepr` / `rbascii` / `rbbytes` helpers mirroring Julia's host-converting `jl*` builtins, host-returning builtin forms like `all` / `any` / `callable` / `hasattr` / `isinstance` / `issubclass` / `setattr` / `delattr` / `print` / `help`, `rb do ... end` multiline host splices, expression-side identifier/attr/item assignment plus Python-side `+=`-style updates with `env:` write-back, expression-side `begin` / `if` / `while` / `for`, `with(...) do |x| ... end` context-manager lowering, literal-string helper caching for `pycompile` / `pyeval` / `pyexec`, and Ruby-native import syntax equivalents including unquoted module names, dotted module paths, dotted imported attrs, and multi-binding imports, plus Ruby-like block destructuring/rest semantics inside the host splice, but it still lacks full Julia-style `@jl` splicing and the rest of the subsystem.
- Most of `src/Compat/*.jl`: no Ruby equivalent for GUI event-loop integration, IPython integration, multimedia display hooks, or serialization hooks.
- `src/Core/juliacall.jl` plus `pysrc/juliacall/*`: no shipped Python-side companion runtime analogous to Julia's `juliacall` package.
- `src/C/consts.jl`, `src/C/pointers.jl`, and `src/C/extras.jl`: no Ruby equivalents for Python C struct definitions, slot constants, pointer helpers, free-threaded layout switching, or `PyOS_InputHook` helpers.
- `src/Utils/Utils.jl`: no centralized Ruby utility layer for union explosion, bounded type promotion, MIME discovery, or `StaticString`.

### Missing exported or public-facing functionality

- No literal Ruby macro syntax for `@pyconst` from `src/Core/pyconst_macro.jl`; Ruby now has a non-macro `pyconst` helper instead.
- No Ruby equivalents for `event_loop_on`, `event_loop_off`, or `fix_qt_plugin_path`.

### Missing source behavior behind present names

- `pyeval` and `pyexec` have function forms, and `pyexpr` now has literal-string helper caching for `pycompile` / `pyeval` / `pyexec`, but the full macro-generated caching path and Julia-module-scoped macro semantics from `src/Core/builtins.jl` are not ported.
- `pyexpr` / `pyexecdsl` exist, but much of `src/PyMacro/PyMacro.jl` is still not ported: Ruby now covers expressions plus basic assignment/control-flow lowering, including expression-side identifier/attr/item assignment plus Python-side `+=`-style updates with `env:` write-back, expression-side `begin` / `if` / `while` / `for`, `with(...) do |x| ... end` context-manager lowering, bare and parenthesized helper-command calls, Ruby-native comprehension helpers (`listfor`, `tuplefor`, `setfor`, `dictfor`, and lazy `iterfor`), Python-style `*args` / `**kwargs` splats in calls and literals, a broader but still partial `rb` host-expression escape including `rb do ... end`, reads from active DSL locals via Ruby-view hostification when broad conversion exists, `self`, `defined?`, safe navigation `&.`, bare Ruby methods like `raise`, Kernel conversion calls like `Integer(...)`, Ruby `and`/`or`, `if`/`unless` modifiers, `while`/`until`/`for`, `next`/`break`/`redo`, multiple assignment, `begin`/`rescue`/`ensure`, numbered block params like `_1`, ordinary Ruby block-pass forms like `&:to_i` / `&method(:Integer)`, stabby lambdas like `->(x) { ... }`, block-capturing callable params via `&blk`, `Proc.new { ... }`, defaulted/keyword lambda params, `**kwrest`, proc defaults, Ruby-native `rbbool` / `rblen` / `rbhash` / `rbstr` / `rbrepr` / `rbascii` / `rbbytes` host-converting helpers, host-returning builtin forms like `all` / `any` / `callable` / `hasattr` / `isinstance` / `issubclass` / `setattr` / `delattr` / `print` / `help`, Ruby-like block destructuring/rest semantics and `case` expressions inside that host splice, literal-string compile caching for the helper forms, and Ruby-native import/delete equivalents including bare module names, dotted module paths, and dotted imported attrs, but not full `@jl`-style splicing or the remaining macro-only lowering semantics.
- `pyconvert` exists, but the Julia rule-engine features from `src/Convert/pyconvert.jl` that are still not ported include:
  - `@pyconvert`
- `pyconvert` now has a partial equivalent for `src/Convert/numpy.jl`, and registered plain numeric numpy scalars plus temporal raw payloads now use direct memory reads before the narrower `PyArray`-based fallbacks; Ruby still lacks Julia's full direct `PySimpleObject_GetValue` extraction path for richer/custom scalar layouts and parts of the fuller typed `NumpyDates` family.
- Ruby now has helper descriptors for a typed `PyArray` analogue (`pyarraytype`, `pyvectortype`, `pymatrixtype`), but it still has no literal equivalent of Julia's generated exported `PyArray{T,N,M,L,R}` alias family from `src/Wrap/PyArray.jl` and `src/API/types.jl`.
- `PyObjectArray` still has no Ruby equivalent of Julia's Python-buffer-backed object array implementation from `src/JlWrap/objectarray.jl` and `src/API/types.jl`, although it now mirrors more of Julia's host-side undef and assignment semantics.
- The Ruby test suite still has no subsystem equivalents for:
  - `test/C.jl`
  - `test/Compat.jl`
  - `test/Convert.jl`
  - `test/Core.jl`
  - `test/GC.jl`
  - `test/GIL.jl`
  - `test/JlWrap.jl`
  - `test/NumpyDates.jl`
  - `test/PyMacro.jl`
  - `test/Utils.jl`
  - `test/Wrap.jl`

## What is implemented but still incorrect or inconsistent

1. `PyException` is now real, but still not a full port.
   Ruby has wrapped Python exception objects with `t`, `v`, `b`, and formatted traceback extraction, but it still lacks Julia's full `showerror` / stacktrace integration and lazy-normalization semantics.

2. `Convert.pyconvert` is closer, but still not a port.
   The Ruby port now has cache invalidation, concrete-Python-type keyed canonical rule caching, a Ruby analogue of `pyconvert_preferred_type`, Julia-style repeated-rule dedup, wrapped-Ruby round-tripping, default-result support, Julia-style helper/result methods (`pyconvert_tryconvert`, `pyconvert_result`, `pyconvert_isunconverted`, `pyconvertarg`), extra-type-aware rule selection including array special names, narrower bound-target dispatch for broad requests, a Ruby-native `PythonCall.pyunion(...)` analogue with union-valued rule explosion, partial Julia-style fast-path conversion for exact scalar/range targets, a substantially broader slice of Julia's numeric fallback rule family including arbitrary-precision Python `int` fallback, a Ruby analogue of Julia `Missing` via `PythonCall::Missing` / `PythonCall::MISSING` including `pandas.NA` handling, Ruby-native typed target descriptors for `Array` / `Set` / `Hash` / `Pair` / tuple / namedtuple conversions including tuple-vararg tails via `PythonCall.pytupletype(..., rest: T)`, Ruby-native typed wrapper target descriptors for `PyIterable` / `PyList` / `PyDict` / `PySet` / `PyArray`, partial nested intersections for those descriptors, array-backed `Array` conversion that now routes through the `PyArray` rule family ahead of generic iterable fallback, a real `builtins:range` conversion path via `StepRange` / `Range`, iterable-to-`Pair` conversion, Ruby analogue value targets for Python `datetime.time` / `timedelta`, explicit Julia-style period targets for Python `datetime.timedelta` via `NumpyDates::Microsecond` / `Millisecond` / `Second` / `Nanosecond`, partial numpy scalar and scalar `datetime64` / `timedelta64` support via `PythonCall::NumpyDates` including generic `timedelta64` / `NaT`, raw-Ruby-string `pybytes(...)` construction through `PyBytes_FromStringAndSize` instead of Python's text-oriented `bytes(str)` path, and aware-datetime rejection for `DateTime`. The remaining `Convert` gaps are now mostly broader rule coverage and Ruby-vs-Julia target-model differences rather than dispatcher mechanics.

3. `pyconvert` target matching is now source-portable for Ruby-representable targets, but Ruby cannot reproduce Julia's full target lattice.
   Broad requests now use canonical rules cached by concrete Python type, pass narrower effective targets into matching rules, preserve broader same-converter fallback rules the way `pyconvert.jl` does, support a Ruby-side union analogue for requested targets, and default canonical mutable wrappers closer to Julia's `Py`-typed behavior. The remaining mismatch is that Ruby helper descriptors cannot express Julia's full parametric / `UnionAll` target family, so some `typeintersect` cases remain necessarily host-limited.

4. `Core::Py` is still not a source-level port of `src/Core/Py.jl`.
   Ruby now exposes `pynew`, `pycopy!`, `pydel!`, `PyNULL`, `pyisnull`, `getptr`, and `unsafe_pynext`, and Python `str` conversion now returns UTF-8 Ruby strings instead of binary buffers, but it still lacks Julia's pointer recycling strategy, display/docs integrations, and broader `Py` protocol surface.

5. `PyArray` is materially closer, but still not Julia's design.
   Ruby now uses `PyObject_GetBuffer`, `__array_interface__`, and `__array_struct__`, it now handles scalar `float16`, complex-half `c4`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex, and scalar numpy `datetime64` / `timedelta64` dtypes including generic `timedelta64` with direct write-back, it now carries dtype-specific inline temporal raw/element types instead of collapsing all temporal wrappers to generic runtime classes, it now has Julia-style rejection/fallback behavior for unsupported `__array_interface__` prefixes, unsupported pure `__array_interface__` byte-string / pointer dtypes, and unsupported pure `__array_struct__` byte-string / 16-byte-int cases, it now has internal strided subviews plus basic layout-trait helpers, explicit `copy`-style host materialization on the wrapper with fixed multidimensional behavior, host-array equality against Ruby arrays and peer wrappers, and it now has a descriptor-based analogue of Julia's typed `PyArray` family with `T` / `N` / mutability / linearity / raw-type constraints. It still lacks Julia's literal parametric alias family, many other dtype cases, and Julia's fuller pointer-level mutability/layout model.

6. `PyIO` is buffered, but still not a port of `src/Wrap/PyIO.jl`.
   Ruby covers `read`, `write`, `flush`, `close`, `seek`, `skip`, `position`, `fd`, `readpartial`, `sysread`, `syswrite`, line iteration/pushback helpers, and line buffering, and `write` now counts bytes the way Julia does, but it does not implement the full host-`IO` contract or Julia's exact ownership and `unsafe_read`/`unsafe_write` semantics.

7. `PyIterable`, `PyList`, `PyDict`, and `PySet` are materially closer to `src/Wrap/*.jl` than before.
   Ruby now has Julia-like `Py` defaults for canonical wrapper conversion plus Ruby-native typed wrapper target descriptors, and covers most of the basic mutation/copy/get/delete/pop surface. They still are not source-level ports, because parametric wrapper syntax is replaced with helper descriptors, `PyIO` still has no typed stack, and large parts of the host-collection protocol are still missing. `PyTable` remains thin, and `PyPandasDataFrame` is now somewhat closer to Julia through column-oriented access helpers plus Julia-style mixed/object-column hostification and `missing` normalization, but it is still far from a real Tables.jl analogue.

8. `RubyWrap` is not a source-level port of `src/JlWrap/*.jl`.
  Julia builds C-backed Python extension types with weakrefs, buffer hooks, serialization hooks, structured method registration, and real host-array buffer/array metadata. Ruby generates Python helper classes at runtime and routes everything through Ruby object registries and callback trampolines. Wrapped Ruby arrays now have a partial `array.jl` analogue (`shape`, `ndim`, shape-based truthiness, column-major vector reshape behavior, honest `copy=False` rejection for NumPy export, recursive `copy`, `reshape`, `to_numpy`, tuple indexing), wrapped raw values have a closer `raw.jl` analogue (`_rb_any`, `_rb_call_nogil`, tuple indexing), broad wrapped values have a closer `any.jl` analogue (`__name__`, `_rb_raw`, `_rb_display`, `_rb_help`, `_repr_mimebundle_`, generic operator dunders, and `__reversed__`), and wrapped Ruby types now have a partial `type.jl` analogue via `__numpy_dtype__` including structured dtype synthesis for typed tuple/namedtuple descriptors, but Ruby still has no true `__array_interface__` / buffer-backed host-array path and no Julia-style parametric type layer.

9. `PyObjectArray`, `PyObjectVector`, and `PyObjectMatrix` are closer, but still not a port.
   Ruby now has Julia-style undef-slot reads via `UndefRefError`, `size`, `isassigned?`, and vector `delete_at!`, but Julia still stores raw object pointers in a buffer-protocol-aware host array while Ruby stores nested Ruby arrays of `Py` values with no buffer protocol.

10. `pyfunc` / `pyclassmethod` / `pystaticmethod` / `pyproperty` exist, but their implementation differs materially from `src/JlWrap/callback.jl`.
    Ruby uses `PyCFunction_NewEx` plus a wrapper layer; Julia routes callback values through the `JlWrap` type hierarchy and companion `juliacall` runtime.

11. `pytable` is only a partial analogue of `src/Compat/tables.jl`.
    Ruby handles ad hoc hashes and row arrays, but there is no general table protocol equivalent to `Tables.jl`.

12. `C::Context` is only the bootstrap subset of `src/C/context.jl`.
    It handles executable discovery, library loading, initialization, and basic runtime metadata exposure, but it still omits embedded-runtime handling, selector tokens like `@CondaPkg` and `@PyCall`, free-threaded detection, and fixed-thread execution support.

## Subsystem summary

| Julia subsystem | Ruby analogue | Status | Notes |
| --- | --- | --- | --- |
| `C` | `lib/python_call/c.rb`, `c/api.rb`, `c/context.rb`, `c/find_libpython.py` | Partial | `find_libpython.py` still matches, and more direct C API calls are now used. Ruby now exposes basic runtime metadata helpers, but it still lacks Julia's `consts.jl`, `pointers.jl`, `extras.jl`, embedded-runtime handling, and free-threaded handling. |
| `GIL` | `lib/python_call/gil.rb` | Minimal | Ruby exposes `with_gil`; Julia exposes more lock/unlock machinery and macro forms. |
| `GC` | `lib/python_call/py_gc.rb`, `Core::Py` finalizer | Minimal | Ruby has a deferred decref queue, not Julia's full GC hook integration. |
| `Core` | `lib/python_call.rb`, `core.rb`, `core/py.rb` | Partial+ | The surface is now broad, but several same-named APIs are still narrower than Julia's. |
| `Convert` | `lib/python_call/convert.rb` | Partial+ | Ruby now has concrete-Python-type keyed canonical rule caching, cache invalidation, a Ruby analogue of `pyconvert_preferred_type`, Julia-style repeated-rule dedup, wrapped-Ruby round-tripping, default-result support, Julia-style convert helper/result methods, more Julia-like array special-name handling, narrower bound-target rule dispatch, a Ruby analogue of Julia `Missing`, a Ruby-native union-target analogue with rule explosion, Ruby-native typed wrapper descriptors for `PyIterable` / `PyList` / `PyDict` / `PySet` / `PyArray`, partial nested typed-target intersections, and partial exact-target fast-path conversion. The remaining gaps are broader rule coverage and the fact that Ruby does not have Julia's full parametric target lattice. |
| `Wrap` | `lib/python_call/wrap/*.rb` | Partial+ | Ruby now exports the same wrapper family names, `PyArray` handles `Py_buffer`, `__array_interface__`, `__array_struct__`, scalar `float16`, complex-half `c4`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex, scalar numpy temporal dtypes including generic `timedelta64`, internal strided subviews, basic layout traits, a Julia-style column-major `linear?` predicate, stricter Julia-style metadata rejection/fallback behavior, and a descriptor-based typed family analogue, and `PyIO` is buffered with `skip` / `position` / `fd`, `readpartial` / `sysread` / `syswrite`, line/pushback helpers, Julia-style line buffering, byte-count writes, and block cleanup that releases the held Python handle, but several wrappers still remain narrower or architecturally different from Julia's ports. |
| `JlWrap` | `callback.rb`, `ruby_wrap.rb`, `py_object_array.rb` | Partial+ | Ruby now has richer wrapped-value/raw/IO behavior, wrapped-value conversion parity, specialized wrapped container/module/type/number classes, Python-`numbers` registrations, a closer `pybinaryio` / `pytextio` bridge for newline normalization and buffer validation, and a partial wrapped-array slice with `shape`, `ndim`, shape-based truthiness, column-major vector reshape behavior, honest `copy=False` rejection for NumPy export, recursive `copy`, `reshape`, `to_numpy`, and tuple indexing, but it still is not a full port of Julia's wrapped array/type/error internals. |
| `PyMacro` | `lib/python_call/py_expr.rb`, `lib/python_call.rb` | Partial | Ruby now has `pyexpr` plus partial `pyexecdsl`, including broader but still partial `rb` host splicing as the Ruby analogue of Julia `@jl`, Ruby-native comprehension helpers (`listfor`, `tuplefor`, `setfor`, `dictfor`, and lazy `iterfor`), Python-style `*args` / `**kwargs` splats in calls and literals, Ruby-native `rbbool` / `rblen` / `rbhash` / `rbstr` / `rbrepr` / `rbascii` / `rbbytes` helpers plus host-returning builtin forms like `all` / `any` / `callable` / `hasattr` / `isinstance` / `issubclass` / `setattr` / `delattr` / `print` / `help`, expression-side identifier/attr/item assignment plus Python-side `+=`-style updates with `env:` write-back, expression-side `begin` / `if` / `while` / `for`, `rb do ... end` multiline host splices with access to active DSL locals via Ruby-view hostification when broad conversion exists, plus `self`, `defined?`, safe navigation `&.`, bare Ruby methods and Kernel conversion calls like `raise` and `Integer(...)`, Ruby `and`/`or`, `if`/`unless` modifiers, `while`/`until`/`for`, `next`/`break`/`redo`, multiple assignment, `begin`/`rescue`/`ensure`, numbered block params like `_1`, ordinary Ruby block-pass forms like `&:to_i` / `&method(:Integer)`, stabby lambdas like `->(x) { ... }`, block-capturing callable params via `&blk`, `Proc.new { ... }`, `with(...) do |x| ... end` context-manager lowering, unquoted bare-name and dotted-path import forms, dotted imported attrs, Ruby-like host block destructuring/rest semantics, and literal helper caching, but not the full statement/macro subsystem. |
| `Compat` | partial in `pytable` | Partial | `pytable` exists, but the rest of Julia's compat layers are absent. |
| `Utils` | none | Missing | Ruby currently inlines or omits these helpers. |
| `NumpyDates` | `lib/python_call/numpy_dates.rb` | Partial | Ruby now has runtime `DateTime64` / `TimeDelta64` analogue types plus a `DatesInstant` family module and inline datetime/timedelta classes for numpy scalar conversion, including unit constants/coercion, public `rescale`, `unit`, and `unit_symbol` helpers, and formatted datetime-string parsing, but it still lacks Julia's full unit helpers and broader array integration. |

## Source-to-source matrix

Status legend:

- `Same`: source is effectively ported or identical.
- `Partial`: an analogue exists but is narrower or architecturally different.
- `Minimal`: only a thin compatibility layer exists.
- `Missing`: no meaningful source analogue exists yet.

### Root and API

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/PythonCall.jl` | `lib/python_call.rb` | Partial | Both are root loaders, but Ruby still lacks full equivalents of `Utils`, full `PyMacro`, and full `Compat`, and its new `NumpyDates` analogue is still only partial. |
| `src/API/API.jl` | `lib/python_call/version.rb`, `lib/python_call.rb` | Partial | Versioning and root API exist, but not as a separate API module with the same split. |
| `src/API/exports.jl` | `lib/python_call.rb`, top-level classes in `lib/python_call/**/*.rb` | Partial | Ruby has all `127` non-macro exported features, but five intentionally use Ruby-native names (`pyisrb` / `pyrb*`) instead of Julia's `pyisjl` / `pyjl*`; literal macro exports are not present, although `@pyconst` now has a Ruby-native `pyconst` replacement and `@py` now has partial non-macro `pyexpr` / `pyexecdsl` analogues. |
| `src/API/functions.jl` | `lib/python_call.rb` | Partial | Public Python operations and runtime metadata helpers are now present, but compat/event-loop APIs are still absent. |
| `src/API/macros.jl` | `lib/python_call.rb`, `lib/python_call/py_expr.rb` | Partial | Ruby has no literal macro layer, but it does have non-macro replacements for part of that surface via `pyexpr`, `pyexecdsl`, `pyconst`, `pyeval`, `pyexec`, and `pyconvert`. |
| `src/API/publics.jl` | `lib/python_call.rb` | Partial | Ruby now exposes `CONFIG`, runtime metadata, and several `Py` lifecycle helpers, but it still has no equivalent `public` file and lacks the compat/event-loop exports. |
| `src/API/types.jl` | `lib/python_call/core/py.rb`, `lib/python_call/core.rb`, `lib/python_call/wrap/*.rb`, `lib/python_call/py_object_array.rb` | Partial | Same wrapper names exist, and `PyObjectArray` now has closer undef/assignment semantics, but Ruby still lacks Julia's parametric wrapper/type hierarchy and buffer-backed `PyObjectArray`. |

### C

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/C/C.jl` | `lib/python_call/c.rb` | Partial | Namespace/bootstrap only. |
| `src/C/api.jl` | `lib/python_call/c/api.rb` | Partial | Ruby binds a working subset of C symbols, but not the same pointer API surface. |
| `src/C/consts.jl` | none | Missing | No Ruby equivalent for CPython slot constants, structs, and enum definitions. |
| `src/C/context.jl` | `lib/python_call/c/context.rb` | Partial | Ruby bootstraps CPython, but omits selector tokens, embedded mode, free-threaded mode, metadata helpers, and fixed-thread execution. |
| `src/C/extras.jl` | none | Missing | No Ruby equivalent for `@ft`, `PyOS_*InputHook`, or C slot helpers. |
| `src/C/pointers.jl` | none | Missing | No Ruby equivalent for Julia's cached C pointer table. |
| `src/C/find_libpython.py` | `lib/python_call/c/find_libpython.py` | Same | Identical file. |

### GIL and GC

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/GIL/GIL.jl` | `lib/python_call/gil.rb` | Partial | Ruby now has `with_gil` plus a `without_gil` save-thread path when the CPython symbols are available; Julia still has broader unlock/macros support. |
| `src/GC/GC.jl` | `lib/python_call/py_gc.rb`, `lib/python_call/core/py.rb` | Partial | Ruby has a deferred decref queue, but not Julia's `gc`, hook reattachment, or immediate GIL-aware free path. |

### Core

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/Core/Core.jl` | `lib/python_call/core.rb`, `lib/python_call/core/py.rb`, `lib/python_call.rb` | Partial | Ruby collapses multiple Julia core files into a smaller runtime. |
| `src/Core/Py.jl` | `lib/python_call/core/py.rb`, `lib/python_call/core.rb`, `lib/python_call.rb` | Partial | Wrapper and core lifecycle helpers now exist, but display/docs integrations and pointer-cache semantics do not. |
| `src/Core/builtins.jl` | `lib/python_call/core.rb`, `lib/python_call.rb` | Partial | Broad helper coverage exists, including `unsafe_pynext`, but not the same internal helper depth or macro support. |
| `src/Core/config.jl` | `lib/python_call.rb` | Partial | Ruby now has a matching config object shape, but the compat features that use it are still mostly missing. |
| `src/Core/consts.jl` | none | Missing | No cached builtins/module/attr initialization tables. |
| `src/Core/err.jl` | `lib/python_call/core.rb` | Partial | `PyException` exists, but not Julia's display and traceback integration. |
| `src/Core/juliacall.jl` | none | Missing | No shipped Ruby-side Python companion module analogous to `juliacall`. |
| `src/Core/pyconst_macro.jl` | `lib/python_call.rb`, `lib/python_call/core.rb`, `lib/python_call/c/api.rb` | Partial | Ruby now has a `pyconst` helper with lazy callsite caching, explicit `key:` overrides, exact wrapper reuse, and Python string interning, but it still has no literal macro syntax or local hidden-slot lowering. |
| `src/Core/stdlib.jl` | none | Missing | No Ruby equivalent of Julia's stdlib object initialization layer. |

### Convert

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/Convert/Convert.jl` | `lib/python_call/convert.rb` | Partial | A conversion subsystem exists, but it is not split or initialized the same way. |
| `src/Convert/pyconvert.jl` | `lib/python_call/convert.rb` | Partial | Ruby now has the helper/result API surface, concrete-Python-type keyed canonical rule caching, a Ruby analogue of `pyconvert_preferred_type`, Julia-style repeated-rule dedup, narrower bound-target rule dispatch, a Ruby-native union-target analogue with union rule explosion, partial nested typed-target intersections, partial exact-target fast-path conversion, typed wrapper target descriptors for `PyIterable` / `PyList` / `PyDict` / `PySet` / `PyArray`, and rule registration/caching. The remaining differences are mostly Ruby's narrower target-type model rather than missing selector mechanics. |
| `src/Convert/rules.jl` | `lib/python_call/convert.rb`, `lib/python_call/char.rb`, `lib/python_call/pair.rb`, `lib/python_call/step_range.rb`, `lib/python_call/named_tuple.rb`, `lib/python_call/time_of_day.rb`, `lib/python_call/time_delta.rb` | Partial | Ruby now covers core scalar/container rules, a substantial part of Julia's numeric fallback family including arbitrary-precision Python `int` fallback, an explicit Ruby `PythonCall::Char` analogue for exact one-codepoint `str` conversion, Ruby-native typed targets for `Array` / `Set` / `Hash` / `Pair` / tuple / namedtuple conversions including tuple-vararg tails via `PythonCall.pytupletype(..., rest: T)`, Ruby-native typed wrapper targets for `PyIterable` / `PyList` / `PyDict` / `PySet` / `PyArray`, iterable-to-`Pair`, `builtins:range` via `StepRange`/`Range`, Python namedtuple preference via `NamedTuple`, Python `datetime.time` / `timedelta` via Ruby analogue value types, and explicit Julia-style `datetime.timedelta -> Microsecond` / `Millisecond` / `Second` / `Nanosecond` conversions via Ruby `NumpyDates` period classes, but still lacks many typed and generic conversions. |
| `src/Convert/ctypes.jl` | `lib/python_call/convert.rb` | Partial | Ruby now covers `ctypes` simple integer / float / wide-char / pointer wrapper values plus Ruby-native explicit `String` targets for `c_char_p` / `c_wchar_p`, but it still has no direct analogue of Julia's `Cstring` / `Cwstring` pointer target family and does not yet port Julia's direct `PySimpleObject_GetValue` extraction path. |
| `src/Convert/numpy.jl` | `lib/python_call/convert.rb`, `lib/python_call/numpy_dates.rb` | Partial | Ruby now covers numpy bool/int/uint/float/complex scalars plus scalar `datetime64` / `timedelta64` including a Ruby `NumpyDates::DatesInstant` family target for `datetime64`, a narrower Ruby `NumpyDates::DatesPeriod` family target for standard `timedelta64` periods, and generic `timedelta64` / `NaT` via a partial `PythonCall::NumpyDates` analogue with richer direct constructors, unit coercion, formatted datetime-string parsing, inline datetime/timedelta classes, unit rescaling, exact period-class conversion for `timedelta64`, and Ruby-natural typed-`PyArray` write coercion for temporal element targets, including generic `UNBOUND_UNITS` inline targets that reinterpret raw payloads using the destination dtype context. Registered plain numeric numpy scalars and the raw payload half of temporal scalars now use direct memory reads before the narrower fallback paths rather than Python `.item()`, temporal raw-int extraction no longer goes through `.astype('int64').item()`, and zero-dimensional `PyArray` scalar reads now stay on scalar codecs / scalar indexing instead of `tolist()` for the covered cases, but Ruby still lacks Julia's full direct `PySimpleObject_GetValue` path for richer/custom scalar layouts and broader typed-array integration. |
| `src/Convert/pandas.jl` | `lib/python_call/convert.rb`, `lib/python_call/missing.rb` | Partial | Ruby now has a `pandas.NA` analogue path via `PythonCall::Missing` / `PythonCall::MISSING`, but still has no broader typed pandas conversion layer beyond the DataFrame wrapper. |

### Wrap

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/Wrap/Wrap.jl` | `lib/python_call/wrap.rb`, `lib/python_call/wrap/*.rb` | Partial | Same wrapper family names exist, but the stack is much thinner. |
| `src/Wrap/PyIterable.jl` | `lib/python_call/wrap/py_iterable.rb` | Partial | Ruby now matches Julia more closely by yielding `Py` by default and by supporting a Ruby-native typed target descriptor analogue, but it still lacks Julia's parametric type form and fuller iterator protocol surface. |
| `src/Wrap/PyDict.jl` | `lib/python_call/wrap/py_dict.rb` | Partial | Length, iteration, key/value access, `get`/`get!`-style helpers, delete/clear, copy, Julia-like `Py` defaults, and Ruby-native typed wrapper targets now exist; fuller collection protocol parity is still missing. |
| `src/Wrap/PyList.jl` | `lib/python_call/wrap/py_list.rb` | Partial | Core vector mutation surface now exists (`insert`, `push`, `pushfirst`, `append`, `prepend`, `pop`, `popfirst`, `popat`, `reverse`, `empty`, `copy`), canonical wrappers now default to `Py` elements, and Ruby-native typed wrapper targets now exist, but indexing remains Ruby-shaped rather than Julia-shaped. |
| `src/Wrap/PySet.jl` | `lib/python_call/wrap/py_set.rb` | Partial | Length/isempty, membership, push/delete/pop, clear, copy, immutable-set guards, Julia-like `Py` defaults, and Ruby-native typed wrapper targets now exist; fuller protocol parity is still missing. |
| `src/Wrap/PyArray.jl` | `lib/python_call/wrap/py_array.rb` | Partial | Ruby handles buffer, `__array_interface__`, `__array_struct__`, scalar `float16`, complex-half `c4`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex, scalar numpy temporal dtypes including generic `timedelta64`, internal strided subviews, basic layout traits, a Julia-style column-major `linear?` predicate, stricter Julia-style metadata rejection/fallback behavior including unsupported pure `__array_interface__` byte-string / pointer dtypes, fixed multidimensional host `copy`, host-array equality against Ruby arrays and peer wrappers, a descriptor-based analogue of the typed `PyArray` family, and broad wrapper element-type inference from dtype instead of an always-`Object` default, but still lacks Julia's literal alias family and broader dtype coverage. |
| `src/Wrap/PyIO.jl` | `lib/python_call/wrap/py_io.rb` | Partial | Buffered IO exists, now including `skip` / `position` / `fd`, `readpartial` / `sysread` / `syswrite`, line/pushback helpers, Julia-style line buffering, byte-count writes, and block cleanup that releases the held Python handle, but not the full host-IO contract or exact Julia semantics. |
| `src/Wrap/PyTable.jl` | `lib/python_call/wrap/py_table.rb` | Minimal | Ruby only provides a marker subclass of `PyIterable`. |
| `src/Wrap/PyPandasDataFrame.jl` | `lib/python_call/wrap/py_pandas_data_frame.rb` | Partial | Ruby now exposes column-oriented helpers closer to Julia’s wrapper intent: visible `shape` / row-count / column-count helpers, a row×col `inspect`, `index_name`, deduped `column_names`, and `to_columns` / `to_h` with named-index inclusion, duplicate-name suffixing, and Julia-style mixed/object-column hostification plus `missing` normalization, alongside the existing row-oriented `to_a`, but it is still not a real Tables.jl-style table adapter. |
| `src/Wrap/convert_rules.jl` | folded into `lib/python_call/convert.rb` | Minimal | Julia file is empty; Ruby rule registration lives elsewhere. |

### JlWrap

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/JlWrap/JlWrap.jl` | `lib/python_call/ruby_wrap.rb`, `lib/python_call/callback.rb`, `lib/python_call/py_object_array.rb` | Partial | Ruby has a host-wrapper subsystem, but not the same architecture. |
| `src/JlWrap/C.jl` | none | Missing | No Ruby equivalent of Julia's C-backed Python extension types, weakrefs, serialization, or buffer hooks. |
| `src/JlWrap/base.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Base wrapped-value registration now includes explicit released-wrapper NULL checks and Julia-style `<rb NULL>` / `NULL` representation, but not the same low-level plumbing. |
| `src/JlWrap/raw.jl` | `lib/python_call/ruby_wrap.rb`, `lib/python_call/gil.rb`, `lib/python_call/c/api.rb` | Partial | Raw wrapped-value operations now include tuple-splatted raw indexing, `_rb_any`, and `_rb_call_nogil(...)`, but they still are not C-level methods and the no-GIL path remains a thin save-thread analogue. |
| `src/JlWrap/any.jl` | `lib/python_call/ruby_wrap.rb`, `lib/python_call/gil.rb` | Partial | Generic wrapped-value behavior now includes Python-correct missing attrs, generic unary/binary/reverse/comparison/hash operator dunders, `__reversed__`, tuple-splatted item access/update/delete, `__name__`, `_rb_raw`, `_rb_display`, `_rb_help`, `_repr_mimebundle_`, and `_rb_call_nogil(...)`, but it is still runtime-generated Python code rather than Julia's C-backed wrapper. |
| `src/JlWrap/iter.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Iterator wrapping exists, but not the same dedicated iterator type implementation. |
| `src/JlWrap/type.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Wrapped type objects now expose explicit type `__getitem__` routing plus a partial `__numpy_dtype__` analogue for Ruby scalar types, typed tuple/namedtuple descriptors, and inline `NumpyDates` types including explicit `UNBOUND_UNITS` generic temporal families, and unsupported wrapped types now fail with Python `TypeError` / `AttributeError` instead of callback errors, but Ruby still has no Julia-style parametric type system beyond those descriptor-backed analogues. |
| `src/JlWrap/module.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Wrapped modules exist, but not as a port of Julia's module wrappers. |
| `src/JlWrap/io.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Wrapped IO helpers exist, but not Julia's full binary/text IO bridge. |
| `src/JlWrap/number.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Ruby implements numeric dunders and `numbers` registration, but not the same source layout or type discipline. |
| `src/JlWrap/objectarray.jl` | `lib/python_call/py_object_array.rb` | Partial | Ruby now has undef-slot reads via `UndefRefError`, `size`, `isassigned?`, and vector deletion closer to Julia's host-side semantics, but it still has no buffer protocol or pointer storage. |
| `src/JlWrap/array.jl` | `lib/python_call/ruby_wrap.rb`, `lib/python_call/core/py.rb` | Partial | Wrapped Ruby arrays now expose a real host-array slice with tuple indexing, `shape`, `ndim`, shape-based truthiness, column-major vector reshape behavior, honest `copy=False` rejection for NumPy export, recursive `copy`, `reshape`, `to_numpy`, and Ruby-natural multi-index `Py#[]` / `#[]=`, but Ruby still has no true `__array_interface__` / buffer-backed host-array analogue. |
| `src/JlWrap/vector.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Ruby has specialized wrapped vectors, but not Julia's array/buffer-aware vector port. |
| `src/JlWrap/dict.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Ruby has wrapped dict behavior, but not Julia's dedicated dict helper layer. |
| `src/JlWrap/set.jl` | `lib/python_call/ruby_wrap.rb` | Partial | Ruby has wrapped set behavior, but not Julia's dedicated set helper layer. |
| `src/JlWrap/callback.jl` | `lib/python_call/callback.rb`, `lib/python_call.rb`, `lib/python_call/ruby_wrap.rb` | Partial | Callback and descriptor helpers exist, but the wrapped-callback runtime is not Julia's. |

### Compat

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/Compat/Compat.jl` | none | Missing | Ruby has no dedicated compat subsystem module. |
| `src/Compat/tables.jl` | `lib/python_call.rb`, `lib/python_call/wrap/py_table.rb`, `lib/python_call/wrap/py_pandas_data_frame.rb` | Partial | Ruby supports `pytable`, but only for ad hoc Ruby hashes and row arrays. |
| `src/Compat/gui.jl` | none | Missing | No GUI event-loop integration or Qt plugin-path fixups. |
| `src/Compat/ipython.jl` | none | Missing | No IPython integration. |
| `src/Compat/multimedia.jl` | none | Missing | No MIME/display hook subsystem. |
| `src/Compat/serialization.jl` | none | Missing | No serialization hooks for `Py`, `PyException`, or `PyArray`. |

### NumpyDates

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/NumpyDates/AbstractDateTime64.jl`, `src/NumpyDates/AbstractTimeDelta64.jl`, `src/NumpyDates/DateTime64.jl`, `src/NumpyDates/InlineDateTime64.jl`, `src/NumpyDates/InlineTimeDelta64.jl`, `src/NumpyDates/NumpyDates.jl`, `src/NumpyDates/TimeDelta64.jl`, `src/NumpyDates/Unit.jl`, `src/NumpyDates/common.jl` | `lib/python_call/numpy_dates.rb` | Partial | Ruby now has scalar `DateTime64` / `TimeDelta64` analogue types with unit parsing, a Ruby `DatesInstant` family module covering `Date` / `DateTime`, a Ruby `DatesPeriod` family module covering the standard year-through-nanosecond period classes, Julia-style unit constants/coercion, public `value`, Ruby-natural `to_i`, `rescale`, `unit`, `unit_symbol`, `nan?`, `unitpair`, `unitparam`, `defaultunit`, `period_class_for`, and `dates_period_class_for` helpers, direct constructors from Ruby temporal values and `NaT` strings, formatted datetime-string parsing, inline datetime/timedelta classes including explicit `UNBOUND_UNITS` generic families, Julia-style `Int64` / `NaT` overflow discipline in the shared arithmetic path with explicit `OverflowError` / `InexactError` analogues, Julia-style `fldmod`/floor-based unit rescaling, millisecond-based `DateTime` conversion/display behavior, closer Julia-style `show`/`inspect` output for runtime and inline temporal values including tuple-style scaled-unit formatting, raw-value reinterpretation for generic inline temporal values when a concrete destination dtype supplies the unit context, and host-temporal passthrough for generic inline typed-array writes so the destination numpy dtype still controls the final unit, plus a Ruby-native exact period family for `timedelta64` extended through `Picosecond` / `Femtosecond` / `Attosecond`, and broader public unit/default-unit helpers, but it still lacks Julia's full unit algebra and wider subsystem depth. |

### PyMacro and Utils

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `src/PyMacro/PyMacro.jl` | `lib/python_call/py_expr.rb`, `lib/python_call.rb` | Partial | Ruby now has `pyexpr` for expression lowering plus partial `pyexecdsl` for env-backed assignment, attr/item mutation, basic `if` / `unless` / `while` / `for`, expression-side identifier/attr/item assignment plus Python-side `+=`-style updates with `env:` write-back, expression-side `begin` / `if` / `while` / `for`, `with(...) do |x| ... end` context-manager lowering, Ruby-native comprehension helpers (`listfor`, `tuplefor`, `setfor`, `dictfor`, and lazy `iterfor`), Python-style `*args` / `**kwargs` splats in calls and literals, a broader but still partial `rb` host-expression analogue including `rb do ... end`, reads from active DSL locals via Ruby-view hostification when broad conversion exists, `self`, `defined?`, safe navigation `&.`, bare Ruby methods and Kernel conversion calls like `raise` and `Integer(...)`, Ruby `and`/`or`, `if`/`unless` modifiers, `while`/`until`/`for`, `next`/`break`/`redo`, multiple assignment, `begin`/`rescue`/`ensure`, numbered block params like `_1`, ordinary Ruby block-pass forms like `&:to_i` / `&method(:Integer)`, stabby lambdas like `->(x) { ... }`, block-capturing callable params via `&blk`, `Proc.new { ... }`, Ruby-native `rbbool` / `rblen` / `rbhash` / `rbstr` / `rbrepr` / `rbascii` / `rbbytes` helpers plus host-returning builtin forms like `all` / `any` / `callable` / `hasattr` / `isinstance` / `issubclass` / `setattr` / `delattr` / `print` / `help`, Ruby-like host block destructuring/rest semantics and `case` expressions inside that host splice, literal-string helper caching for `pycompile` / `pyeval` / `pyexec`, and Ruby-native import/delete equivalents including bare module names, dotted module paths, dotted imported attrs, and multi-binding aliases, but not full `@jl`-style splicing or the rest of Julia's macro subsystem. |
| `src/Utils/Utils.jl` | none | Missing | Some helper logic is inlined in Ruby, but there is no equivalent shared utility subsystem. |

### Python-side companion runtime

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `pysrc/juliacall/__init__.py`, `pysrc/juliacall/importer.py`, `pysrc/juliacall/init.jl`, `pysrc/juliacall/ipython.py`, `pysrc/juliacall/juliapkg-dev.json`, `pysrc/juliacall/juliapkg.json`, `pysrc/juliacall/matplotlib.py` | none | Missing | Ruby ships no installable Python companion package analogous to `juliacall`; runtime-generated helper classes in `ruby_wrap.rb` are internal only. |

### Tests

| Julia source | Ruby analogue | Status | Note |
| --- | --- | --- | --- |
| `test/Aqua.jl`, `test/C.jl`, `test/Compat.jl`, `test/Convert.jl`, `test/Core.jl`, `test/GC.jl`, `test/GIL.jl`, `test/JlWrap.jl`, `test/NumpyDates.jl`, `test/PyMacro.jl`, `test/Utils.jl`, `test/Wrap.jl`, `test/finalize_test_script.jl`, `test/runtests.jl` | `spec/smoke_spec.rb`, `spec/spec_helper.rb` | Missing | Ruby has a smoke suite only; there is no subsystem-for-subsystem parity harness. |

## Recent parity progress

- Added `pyimport` multi-import and attribute-import forms in Ruby-native syntax.
- Added `pywith`.
- Added `PyIO`, `PyIterable`, `PyTable`, `PyPandasDataFrame`, and `pytable`.
- Extended conversion rule discovery to include extra abstract Python types (`collections.abc.*`, `numbers.*`, `io.IOBase`).
- Changed `PyIterable`, `PyList`, `PyDict`, and `PySet` canonical wrapper behavior to default to `Py` objects, which is closer to Julia's `PyIterable{Py}` / `PyList{Py}` / `PyDict{Py,Py}` / `PySet{Py}` defaults.
- Added the Ruby host-wrapper family: `pybinaryio`, `pytextio`, `pyisrb`, `pyrb`, `pyrbraw`, `pyrbtype`, and `pyrbvalue`.
- Tightened the `src/JlWrap/base.jl` analogue with explicit released-wrapper NULL-state checks via `pyrbisnull` / `_rb_isnull`, Julia-style `<rb NULL>` / `NULL` representation, and NULL failures that now raise real Ruby/Python errors instead of leaking registry misses.
- Tightened the `src/JlWrap/type.jl` analogue with explicit wrapped-type `__getitem__` routing, so Ruby type objects that act like Julia parametric types now specialize through a dedicated type path instead of the generic item fallback.
- Changed unsupported Ruby-to-Python conversions to fall back to wrapped Ruby values instead of raising `TypeError`.
- Added `PyObjectArray`, `PyObjectVector`, and `PyObjectMatrix` compatibility containers.
- Tightened `PyObjectArray` parity with Julia host-side semantics: undef slots now raise `UndefRefError` on read instead of returning null `Py` wrappers, `size` and `isassigned?` now exist, and `PyObjectVector` has in-place `delete_at!`.
- Added a first real `src/JlWrap/array.jl` slice for wrapped Ruby arrays: tuple indexing, Ruby-natural multi-index `Py#[]` / `#[]=`, `shape`, `ndim`, recursive `copy`, `reshape`, and `to_numpy`.
- Tightened the `src/JlWrap/array.jl` analogue with shape-based truthiness, column-major vector reshape behavior, and honest `copy=False` rejection for wrapped-array NumPy export paths.
- Tightened the `src/JlWrap/raw.jl` analogue with tuple-splatted raw indexing, `_rb_any`, and `_rb_call_nogil(...)`, backed by a Ruby `without_gil` save-thread helper when CPython exposes that path.
- Tightened the `src/JlWrap/type.jl` analogue with wrapped-type `__numpy_dtype__` support for Ruby scalar and inline `NumpyDates` types, and fixed wrapped-host missing attrs to raise real Python `AttributeError` instead of leaking Ruby callback errors.
- Extended the `src/JlWrap/type.jl` analogue again so wrapped typed tuple/namedtuple descriptors now synthesize structured NumPy dtypes via `__numpy_dtype__`, which is the closest Ruby analogue to Julia `np.dtype(Tuple{...})` / `np.dtype(NamedTuple{...})`.
- Tightened the wrapped-vector / `Py` seam so `extend(...)` now routes to Python instead of Ruby `Object#extend`, and added `Py#pyattr(...)` as the Ruby-native escape hatch for method-name collisions like `builtins.abs`.
- Tightened the `src/JlWrap/any.jl` analogue with generic unary/binary/reverse/comparison/hash operator dunders, `__reversed__`, tuple-splatted item access/update/delete, `__name__`, `_rb_raw`, `_rb_display`, `_rb_help`, `_repr_mimebundle_`, and `_rb_call_nogil(...)` on broad wrapped-host values.
- Added Python-safe `_b` suffix translation for Ruby bang methods on wrapped-host getattr/dir/`__name__`, which is the Ruby analogue of Julia's host-wrapper attr-name lowering in `any.jl` / `raw.jl`.
- Added Ruby-natural arithmetic/bitwise operator methods directly on `Py`, so common wrapper interactions can stay in Ruby operator syntax instead of always dropping to `pyadd(...)`-style helpers.
- Replaced the `PyException` alias with a real wrapped exception model and conversion rule for Python `BaseException` values.
- Added typed `pyeval` and typed/output `pyexec` function forms plus persistent module-scoped Python globals.
- Added a Ruby-native `pyconst` helper with lazy callsite caching, explicit `key:` overrides, exact wrapper reuse, and Python string interning.
- Added an expression-only `pyexpr` lowering DSL as a Ruby-native partial analogue of `@py`, covering builtin-name precedence, operators, calls, attrs/items, slices, short-circuiting, interpolation, and `__FILE__` / `__LINE__`.
- Added partial `pyexecdsl` statement/block lowering for env-backed assignment, attr/item mutation, and basic `if` / `unless` / `while` / `for`.
- Added `with(...) do |x| ... end` context-manager lowering in `pyexpr` / `pyexecdsl`, routed through the existing `pywith` semantics with block-local bindings.
- Added unquoted bare-name and dotted-path import lowering in `pyexpr` / `pyexecdsl`, so forms like `import collections.abc` and `from collections, Counter` now behave like real DSL syntax instead of requiring quoted module names.
- Extended `pyexpr` / `pyexecdsl` with Ruby-valid bare command calls plus helper-command support for `import`, `from`, `del`, and `pyeval`.
- Extended `pyexpr` helper handling to support the same helper forms in parenthesized calls, added a partial `rb` host-expression escape, added bare statement-form import bindings in `pyexecdsl`, and added explicit `env:` support for empty DSL backing hashes.
- Added literal-string helper caching and callsite-derived filenames for `pycompile` / `pyeval` / `pyexec` inside `pyexpr`, plus Ruby-constant fallback so typed helper forms can use names like `Integer` naturally.
- Extended `pyexecdsl` import binding again with Ruby-native multi-binding equivalents for Julia’s richer import cases via keyword alias imports and positional alias-pair forms, including repeated aliases for the same module or imported attribute.
- Broadened `rb(...)` host-expression support to cover namespaced constants, Ruby `if` / `begin` expressions, and host-side assignment targets with env write-through, which moves the splice layer closer to Julia’s arbitrary host-expression intent.
- Extended `rb(...)` again to support Ruby block calls such as `.map { ... }` and `.each_with_object { ... }`, with block-parameter local scopes and block-body evaluation through the host-expression engine.
- Added `rb do ... end` multiline host splices plus dotted imported-attribute lowering (`from pathlib, Path.cwd`) in `pyexpr` / `pyexecdsl`, and taught top-level `from(...)` to resolve nested attrs the same way.
- Added Ruby-like block destructuring/rest behavior plus `case ... when ... end` evaluation inside `rb(...)` / `rb do ... end`, so host splices no longer require exact-arity block params or awkward rewrites for common Ruby expression forms.
- Added Ruby-native host-converting DSL builtins `rbbool`, `rblen`, `rbhash`, `rbstr`, `rbrepr`, `rbascii`, and `rbbytes` as the honest Ruby analogue of Julia `@py`'s `jl*` conversion helpers.
- Added host-returning builtin lowering in `pyexpr` for `all`, `any`, `callable`, `hasattr`, `isinstance`, `issubclass`, `setattr`, `delattr`, `print`, and `help`, so those names now follow the Julia macro's Ruby-value / `nil` semantics instead of leaking Python `bool` / `None`.
- Added Python-style `*args` / `**kwargs` splat lowering in `pyexpr` for calls, array/dict literals, and index expressions, plus matching host-side splat behavior inside `rb(...)` / `rb do ... end`.
- Added Ruby-native comprehension helpers in `pyexpr`: eager `listfor` / `tuplefor` / `setfor` / `dictfor` plus lazy `iterfor`, which is the current Ruby analogue of Julia's generator-comprehension slice.
- Extended `rb(...)` / `rb do ... end` so host-side Ruby code can read active DSL locals created in surrounding `pyexpr` / `pyexecdsl` evaluation, with Ruby-view hostification when broad conversion already exists, which is the right Ruby-native divergence from Julia's macro-side host-expression escape.
- Extended `rb(...)` / `rb do ... end` again with Ruby `if`/`unless` modifiers, `while`/`until`, and `for` loops including destructuring, which closes another chunk of the "host code should read like Ruby" gap in the `@jl` analogue.
- Added Ruby multiple assignment inside `rb(...)` / `rb do ... end`, so host splices can now use ordinary `first, second = pair` forms instead of being limited to single-target assignment.
- Extended `rb(...)` / `rb do ... end` with bare Ruby `Kernel` methods like `raise`, full `begin` / `rescue` / `ensure` handling, and rescue modifiers, so host-side exception flow now behaves much more like real Ruby inside the DSL.
- Extended `rb(...)` / `rb do ... end` with Ruby `next` / `break` semantics across host-side blocks and loops, so ordinary Ruby iterator control flow now works without rewriting into lower-level forms.
- Extended `rb(...)` / `rb do ... end` again with Ruby `redo` plus low-precedence `and` / `or`, which closes more of the remaining "host splice should feel like normal Ruby" gap.
- Extended `rb(...)` / `rb do ... end` with `self`, partial `defined?`, and safe navigation `&.` including nil-skipping assignment, so the host splice now covers a much larger slice of ordinary Ruby object/navigation syntax.
- Extended `rb(...)` / `rb do ... end` with Ruby numbered block params like `_1` and `_2`, which closes another concrete gap where the host splice still felt less Ruby-native than ordinary block code.
- Fixed bare Ruby Kernel conversion calls like `Integer(...)` inside `rb(...)` / `rb do ... end`, so host-splice call resolution now matches ordinary Ruby more closely instead of incorrectly treating those names as constants in call position.
- Added ordinary Ruby block-pass forms like `&:to_i` / `&method(:Integer)` plus stabby lambdas like `->(x) { ... }` inside `rb(...)` / `rb do ... end`, so common host-side collection transforms no longer need awkward rewrites just to stay inside the DSL.
- Extended `rb(...)` / `rb do ... end` again with block-capturing callable params via `&blk`, `Proc.new { ... }`, ordinary Ruby defaulted/keyword lambda params, `**kwrest`, and proc defaults, so host-side helper lambdas and one-off callables no longer need manual nil/Hash plumbing or awkward wrapper methods just to stay inside the DSL.
- Added a richer direct `NumpyDates` slice in Ruby: `DateTime64` / `TimeDelta64` now accept Ruby temporal values and `NaT` strings directly, support unit rescaling, and display closer to the Julia types instead of remaining pure transport structs.
- Added more of Julia `NumpyDates` runtime behavior in Ruby: unit constants/coercion plus formatted `DateTime64` string parsing, so Ruby can now use symbol/unit-constant forms like Julia `Unit` values and constructor paths closer to `DateTime64(value, format, unit)`.
- Added Ruby analogues of Julia `InlineDateTime64{U}` and `InlineTimeDelta64{U}`, wired through numpy scalar conversion and typed temporal `PyArray` wrapping.
- Added a Ruby-native analogue of Julia's `Dates.Year` / `Month` / `Day`-style period conversion path for `NumpyDates::TimeDelta64` and `numpy.timedelta64`, plus public `defaultunit` / `unitpair` / `period_class_for` helpers closer to the Julia `NumpyDates` API.
- Extended the Ruby `NumpyDates::Period` family through `Picosecond`, `Femtosecond`, and `Attosecond`, so the public typed period surface now matches the sub-nanosecond units the runtime already understood internally.
- Added more of the Julia `Unit.jl` helper layer to Ruby `NumpyDates`, including public `unit(...)` and `unit_symbol(...)` helpers and explicit smoke coverage that `defaultunit(...)` returns the stored unitpair for `DateTime64` / `InlineDateTime64` / `TimeDelta64` / `InlineTimeDelta64` values.
- Tightened the Ruby `NumpyDates` arithmetic core to follow Julia `common.jl` more closely: shared `Int64`-bounded add/sub/mul-style checks now reject arithmetic overflow and reserved `NaT` sentinel results instead of silently escaping into arbitrary-size Ruby integers.
- Added the Julia-style public `NumpyDates.rescale(value, from_unit, to_unit)` helper on top of that stricter arithmetic core, while keeping the internal scaled-unit path for constructor/runtime use.
- Split the Ruby `NumpyDates` arithmetic/runtime failures into explicit `NumpyDates::OverflowError` and `NumpyDates::InexactError` classes, and exposed `NumpyDates.nan?` / `isnan` as the Ruby analogue of Julia’s `isnan` helpers for `AbstractDateTime64` / `AbstractTimeDelta64`.
- Added a Ruby analogue of the Julia `Dates.value(...)` access path for `NumpyDates` via public `NumpyDates.value(...)` and Ruby-natural `to_i` on `DateTime64` / `TimeDelta64` / inline variants, and expanded smoke coverage with representative constructor/unit cases from `test/NumpyDates.jl`.
- Corrected the Ruby `NumpyDates` core to follow Julia more closely for lossy datetime projection: `rescale` now uses Julia-style `fldmod`/floor-based quotient-remainder semantics, and `DateTime64#to_datetime` / display now project fixed-size units through milliseconds the way `AbstractDateTime64.jl` does.
- Tightened the Ruby `NumpyDates` display layer toward Julia `show`: runtime and inline temporal `inspect` output now uses unit-constant literals and quoted string-style value rendering where Julia `showvalue` would, instead of the earlier looser descriptor-string formatting.
- Added a narrower Ruby `NumpyDates::DatesPeriod` family module for the standard year-through-nanosecond period classes and wired `numpy.timedelta64` conversion through it, which is the Ruby analogue of Julia's `NumpyDates.DatesPeriod` target family while leaving sub-nanosecond units in the broader Ruby-only `Period` family.
- Tightened the zero-dimensional `PyArray` scalar path so covered scalar reads now stay on scalar codecs / scalar indexing rather than falling back to Python `tolist()`, which is closer to the intent of Julia's direct scalar extraction path even though Ruby still lacks `PySimpleObject_GetValue`.
- Tightened the `PyPandasDataFrame` wrapper toward Julia’s column-oriented adapter: Ruby now includes visible `shape` / row-count / column-count helpers, a row×col `inspect`, `index_name`, deduped `column_names`, and `to_columns` / `to_h` with named-index inclusion, duplicate-name suffixing, and Julia-style mixed/object-column hostification plus `missing` normalization instead of remaining a purely row-oriented `to_dict("records")` façade.
- Tightened `Convert/numpy` again with direct memory-read paths for the registered plain numeric scalar families and temporal raw payloads, so those conversions no longer depend on the `PyArray` scalar helper for the covered cases; richer/custom scalar layouts still use the narrower `PyArray`-based analogue.
- Fixed raw Ruby-string `pybytes(...)` construction to go through CPython `PyBytes_FromStringAndSize`, which is the Ruby-native analogue of Julia's raw-byte/code-unit path and avoids the old `bytes(str)` Unicode decode failure for binary payloads.
- Fixed the Ruby `InlineDateTime64` / `InlineTimeDelta64` family so explicit `UNBOUND_UNITS` specializations are real instantiable types instead of dead-end labels, and aligned their wrapped-type NumPy dtype behavior with Julia's generic `datetime64` / `timedelta64` type-parameter cases.
- Aligned typed temporal `PyArray` wrapper writes with the richer temporal constructors, so unit-bound inline targets now accept ordinary Ruby `DateTime` / `TimeDelta` values on assignment, and generic `UNBOUND_UNITS` inline targets can write raw integer payloads back into concrete numpy temporal arrays.
- Extended that same typed-array write path so generic `UNBOUND_UNITS` inline temporal targets also accept ordinary Ruby host temporal values, leaving the concrete numpy destination dtype to supply the final unit context during encoding.
- Added explicit Julia-style `datetime.timedelta` conversions for `Microsecond`, `Millisecond`, `Second`, and `Nanosecond` via Ruby `NumpyDates` period classes, including the same inexactness and overflow guards from `src/Convert/rules.jl`.
- Added a Ruby `NumpyDates::DatesInstant` family module for `Date` / `DateTime` and wired `numpy.datetime64` conversion through it, so Ruby now has an honest analogue of Julia's abstract `DatesInstant` target family instead of only separate concrete `Date` and `DateTime` rules.
- Added a Ruby `PythonCall::Char` analogue plus exact one-codepoint `builtins:str -> PythonCall::Char` conversion, matching the Julia `str -> Char` rule without pretending Ruby has a native `Char`.
- Added tuple-vararg conversion parity for Julia's `Tuple{..., Vararg{T}}` family via Ruby `PythonCall.pytupletype(..., rest: T)`, including tuple-target matching and tuple-target intersection behavior.
- Added expression-side `begin` / `if` / `while` / `for` support to `pyexpr`, so more of Julia `@py`'s multiline control-flow lowering now works in Ruby-valid expression form instead of requiring `pyexecdsl`.
- Added expression-side identifier/attr/item assignment plus Python-side `+=`-style updates to `pyexpr`, and wired `env:` through to write those bindings back out of expression evaluation the same way `pyexecdsl` already does.
- Renamed the Ruby-facing host-splice surface from `jl(...)` to `rb(...)` and the wrapped-host-value helpers from `pyjl*` / `pyisjl` to `pyrb*` / `pyisrb` so Ruby-facing APIs no longer pretend the host language is Julia.
- Added Ruby-native `import(...)` / `from(...)` convenience aliases over `pyimport(...)` so common Python imports can read more like ordinary Ruby constant assignment.
- Added Ruby-natural explicit conversion and type-check helpers directly on `Py` (`to_i`, `to_f`, `to_c`, `to_r`, `to_a`, `to_h`, `isinstance?`, `issubclass?`) plus non-colliding collection hooks (`each`, `size`, `empty?`, `include?`), and rewrote the `collections.Counter` example around the wrapper surface instead of the DSL.
- Added a Ruby analogue of Julia `Missing` plus `None` / `NaN` / `pandas.NA` conversion rules.
- Added Julia-style overflow fallback for large Python `int` values so explicit and broad integer conversion now reach Ruby arbitrary-precision `Integer`.
- Broadened `pycompile` back to a generic passthrough while preserving the old Ruby convenience defaults.
- Broadened `pytype` to accept iterable method/property definitions closer to Julia's constructor form.
- Rebuilt `PyIO` around buffered reads/writes and closer text/binary stream behavior, while keeping the block-style `PyIO.open` and releasing the held Python handle on block exit.
- Switched `pyfunc`, `pyclassmethod`, `pystaticmethod`, and `pyproperty` onto raw-`Py` callback semantics and added wrap-pair support.
- Changed callback-raised `PyException` values to restore as Python exceptions instead of collapsing to `RuntimeError`.
- Added `Convert` rule caching plus invalidation when new rules are registered.
- Fixed `Convert` repeated-rule dedup to preserve broader same-converter fallback rules the way `pyconvert.jl` does.
- Added `pyconvert(..., default)` and wrapped-Ruby round-tripping through `pyconvert`.
- Added an initial `ctypes` rule family covering simple integer / float / wide-char / pointer wrapper values, then extended it with Ruby-native explicit `String` targets for `ctypes.c_char_p` and `ctypes.c_wchar_p` while keeping broad object conversion pointer-based.
- Added a partial Ruby `NumpyDates` analogue plus numpy scalar conversion rules for bool/int/uint/float/complex and scalar `datetime64` / `timedelta64`, including generic `timedelta64` / `NaT`.
- Extended `PyArray` scalar codecs to handle `float16`, fixed-width unicode, 16-byte integers, structured `void`/`descr` record dtypes, complex, and scalar numpy `datetime64` / `timedelta64` dtypes including generic `timedelta64`, including direct write-back from Ruby analogue values.
- Added internal strided subview support for mixed `int`/`slice` indexing on buffer-backed `PyArray` wrappers, plus basic layout-trait helpers such as pointer access, element strides, contiguity, and mutability.
- Added a descriptor-based analogue of Julia's typed `PyArray` family via `pyarraytype`, `pyvectortype`, and `pymatrixtype`, with `T` / `N` / mutability / linearity / raw-type constraints wired through `pyconvert` and the wrapper implementation.
- Corrected `PyArray#linear?` to follow Julia's column-major linearly-indexable semantics instead of treating every contiguous array as linear.
- Added canonical conversion rules for Python rational/date/datetime values where Ruby has direct stdlib counterparts.
- Rebuilt `PyArray` around `PyObject_GetBuffer` / `PyBuffer_Release` metadata and direct scalar access.
- Fixed array-like special-name discovery to inspect the object rather than only its class, matching Julia's source selection more closely.
- Added a direct `__array_interface__` path for `PyArray` so non-buffer Python objects can now wrap without going through the buffer protocol.
- Aligned `__array_interface__` handling more closely with Julia by supporting object-backed / `None`-backed `data` through `memoryview(...)` and rejecting unsupported `mask` / non-zero `offset` metadata at that layer.
- Added a direct `__array_struct__` path for `PyArray`, matching Julia's source-order preference ahead of `__array_interface__` and buffer fallback.
- Tightened `PyArray` metadata handling again to reject unsupported no-prefix / byte-swapped `__array_interface__` typestrs, support complex-half `c4` dtypes, and fall back from unsupported pure `__array_struct__` 16-byte integer cases into `__array_interface__`.
- Tightened `PyArray` metadata handling again to reject unsupported pure `__array_interface__` byte-string / pointer dtypes so those cases now match Julia's fallback behavior instead of succeeding too early.
- Removed the earlier NumPy fixed-width byte-string `PyArray` success path because the Julia source does not support that dtype family through the corresponding array paths.
- Deepened the Ruby host-wrapper helper classes with `__dir__`, routed `__setattr__`, containment/length hooks, iterator support, richer raw semantics, specialized wrapped vector/dict/set/module/type classes, a real wrapped-number hierarchy with Python `numbers` registrations and arithmetic/conversion dunders, and a broader IO bridge (`isatty`, `truncate`, `readline`, `readinto`, iterator/context-manager helpers, text newline normalization, `read(None)`, stricter buffer validation, and logical-length writes).
- Added finalizer-driven `PyIO` flush/close behavior closer to Julia ownership semantics.
- Added Julia-style `PyIO` `skip`, `position`, and `fd` surface.
- Added Julia-style `PyIO` line buffering and byte-count `write` behavior, plus a UTF-8 fix for Python `str` conversion.
- Added raw-style `PyIO` partial read/write helpers via `readpartial`, `sysread`, `syswrite`, `rewind`, and `getc`.
- Added Ruby-style `PyIO` line/pushback helpers via `gets`, `each_line`, `getbyte`, `ungetc`, and `ungetbyte`.
- Expanded smoke coverage to the new surfaces.

## Verification

- Export snapshot recomputed from `PythonCall.jl/src/API/exports.jl`: `122/132` same-named top-level names present, `5/132` intentionally renamed for Ruby (`pyisrb` / `pyrb*` instead of `pyisjl` / `pyjl*`), `5/132` still missing (the macro surfaces).
- Latest parity smoke verification command:
  - `bundle exec rspec spec/smoke_spec.rb`
- Current smoke result:
  - `136 examples, 0 failures`

## Suggested next work

1. Port more of `src/Convert/rules.jl`, then deepen `src/Convert/numpy.jl` parity from the current scalar-only slice into closer raw-value and typed-family behavior.
2. Extend `PyArray` beyond the current buffer / `__array_interface__` / `__array_struct__` base into broader dtype coverage beyond the current `float16`, fixed-width unicode, structured `void`/`descr`, complex, and numpy temporal scalar codecs, and deepen the current descriptor-based typed-family analogue toward more of Julia's raw dtype and alias behavior.
3. Push `PyIO` and the `pybinaryio` / `pytextio` bridge closer to Julia's ownership/finalization and exact stream-semantics model.
4. Expand `pyexpr` / `pyexecdsl` toward the remaining `src/PyMacro/PyMacro.jl` behavior, especially the remaining gaps in the `rb(...)` analogue of full `@jl`-style host splicing and the macro-only semantics around helper lowering.
5. Deepen the `JlWrap` / host-wrapper implementation beyond the current compatibility layer into the remaining specialized wrapped-array behavior, plus richer error/type plumbing.
6. Add subsystem-level parity tests before claiming implementation parity.
