# frozen_string_literal: true

require "spec_helper"
require "open3"
require "set"
require "stringio"

RSpec.describe PythonCall do
  it "imports python modules and calls functions" do
    math = PythonCall.pyimport("math")
    result = PythonCall.pycall(math.sin, 0.5)
    value = PythonCall.pyconvert(Float, result)
    expect(value).to be_within(1e-12).of(Math.sin(0.5))
  end

  it "converts Python tuples to Ruby arrays" do
    builtins = PythonCall.pyimport("builtins")
    py_tuple = PythonCall.pycall(builtins.tuple, [1, 2, 3])
    expect(PythonCall.pyconvert(Array, py_tuple)).to eq([1, 2, 3])
  end

  it "supports exact Unicode char conversion targets" do
    ascii = PythonCall.py("a")
    greek = PythonCall.py("Ψ")

    expect(PythonCall.pyconvert(PythonCall::Char, ascii)).to eq(PythonCall::Char.new("a"))
    expect(greek.to_char).to eq(PythonCall::Char.new("Ψ"))
    expect(greek.to_char.ord).to eq("Ψ".ord)
    expect(PythonCall.pyconvert(String, PythonCall.py(PythonCall::Char.new("λ")))).to eq("λ")

    typed_hash = PythonCall.pyconvert(
      PythonCall.pyhashof(PythonCall::Char, Float),
      PythonCall.import("collections").Counter.call("ababa")
    )
    expect(typed_hash).to eq({
      PythonCall::Char.new("a") => 3.0,
      PythonCall::Char.new("b") => 2.0
    })

    expect { PythonCall.pyconvert(PythonCall::Char, PythonCall.py("")) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(PythonCall::Char, PythonCall.py("ab")) }.to raise_error(TypeError)
  end

  it "prefers Ruby NamedTuple conversion for Python namedtuple instances" do
    collections = PythonCall.pyimport("collections")
    py_namedtuple = PythonCall.pycall(collections.namedtuple, "Point", ["x", "y"]).call(3, 4)

    wrapped = PythonCall.pyconvert(PythonCall::NamedTuple, py_namedtuple)
    preferred = PythonCall.pyconvert(Object, py_namedtuple)

    expect(wrapped).to be_a(PythonCall::NamedTuple)
    expect(preferred).to be_a(PythonCall::NamedTuple)
    expect(wrapped.keys).to eq([:x, :y])
    expect(wrapped[:x]).to eq(3)
    expect(wrapped["y"]).to eq(4)
    expect(wrapped.x).to eq(3)
    expect(wrapped.to_h).to eq(x: 3, y: 4)
    expect(PythonCall.pyconvert(Array, py_namedtuple)).to eq([3, 4])
  end

  it "supports iterable-to-Pair conversion with exact arity" do
    pair = PythonCall.pyconvert(PythonCall::Pair, PythonCall.py(PythonCall.pytuple(2, 3)))
    expect(pair).to be_a(PythonCall::Pair)
    expect(pair.key).to eq(2)
    expect(pair.value).to eq(3)
    expect(pair.to_a).to eq([2, 3])
    expect(PythonCall.pyconvert(Object, PythonCall.py(PythonCall.pytuple(2, 3)))).to eq([2, 3])

    expect { PythonCall.pyconvert(PythonCall::Pair, PythonCall.pyeval("()")) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(PythonCall::Pair, PythonCall.pyeval("(1,)")) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(PythonCall::Pair, PythonCall.py(PythonCall.pytuple(1, 2, 3))) }.to raise_error(TypeError)
  end

  it "supports explicit Python tuple values with PythonCall.pytuple" do
    builtins = PythonCall.pyimport("builtins")
    candidate = PythonCall.py(PythonCall.pytuple(1, 2, 3))

    is_tuple = PythonCall.pycall(builtins.isinstance, candidate, builtins.tuple)
    expect(PythonCall.pyconvert(Object, is_tuple)).to eq(true)
    expect(PythonCall.pyconvert(Array, candidate)).to eq([1, 2, 3])
  end

  it "supports PythonCall.jl-style iterable form for PythonCall.pytuple" do
    builtins = PythonCall.pyimport("builtins")
    candidate = PythonCall.py(PythonCall.pytuple([1, 2, 3]))

    is_tuple = PythonCall.pycall(builtins.isinstance, candidate, builtins.tuple)
    expect(PythonCall.pyconvert(Object, is_tuple)).to eq(true)
    expect(PythonCall.pyconvert(Array, candidate)).to eq([1, 2, 3])
  end

  it "supports pytype/pyisinstance/pyissubclass helpers" do
    klass = PythonCall.pytype("PythonCallRbTypeDemo", [], {})
    instance = klass.call

    type_name = PythonCall.pyconvert(String, PythonCall.pytype(instance).__name__)
    expect(type_name).to eq("PythonCallRbTypeDemo")
    expect(PythonCall.pyisinstance(instance, klass)).to eq(true)
    expect(PythonCall.pyissubclass(klass, PythonCall.pytype(instance))).to eq(true)
  end

  it "supports iterable method definitions in pytype" do
    init = PythonCall.pyfunc(
      ->(obj, x) { obj.x = x; nil },
      name: "__init__"
    )
    repr = PythonCall.pyfunc(
      ->(obj) { "TypePairsDemo(#{PythonCall.pyconvert(Integer, obj.x)})" },
      name: "__repr__"
    )

    klass = PythonCall.pytype(
      "PythonCallRbTypePairsDemo",
      [],
      [
        ["__module__", "__main__"],
        init,
        repr
      ]
    )

    instance = klass.call(7)
    expect(PythonCall.pyconvert(String, PythonCall.pyrepr(instance))).to eq("TypePairsDemo(7)")
  end

  it "supports pylist/pydict/pyset/pyrange helpers" do
    expect(PythonCall.pyconvert(Array, PythonCall.pylist([1, 2, 3]))).to eq([1, 2, 3])
    expect(PythonCall.pyconvert(Hash, PythonCall.pydict({"a" => 1}))).to eq("a" => 1)
    expect(PythonCall.pyconvert(Set, PythonCall.pyset([1, 2]))).to eq(Set[1, 2])
    expect(PythonCall.pyconvert(Array, PythonCall.pylist(PythonCall.pyrange(4)))).to eq([0, 1, 2, 3])
  end

  it "supports pybuiltins and callable/getattr/item helpers" do
    builtins = PythonCall.pybuiltins
    expect(PythonCall.pycallable(builtins.len)).to eq(true)

    klass = PythonCall.pytype("PythonCallRbAttrDemo", [], {})
    obj = klass.call
    expect(PythonCall.pysetattr(obj, "answer", 42)).to be_nil
    expect(PythonCall.pyhasattr(obj, "answer")).to eq(true)
    expect(PythonCall.pyconvert(Integer, PythonCall.pygetattr(obj, "answer"))).to eq(42)
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(obj, "missing", "fallback"))).to eq("fallback")
    expect(PythonCall.pydelattr(obj, "answer")).to be_nil
    expect(PythonCall.pyhasattr(obj, "answer")).to eq(false)

    d = PythonCall.pydict({"a" => 1})
    expect(PythonCall.pyconvert(Integer, PythonCall.pygetitem(d, "a"))).to eq(1)
    expect(PythonCall.pyhasitem(d, "a")).to eq(true)
    expect(PythonCall.pyconvert(String, PythonCall.pygetitem(d, "missing", "fallback"))).to eq("fallback")
    expect(PythonCall.pysetitem(d, "b", 2)).to be_nil
    expect(PythonCall.pyconvert(Integer, PythonCall.pygetitem(d, "b"))).to eq(2)
    expect(PythonCall.pydelitem(d, "b")).to be_nil
    expect { PythonCall.pygetitem(d, "b") }.to raise_error(PythonCall::PythonError)
  end

  it "supports length/iteration/truth/hash/contains helpers" do
    xs = PythonCall.pylist([10, 20, 30])
    expect(PythonCall.pylen(xs)).to eq(3)
    expect(PythonCall.pytruth(xs)).to eq(true)
    expect(PythonCall.pyhasitem(xs, 0)).to eq(true)
    expect(PythonCall.pyhasitem(xs, 10)).to eq(false)

    it_obj = PythonCall.pyiter(xs)
    expect(PythonCall.pyconvert(Integer, PythonCall.pynext(it_obj))).to eq(10)
    expect(PythonCall.pyconvert(Integer, PythonCall.pynext(it_obj))).to eq(20)
    expect(PythonCall.pyconvert(Integer, PythonCall.pynext(it_obj))).to eq(30)
    expect(PythonCall.pyconvert(String, PythonCall.pynext(it_obj, "done"))).to eq("done")

    dir_entries = PythonCall.pydir(xs)
    expect(PythonCall.ispy(dir_entries)).to eq(true)
    dir_entries = PythonCall.pyconvert(Array, dir_entries)
    expect(dir_entries).to include("__len__")
    expect(PythonCall.pycontains(xs, 20)).to eq(true)
    expect(PythonCall.pyin(20, xs)).to eq(true)

    hash_target = PythonCall.py(PythonCall.pytuple([10, 20, 30]))
    hash_a = PythonCall.pyhash(hash_target)
    hash_b = PythonCall.pyhash(hash_target)
    expect(hash_a).to eq(hash_b)
  end

  it "supports identity/string/eval/exec helpers" do
    a = PythonCall.py([1, 2, 3])
    b = a
    c = PythonCall.py([1, 2, 3])
    expect(PythonCall.pyis(a, b)).to eq(true)
    expect(PythonCall.pyis(a, c)).to eq(false)

    repr = PythonCall.pyrepr(a)
    str = PythonCall.pystr(a)
    expect(PythonCall.ispy(repr)).to eq(true)
    expect(PythonCall.ispy(str)).to eq(true)
    expect(PythonCall.pyconvert(String, repr)).to include("[1, 2, 3]")
    expect(PythonCall.pyconvert(String, str)).to include("[1, 2, 3]")

    globals = PythonCall.pydict({"x" => 6, "y" => 7})
    result = PythonCall.pyeval("x * y", globals, globals)
    expect(PythonCall.pyconvert(Integer, result)).to eq(42)

    exec_result = PythonCall.pyexec("z = x + y", globals, globals)
    expect(exec_result).to be_nil
    expect(PythonCall.pyconvert(Integer, PythonCall.pygetitem(globals, "z"))).to eq(13)
  end

  it "supports typed pyeval and typed/module-scoped pyexec forms" do
    sandbox = Module.new

    value = PythonCall.pyeval(Float, "x + y", sandbox, {x: 1.25, y: 2.5})
    expect(value).to eq(3.75)

    PythonCall.pyexec("global total; total = 40", sandbox)
    expect(PythonCall.pyeval(Integer, "total + 2", sandbox)).to eq(42)

    outputs = PythonCall.pyexec({sum: Integer, product: Integer}, "sum = x + y\nproduct = x * y", sandbox, {x: 2, y: 4})
    expect(outputs).to eq(sum: 6, product: 8)

    raw_output = PythonCall.pyexec(:sum, "sum = x + y", sandbox, {x: 5, y: 7})
    expect(raw_output).to be_a(PythonCall::Py)
    expect(PythonCall.pyconvert(Integer, raw_output)).to eq(12)
  end

  it "supports a README-style rb do host-splice example" do
    script = <<~RUBY
      ENV["PYTHONCALL_EXE"] ||= File.join(Dir.home, "miniforge3", "bin", "python")
      $LOAD_PATH.unshift("#{File.expand_path("../lib", __dir__)}")
      require "python_call"

      settings = {factor: "2"}
      total = PythonCall.pyexpr(<<~INNER, values: [1, 2, 3], settings: settings)
        begin
          factor = rb(settings.fetch(:factor, "1"))
          grouped = rb do
            values.each_slice(2).map { |first, second| (first.to_i + second.to_i) * Integer(factor) }
          end
          sum(grouped)
        end
      INNER

      puts total.to_i
    RUBY

    stdout, stderr, status = Open3.capture3("bundle", "exec", "ruby", stdin_data: script, chdir: File.expand_path("..", __dir__))
    expect(status.success?).to eq(true), stderr
    expect(stdout).to eq("12\n")
  end

  it "supports a Ruby-native pyexpr lowering DSL for @py-style expressions" do
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr("1 + 2 * 3"))).to eq(7)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr("2 ** 5"))).to eq(32)
    expect(PythonCall.pyexpr("x", x: 123)).to eq(123)
    expect(PythonCall.pyis(PythonCall.pyexpr("list", list: 1), PythonCall.pybuiltins.list)).to eq(true)
    expect(PythonCall.pyconvert(Hash, PythonCall.pyexpr("dict x: 1, y: 2"))).to eq({"x" => 1, "y" => 2})

    items = PythonCall.pylist([1, 2, 3])
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr("x[1]", x: items))).to eq(2)
    expect(PythonCall.pyconvert(Array, PythonCall.pyexpr("x[0..1]", x: items))).to eq([1, 2])
    expect(PythonCall.pyconvert(Array, PythonCall.pyexpr("x[1..]", x: items))).to eq([2, 3])

    expect(PythonCall.pyconvert(Hash, PythonCall.pyexpr("dict(x: 1, y: 2)"))).to eq({"x" => 1, "y" => 2})
    expect(PythonCall.pyconvert(String, PythonCall.pyexpr('"hi #{x}"', x: 3))).to eq("hi 3")

    expect(PythonCall.pyis(PythonCall.pyexpr("x && 7", x: PythonCall.pybuiltins.None), PythonCall.pybuiltins.None)).to eq(true)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr("x || 7", x: PythonCall.pybuiltins.None))).to eq(7)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr("x ? 1 : 2", x: PythonCall.pybuiltins.None))).to eq(2)

    expect(PythonCall.pyconvert(String, PythonCall.pyexpr("__FILE__"))).to eq(__FILE__)
    line = __LINE__ + 1
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr("__LINE__"))).to eq(line)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr('pyeval "2 + 3"'))).to eq(5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr('pyeval("2 + 3")'))).to eq(5)
    expect(PythonCall.pyexpr('pyeval Integer, "2 + 3"')).to eq(5)
    expect(PythonCall.pyexpr("rbbool dict()")).to eq(false)
    expect(PythonCall.pyexpr("rblen [1, 2, 3]")).to eq(3)
    expect(PythonCall.pyexpr("rbhash 'ruby'")).to eq(PythonCall.pyhash("ruby"))
    expect(PythonCall.pyexpr("rbstr [1, 2, 3]")).to eq("[1, 2, 3]")
    expect(PythonCall.pyexpr("rbrepr 'ruby'")).to eq("'ruby'")
    expect(PythonCall.pyexpr("rbascii 'café'")).to eq("'caf\\xe9'")
    expect(PythonCall.pyexpr("rbbytes [114, 117, 98, 121]")).to eq("ruby".b)
    expect(PythonCall.pyexpr("all [1, 2, 3]")).to eq(true)
    expect(PythonCall.pyexpr("any [nil, 0, 3]")).to eq(true)
    expect(PythonCall.pyexpr("callable list")).to eq(true)
    expect(PythonCall.pyexpr("isinstance [1, 2], list")).to eq(true)
    expect(PythonCall.pyexpr("issubclass bool, int")).to eq(true)
    expect(PythonCall.pyexpr("hasattr list, '__call__'")).to eq(true)
    expect(PythonCall.pyconvert(Array, PythonCall.pyexpr("[0, *numbers, 4]", numbers: [1, 2, 3]))).to eq([0, 1, 2, 3, 4])
    expect(PythonCall.pyexpr("max(*numbers)", numbers: PythonCall.pylist([1, 2, 3])).to_i).to eq(3)
    expect(PythonCall.pyexpr("dict(base: 1, **extra)", extra: PythonCall.pydict({"docs" => 3, "ruby" => 4})).to_h).to eq({"base" => 1, "docs" => 3, "ruby" => 4})
    expect(PythonCall.pyis(PythonCall.pyexpr("import collections"), PythonCall.import("collections"))).to eq(true)
    expect(PythonCall.pyis(PythonCall.pyexpr("import collections.abc"), PythonCall.import("collections.abc"))).to eq(true)
    expect(PythonCall.pyis(PythonCall.pyexpr("from collections, Counter"), PythonCall.import("collections").Counter)).to eq(true)
    expect(PythonCall.pyconvert(String, PythonCall.pyexpr("from pathlib, Path.cwd").__name__)).to eq("cwd")
    expect(PythonCall.pyexpr("rb list", list: %w[a b])).to eq(%w[a b])
    expect(PythonCall.pyexpr("rb(Math::PI)")).to eq(Math::PI)
    expect(PythonCall.pyexpr("rb(::Math::PI)")).to eq(Math::PI)
    expect(PythonCall.pyexpr('rb(words.join("-"))', words: %w[a b c])).to eq("a-b-c")
    expect(PythonCall.pyexpr('rb("#{prefix}-#{suffix}")', prefix: "ruby", suffix: "python")).to eq("ruby-python")
    expect(PythonCall.pyexpr('rb(Integer(text))', text: "7")).to eq(7)
    expect(PythonCall.pyexpr("rb([1, 2, 3].map { |x| x * 2 })")).to eq([2, 4, 6])
    expect(PythonCall.pyexpr("rb([1, 2, 3].map { _1 * 2 })")).to eq([2, 4, 6])
    expect(PythonCall.pyexpr("rb([1, 2, 3].map(&:succ))")).to eq([2, 3, 4])
    expect(PythonCall.pyexpr('rb(["1", "2"].map(&method(:Integer)))')).to eq([1, 2])
    expect(PythonCall.pyexpr("rb((->(x) { x + 1 }).call(2))")).to eq(3)
    expect(PythonCall.pyexpr("rb((->(x = 10) { x + 1 }).call)")).to eq(11)
    expect(PythonCall.pyexpr("rb((->(x:, y: 1) { x + y }).call(x: 2))")).to eq(3)
    expect(PythonCall.pyexpr("rb((->(x:, **rest) { [x, rest[:y]] }).call(x: 2, y: 3))")).to eq([2, 3])
    expect(PythonCall.pyexpr("rb((->(&blk) { blk.call(3) }).call { _1 * 2 })")).to eq(6)
    expect(PythonCall.pyexpr("rb((lambda { |x:, y: 1| x + y }).call(x: 2))")).to eq(3)
    expect(PythonCall.pyexpr("rb((lambda { |x, &blk| blk.call(x) }).call(5) { _1 + 1 })")).to eq(6)
    expect(PythonCall.pyexpr("rb((proc { |x = 7| x }).call)")).to eq(7)
    expect(PythonCall.pyexpr("rb((Proc.new { |prefix = 'rb', &blk| blk.call(prefix) }).call { _1.upcase })")).to eq("RB")
    expect { PythonCall.pyexpr("rb((proc { break 7 }).call)") }.to raise_error(LocalJumpError, /break from proc-closure/)
    expect(PythonCall.pyexpr("rb([10, 20].map.with_index { _1 + _2 })")).to eq([10, 21])
    expect(PythonCall.pyexpr("rb([1].map { defined?(_3) })")).to eq(["local-variable"])
    expect(PythonCall.pyexpr(<<~RUBY, values: [1, 2, 3])).to eq([2, 4, 6])
      rb do
        values.map { |x| x * 2 }
      end
    RUBY
    expect(PythonCall.pyexpr("rb(values.each_with_object({}) { |x, out| out[x] = x * 2; out })", values: [1, 2, 3])).to eq({1 => 2, 2 => 4, 3 => 6})
    expect(PythonCall.pyexpr("rb([[:ruby, 3], [:python, 2]].each_with_object({}) { |(name, count), out| out[name] = count; out })")).to eq({ruby: 3, python: 2})
    expect(PythonCall.pyexpr("rb([1, 2, 3].each_slice(2).map { |first, second| [first, second] })")).to eq([[1, 2], [3, nil]])
    expect(PythonCall.pyexpr("rb([1, 2, 3].each_slice(2).map { |a, *rest| [a, rest] })")).to eq([[1, [2]], [3, []]])
    expect(PythonCall.pyexpr("rb([0, *numbers, 4])", numbers: [1, 2, 3])).to eq([0, 1, 2, 3, 4])
    expect(PythonCall.pyexpr("rb({base: 1, **extra})", extra: {docs: 3, ruby: 4})).to eq({base: 1, docs: 3, ruby: 4})
    expect(PythonCall.pyexpr("rb(values[*coords])", values: [10, 20, 30, 40], coords: [1, 2])).to eq([20, 30])
    expect(PythonCall.pyexpr("rb(if flag then a else b end)", flag: true, a: "left", b: "right")).to eq("left")
    expect(PythonCall.pyexpr("rb(case kind; when :a then 1; when :b then 2; else 3 end)", kind: :b)).to eq(2)
    expect(PythonCall.pyexpr("rb(begin tmp = 1; tmp + 2 end)")).to eq(3)
    expect(PythonCall.pyexpr("rb(begin total = 0; [1, 2, 3].each { |x| total = total + x }; total end)")).to eq(6)
    expect(PythonCall.pyexpr("rb(begin total = 0; [1, 2, 3].each { |x| total += x }; total end)")).to eq(6)
    expect(PythonCall.pyexpr("rb(begin total = 0; total += 1 if true; total += 2 unless false; total end)")).to eq(3)
    expect(PythonCall.pyexpr("rb(begin total = 0; for first, second in [[1, 2], [3, nil]] do total += first + (second || 0) end; total end)")).to eq(6)
    expect(PythonCall.pyexpr("rb(begin first, second = pair; first + second end)", pair: [20, 22])).to eq(42)
    expect(PythonCall.pyexpr("rb(begin total = 0; i = 0; while i < 3 do total += 1; i += 1 end; total end)")).to eq(3)
    expect(PythonCall.pyexpr("rb(begin i = 2; until i == 0 do i -= 1 end; i end)")).to eq(0)
    expect(PythonCall.pyexpr("rb(begin x = 0; x += 1 while x < 0; x += 1 until true; x end)")).to eq(0)
    expect(PythonCall.pyexpr("rb(begin raise 'boom'; rescue RuntimeError => e; e.message end)")).to eq("boom")
    expect(PythonCall.pyexpr("rb(begin value = 1; rescue ZeroDivisionError; 2; else 3 end)")).to eq(3)
    expect(PythonCall.pyexpr("rb(begin 1 / 0 rescue 42 end)")).to eq(42)
    rescue_log = []
    expect(PythonCall.pyexpr("rb(begin raise 'boom'; rescue RuntimeError; :handled; ensure log << :done end)", log: rescue_log)).to eq(:handled)
    expect(rescue_log).to eq([:done])
    expect(PythonCall.pyexpr("rb([1, 2, 3].each_with_object([]) { |x, out| next if x.even?; out << x })")).to eq([1, 3])
    expect(PythonCall.pyexpr("rb([1, 2, 3].each { |x| break x if x > 1 })")).to eq(2)
    expect(PythonCall.pyexpr("rb(begin true and false end)")).to eq(false)
    expect(PythonCall.pyexpr("rb(begin false or 7 end)")).to eq(7)
    expect(PythonCall.pyexpr("rb(begin out = []; [1, 2].each { |x| if out.empty? then out << :warmup; redo end; out << x }; out end)")).to eq([:warmup, 1, 2])
    expect(PythonCall.pyexpr("rb(begin out = []; for x in [1, 2, 3] do next if x.even?; out << x end; out end)")).to eq([1, 3])
    expect(PythonCall.pyexpr("rb(begin for x in [1, 2, 3] do break x if x > 1 end end)")).to eq(2)
    expect(PythonCall.pyexpr("rb(begin self end)")).to eq(TOPLEVEL_BINDING.receiver)
    expect(PythonCall.pyexpr("rb(begin defined?(pair) end)", pair: [1, 2])).to eq("local-variable")
    expect(PythonCall.pyexpr("rb(begin defined?(String) end)")).to eq("constant")
    user = Struct.new(:name, :value).new("ruby", nil)
    expect(PythonCall.pyexpr("rb(begin user&.name end)", user: user)).to eq("ruby")
    expect(PythonCall.pyexpr("rb(begin missing&.name end)", missing: nil)).to eq(nil)
    expect(PythonCall.pyexpr("rb(begin defined?(user&.name) end)", user: user)).to eq("method")
    expect(PythonCall.pyexpr("rb(begin defined?(missing&.name) end)", missing: nil)).to eq(nil)
    expect(PythonCall.pyexpr("rb(begin user&.value = 7 end)", user: user)).to eq(7)
    expect(user.value).to eq(7)
    safe_nav_calls = []
    expect(PythonCall.pyexpr("rb(begin missing&.value = side.call end)", missing: nil, side: -> { safe_nav_calls << :called; 7 })).to eq(nil)
    expect(safe_nav_calls).to eq([])
    expect(
      PythonCall.pyexpr(
        <<~RUBY
          begin
            factor = 21
            rb(factor.to_i * 2)
          end
        RUBY
      )
    ).to eq(42)
    expect(
      PythonCall.pyexpr(
        'begin factor = rb(settings.fetch(:factor, "1")); rb(Integer(factor) + 1) end',
        settings: {factor: "2"}
      )
    ).to eq(3)
    contextlib = PythonCall.import("contextlib")
    with_expr = PythonCall.pyexpr(
      <<~RUBY,
        with contextlib.nullcontext(7) do |value|
          value + 1
        end
      RUBY
      contextlib: contextlib
    )
    expect(with_expr.to_i).to eq(8)
    expect(
      PythonCall.pyexpr(
        <<~RUBY,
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
        xs: PythonCall.pylist([1, 2, 3])
      ).to_i
    ).to eq(6)

    expect(
      PythonCall.pyexpr(
        <<~RUBY
          if true
            7
          else
            8
          end
        RUBY
      ).to_i
    ).to eq(7)
    expect(PythonCall.pyis(PythonCall.pyexpr("1 if false"), PythonCall.pybuiltins.None)).to eq(true)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyexpr("1 unless false"))).to eq(1)

    direct_for_list = PythonCall.pylist([])
    direct_for = PythonCall.pyexpr(
      <<~RUBY,
        for value in xs
          out.append(value * 2)
        end
      RUBY
      xs: PythonCall.pylist([1, 2, 3]),
      out: direct_for_list
    )
    expect(PythonCall.pyis(direct_for, PythonCall.pybuiltins.None)).to eq(true)
    expect(direct_for_list.to_a).to eq([2, 4, 6])

    direct_while_source = PythonCall.pylist([1, 2, 3])
    direct_while_popped = PythonCall.pylist([])
    direct_while = PythonCall.pyexpr(
      <<~RUBY,
        while len(source) > 1
          popped.append(source.pop())
        end
      RUBY
      source: direct_while_source,
      popped: direct_while_popped
    )
    expect(PythonCall.pyis(direct_while, PythonCall.pybuiltins.None)).to eq(true)
    expect(direct_while_source.to_a).to eq([1])
    expect(direct_while_popped.to_a).to eq([3, 2])
    expect(
      PythonCall.pyexpr(
        <<~RUBY,
          listfor(xs) do |x|
            rb(x.to_i * 10) if x % 2 == 0
          end
        RUBY
        xs: PythonCall.pylist([1, 2, 3, 4])
      ).to_a
    ).to eq([20, 40])
    expect(
      PythonCall.pyconvert(
        Array,
        PythonCall.pyexpr(
          <<~RUBY,
            tuplefor(xs) do |x|
              x + 1
            end
          RUBY
          xs: PythonCall.pylist([1, 2, 3])
        )
      )
    ).to eq([2, 3, 4])
    expect(
      PythonCall.pyconvert(
        Set,
        PythonCall.pyexpr(
          <<~RUBY,
            setfor(xs) do |x|
              x % 2
            end
          RUBY
          xs: PythonCall.pylist([1, 2, 3, 4])
        )
      )
    ).to eq(Set[0, 1])
    expect(
      PythonCall.pyexpr(
        <<~RUBY,
          dictfor(xs) do |x|
            [x, x * x] if x > 1
          end
        RUBY
        xs: PythonCall.pylist([1, 2, 3])
      ).to_h
    ).to eq({2 => 4, 3 => 9})
    expect do
      PythonCall.pyexpr(
        <<~RUBY,
          dictfor(xs) do |x|
            x
          end
        RUBY
        xs: PythonCall.pylist([1, 2, 3])
      )
    end.to raise_error(TypeError)
    iter_calls = PythonCall.pylist([])
    lazy = PythonCall.pyexpr(
      <<~RUBY,
        iterfor(xs) do |x|
          iter_calls.append(x)
          x * 10 if x > 1
        end
      RUBY
      xs: PythonCall.pylist([1, 2, 3]),
      iter_calls: iter_calls
    )
    expect(iter_calls.to_a).to eq([])
    expect(PythonCall.pyexpr("sum(values)", values: lazy).to_i).to eq(50)
    expect(iter_calls.to_a).to eq([1, 2, 3])
    expect(PythonCall.pyconvert(Array, PythonCall.pyexpr("tuple(values)", values: lazy))).to eq([])

    assign_state = {}
    expect(
      PythonCall.pyexpr(
        <<~RUBY,
          begin
            total = 40
            total += 2
          end
        RUBY
        env: assign_state
      ).to_i
    ).to eq(42)
    expect(assign_state[:total].to_i).to eq(42)
    expect(PythonCall.pyexpr("total += 8", env: assign_state).to_i).to eq(50)
    expect(assign_state[:total].to_i).to eq(50)

    holder = Struct.new(:value).new(0)
    box = PythonCall.pyeval("type('Box', (), {})()")
    values = [1, 2, 3]
    items = PythonCall.pylist([1, 2, 3])
    expect(PythonCall.pyexpr("box.value = 3", box: box).to_i).to eq(3)
    expect(PythonCall.pyexpr("box.value += 4", box: box).to_i).to eq(7)
    expect(box.value.to_i).to eq(7)
    expect(PythonCall.pyexpr("items[1] += 5", items: items).to_i).to eq(7)
    expect(items.to_a).to eq([1, 7, 3])
    expect(PythonCall.pyexpr("rb(begin holder.value = 7; holder.value end)", holder: holder)).to eq(7)
    expect(PythonCall.pyexpr("rb(begin values[1] = 9; values[1] end)", values: values)).to eq(9)
    expect(PythonCall.pyexpr("rb(holder.value += 2)", holder: holder)).to eq(9)
    expect(PythonCall.pyexpr("rb(values[1] += 5)", values: values)).to eq(14)
    expect(PythonCall.pyexpr("setattr box, 'value', 11", box: box)).to eq(nil)
    expect(box.value.to_i).to eq(11)
    expect(PythonCall.pyexpr("delattr box, 'value'", box: box)).to eq(nil)
    expect(PythonCall.pyhasattr(box, "value")).to eq(false)
    expect(holder.value).to eq(9)
    expect(values).to eq([1, 14, 3])
    expect { PythonCall.pyexpr("jl(Math::PI)") }.to raise_error(NameError)

    compiled = 2.times.map { PythonCall.pyexpr('pycompile "2 + 3"') }
    expect(compiled[0].equal?(compiled[1])).to eq(true)

    uncached = 2.times.map { PythonCall.pyexpr('pycompile "2 + 3", cached: false') }
    expect(uncached[0].equal?(uncached[1])).to eq(false)

    compile_line = __LINE__ + 1
    compile_filename = PythonCall.pyexpr('pycompile "2 + 3"').co_filename.to_s
    expect(compile_filename).to eq("#{__FILE__}:#{compile_line}")

    scope = PythonCall.pydict({})
    pyexec_result = PythonCall.pyexpr('pyexec :total, "total = 40 + 2", scope, scope', scope: scope)
    expect(pyexec_result.to_i).to eq(42)
    expect(PythonCall.pygetitem(scope, "total").to_i).to eq(42)

    expect { PythonCall.pyexpr("missing_name") }.to raise_error(NameError)
  end

  it "supports a Ruby-native pyexecdsl lowering helper for @py-style statements" do
    state = {}
    total = PythonCall.pyexecdsl(
      <<~RUBY,
        total = 0
        for value in xs
          total = total + value
        end
        total
      RUBY
      state,
      xs: PythonCall.pylist([1, 2, 3])
    )
    expect(total).to be_a(PythonCall::Py)
    expect(PythonCall.pyconvert(Integer, total)).to eq(6)
    expect(state[:total]).to be_a(PythonCall::Py)
    expect(PythonCall.pyconvert(Integer, state[:total])).to eq(6)

    while_result = PythonCall.pyexecdsl(<<~RUBY)
      i = 0
      while i < 3
        i = i + 1
      end
      i
    RUBY
    expect(PythonCall.pyconvert(Integer, while_result)).to eq(3)

    branch = PythonCall.pyexecdsl(
      <<~RUBY,
        if x
          "a"
        elsif y
          "b"
        else
          "c"
        end
      RUBY
      {x: PythonCall.pybuiltins.None, y: PythonCall.pybuiltins.True}
    )
    expect(PythonCall.pyconvert(String, branch)).to eq("b")
    expect(PythonCall.pyis(PythonCall.pyexecdsl("if false\n  1\nend"), PythonCall.pybuiltins.None)).to eq(true)

    obj = PythonCall.pyeval("type('Box', (), {})()")
    items = PythonCall.pylist([1, 2, 3])
    item_result = PythonCall.pyexecdsl(
      <<~RUBY,
        obj.foo = "bar"
        items[1] = 99
        items[1]
      RUBY
      {obj: obj, items: items}
    )
    expect(PythonCall.pyconvert(String, obj.foo)).to eq("bar")
    expect(PythonCall.pyconvert(Integer, PythonCall.pygetitem(items, 1))).to eq(99)
    expect(PythonCall.pyconvert(Integer, item_result)).to eq(99)

    imported = PythonCall.pyexecdsl(
      <<~RUBY,
        counter = from "collections", :Counter
        counts = counter words
        counts.update docs: 3
        del counts["python"]
        counts
      RUBY
      {words: %w[ruby python ruby docs ruby python]}
    )
    expect(imported.most_common(2).to_a).to eq([["docs", 4], ["ruby", 3]])

    bindings = {}
    PythonCall.pyexecdsl(
      <<~RUBY,
        import sys
        import collections, as: :_collections
        from collections, Counter, defaultdict: :DefaultDict
      RUBY
      env: bindings
    )
    expect(bindings[:sys].version_info[0].to_i).to be >= 3
    expect(bindings[:_collections].Counter.call(%w[a b a])["a"].to_i).to eq(2)
    expect(bindings[:Counter].call(%w[a b a])["a"].to_i).to eq(2)
    expect(PythonCall.pyhasattr(bindings[:DefaultDict], "__call__")).to eq(true)

    richer_imports = {}
    PythonCall.pyexecdsl(
      <<~RUBY,
        import sys: :_sys, collections: :_collections2
        import ["sys", :_sys2], ["sys", :_sys3]
        from sys, version_info, [:modules, :_mods], [:version_info, :_ver]
        from pathlib, Path.cwd, [Path.home, :path_home]
      RUBY
      env: richer_imports
    )
    expect(PythonCall.pyis(richer_imports[:_sys], PythonCall.import("sys"))).to eq(true)
    expect(PythonCall.pyis(richer_imports[:_sys2], richer_imports[:_sys3])).to eq(true)
    expect(PythonCall.pyis(richer_imports[:_collections2], PythonCall.import("collections"))).to eq(true)
    expect(PythonCall.pyis(richer_imports[:version_info], richer_imports[:_ver])).to eq(true)
    expect(PythonCall.pyis(richer_imports[:_mods], PythonCall.import("sys").modules)).to eq(true)
    expect(richer_imports[:cwd].call.to_s).to eq(PythonCall.from("pathlib", "Path.cwd").call.to_s)
    expect(richer_imports[:path_home].call.to_s).to eq(PythonCall.from("pathlib", "Path.home").call.to_s)

    spliced_total = PythonCall.pyexecdsl(
      <<~RUBY,
        data = rb([1, 2, factor])
        total = 0
        for value in data
          total = total + value
        end
        total
      RUBY
      factor: 10
    )
    expect(spliced_total.to_i).to eq(13)

    host_scope = {}
    host_scoped = PythonCall.pyexecdsl(
      <<~RUBY,
        value = rb(begin tmp = 1; tmp + 2 end)
        value
      RUBY
      env: host_scope
    )
    expect(host_scoped.to_i).to eq(3)
    expect(host_scope[:tmp]).to eq(1)

    doubled_total = PythonCall.pyexecdsl(
      <<~RUBY,
        doubled = rb do
          values.map { |x| x * 2 }
        end
        sum(doubled)
      RUBY
      values: [1, 2, 3]
    )
    expect(doubled_total.to_i).to eq(12)

    chunked_total = PythonCall.pyexecdsl(
      <<~RUBY,
        grouped = rb do
          values.each_slice(2).map { |first, second| first + (second || 0) }
        end
        sum(grouped)
      RUBY
      values: [1, 2, 3]
    )
    expect(chunked_total.to_i).to eq(6)

    with_scope = {}
    with_total = PythonCall.pyexecdsl(
      <<~RUBY,
        import io
        with io.StringIO("ruby\npython\n") do |f|
          first = f.readline().strip()
          second = f.readline().strip()
          pair = first + " + " + second
        end
        pair
      RUBY
      env: with_scope
    )
    expect(PythonCall.pyconvert(String, with_total)).to eq("ruby + python")
    expect(PythonCall.pyconvert(String, with_scope[:pair])).to eq("ruby + python")
    expect(with_scope).not_to have_key(:f)

    accumulating_scope = {}
    accumulated = PythonCall.pyexecdsl(
      <<~RUBY,
        value = rb(begin total = 0; values.each { |x| total += x }; total end)
        value
      RUBY
      env: accumulating_scope,
      values: [1, 2, 3]
    )
    expect(accumulated.to_i).to eq(6)
    expect(accumulating_scope[:total]).to eq(6)

    deleted_attr = PythonCall.pyeval("type('Box', (), {})()")
    PythonCall.pyexecdsl(
      <<~RUBY,
        target.foo = "bar"
        del target.foo
      RUBY
      {target: deleted_attr}
    )
    expect(PythonCall.pyhasattr(deleted_attr, "foo")).to eq(false)
  end

  it "supports Ruby-native Py conversion and instance-check conveniences" do
    expect(PythonCall.pyint("12").to_i).to eq(12)
    expect(PythonCall.pyfloat("1.25").to_f).to eq(1.25)
    expect(PythonCall.pycomplex(1, 2).to_c).to eq(Complex(1, 2))
    expect(PythonCall.pyfraction(3, 4).to_r).to eq(Rational(3, 4))
    expect(PythonCall.py([1, 2, 3]).to_a).to eq([1, 2, 3])
    expect(PythonCall.pydict({"a" => 1}).to_h).to eq({"a" => 1})

    counter_class = PythonCall.pyimport("collections").Counter
    counts = counter_class.call(%w[ruby python ruby docs ruby python])
    expect(counts.most_common(2).to_a).to eq([["ruby", 3], ["python", 2]])
    counts.update(docs: 3)
    expect(counts["docs"].to_i).to eq(4)
    expect(counts.isinstance?(counter_class)).to eq(true)
    expect(PythonCall.pybuiltins.int.issubclass?(PythonCall.pybuiltins.object)).to eq(true)
  end

  it "supports Ruby-native Py enumeration conveniences" do
    values = PythonCall.py([1, 2, 3])
    expect(values.each.map(&:to_i)).to eq([1, 2, 3])
    expect(values.each.to_a.map(&:to_i)).to eq([1, 2, 3])
    expect(values.size).to eq(3)
    expect(values.length).to eq(3)
    expect(values.empty?).to eq(false)
    expect(values.include?(2)).to eq(true)
    expect(PythonCall.py([]).empty?).to eq(true)

    keys = PythonCall.pydict({"a" => 1, "b" => 2}).keys.call
    expect(keys.each.map(&:to_s).sort).to eq(%w[a b])
  end

  it "supports scalar constructors, boolean helpers, and compile/print" do
    expect(PythonCall.pyconvert(Object, PythonCall.pybool(0))).to eq(false)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyint("12"))).to eq(12)
    expect(PythonCall.pyconvert(Float, PythonCall.pyfloat("1.25"))).to eq(1.25)
    expect(PythonCall.pyconvert(Array, PythonCall.pybytes([65, 66, 67]))).to eq([65, 66, 67])
    expect(PythonCall.pyconvert(String, PythonCall.pybytes("\x00\xffrb".b)).bytes).to eq([0, 255, 114, 98])

    expect(PythonCall.pyall([true, true, 1])).to eq(true)
    expect(PythonCall.pyany([false, nil, 2])).to eq(true)
    expect(PythonCall.pynot([])).to eq(true)

    code = PythonCall.pycompile("2 + 3")
    expect(PythonCall.pyconvert(Integer, PythonCall.pyeval(code))).to eq(5)
    exec_code = PythonCall.pycompile("x = 4\ny = 5", "<string>", "exec", 0, true)
    scope = PythonCall.pydict({})
    expect(PythonCall.pyexec(exec_code, scope, scope)).to be_nil
    expect(PythonCall.pyconvert(Integer, PythonCall.pygetitem(scope, "x"))).to eq(4)
    expect(PythonCall.pyconvert(Integer, PythonCall.pygetitem(scope, "y"))).to eq(5)
    expect(PythonCall.pyprint("pythoncall.rb smoke")).to be_nil
  end

  it "supports additional core constructors and date/time helpers" do
    expect(PythonCall.pyconvert(String, PythonCall.pyascii("a\nb"))).to include("\\n")

    z = PythonCall.pycomplex(1, 2)
    expect(PythonCall.pyconvert(Float, z.real)).to eq(1.0)
    expect(PythonCall.pyconvert(Float, z.imag)).to eq(2.0)

    frac = PythonCall.pyfraction(3, 4)
    expect(PythonCall.pyconvert(String, PythonCall.pystr(frac))).to eq("3/4")
    expect(PythonCall.pyconvert(Rational, frac)).to eq(Rational(3, 4))

    date = PythonCall.pydate(2026, 3, 6)
    time = PythonCall.pytime(12, 30, 5)
    dt = PythonCall.pydatetime(2026, 3, 6, 12, 30, 5)
    expect(PythonCall.pyconvert(String, PythonCall.pystr(date))).to eq("2026-03-06")
    expect(PythonCall.pyconvert(String, PythonCall.pystr(time))).to eq("12:30:05")
    expect(PythonCall.pyconvert(String, PythonCall.pystr(dt))).to start_with("2026-03-06 12:30:05")
    expect(PythonCall.pyconvert(Date, date)).to eq(Date.new(2026, 3, 6))
    expect(PythonCall.pyconvert(DateTime, dt)).to eq(DateTime.civil(2026, 3, 6, 12, 30, 5))

    frozen = PythonCall.pyfrozenset([1, 2, 3])
    expect(PythonCall.pycontains(frozen, 2)).to eq(true)
  end

  it "converts Python time and timedelta objects to Ruby analogue value types" do
    py_time = PythonCall.pytime(12, 3, 4, 5)
    time_value = PythonCall.pyconvert(PythonCall::TimeOfDay, py_time)
    preferred_time = PythonCall.pyconvert(Object, py_time)

    expect(time_value).to be_a(PythonCall::TimeOfDay)
    expect(preferred_time).to be_a(PythonCall::TimeOfDay)
    expect(time_value.hour).to eq(12)
    expect(time_value.minute).to eq(3)
    expect(time_value.second).to eq(4)
    expect(time_value.microsecond).to eq(5)
    expect(time_value.millisecond).to eq(0)
    expect(time_value.microsecond_remainder).to eq(5)

    aware_time = PythonCall.pyeval("__import__('datetime').time(12, 0, tzinfo=__import__('datetime').timezone.utc)")
    expect { PythonCall.pyconvert(PythonCall::TimeOfDay, aware_time) }.to raise_error(TypeError)

    py_delta = PythonCall.pyeval("__import__('datetime').timedelta(days=1, seconds=2, microseconds=3)")
    delta_value = PythonCall.pyconvert(PythonCall::TimeDelta, py_delta)
    preferred_delta = PythonCall.pyconvert(Object, py_delta)
    micro_delta = PythonCall.pyconvert(PythonCall::NumpyDates::Microsecond, py_delta)
    nano_delta = PythonCall.pyconvert(PythonCall::NumpyDates::Nanosecond, py_delta)

    expect(delta_value).to be_a(PythonCall::TimeDelta)
    expect(preferred_delta).to be_a(PythonCall::TimeDelta)
    expect(delta_value.total_microseconds).to eq(86_402_000_003)
    expect(delta_value.to_r).to eq(Rational(86_402_000_003, 1_000_000))
    expect(micro_delta).to eq(PythonCall::NumpyDates::Microsecond.new(86_402_000_003))
    expect(nano_delta).to eq(PythonCall::NumpyDates::Nanosecond.new(86_402_000_003_000))

    py_ms = PythonCall.pyeval("__import__('datetime').timedelta(seconds=1, microseconds=2_000)")
    py_sec = PythonCall.pyeval("__import__('datetime').timedelta(days=1, seconds=2)")
    py_inexact = PythonCall.pyeval("__import__('datetime').timedelta(microseconds=1)")
    py_huge = PythonCall.pyeval("__import__('datetime').timedelta(days=106751)")

    expect(PythonCall.pyconvert(PythonCall::NumpyDates::Millisecond, py_ms)).to eq(PythonCall::NumpyDates::Millisecond.new(1_002))
    expect(PythonCall.pyconvert(PythonCall::NumpyDates::Second, py_sec)).to eq(PythonCall::NumpyDates::Second.new(86_402))
    expect { PythonCall.pyconvert(PythonCall::NumpyDates::Millisecond, py_inexact) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(PythonCall::NumpyDates::Second, py_inexact) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(PythonCall::NumpyDates::Nanosecond, py_huge) }.to raise_error(TypeError)
  end

  it "supports a Ruby analogue of Julia Missing and pandas.NA conversions" do
    expect(PythonCall.missing).to equal(PythonCall::MISSING)
    expect(PythonCall::MISSING).to be_a(PythonCall::Missing)
    expect(PythonCall.pyconvert(PythonCall::Missing, PythonCall.pybuiltins.None)).to equal(PythonCall::MISSING)
    expect(PythonCall.pyconvert(PythonCall::Missing, PythonCall.pyfloat(Float::NAN))).to equal(PythonCall::MISSING)
    expect { PythonCall.pyconvert(PythonCall::Missing, PythonCall.pyfloat(1.25)) }.to raise_error(TypeError)

    pd = PythonCall.pyimport("pandas")
    na = PythonCall.pygetattr(pd, "NA")
    expect(PythonCall.pyconvert(Object, na)).to equal(PythonCall::MISSING)
    expect(PythonCall.pyconvert(PythonCall::Missing, na)).to equal(PythonCall::MISSING)
    expect(PythonCall.pyconvert(NilClass, na)).to be_nil
  end

  it "rejects lossy datetime to Date conversion" do
    expect { PythonCall.pyconvert(Date, PythonCall.pydatetime(2026, 3, 6, 12, 30, 5)) }.to raise_error(TypeError)
  end

  it "rejects aware datetime conversion and falls back to Py for broad requests" do
    aware_datetime = PythonCall.pyeval("__import__('datetime').datetime(2026, 3, 6, 12, 30, 5, tzinfo=__import__('datetime').timezone.utc)")

    expect { PythonCall.pyconvert(DateTime, aware_datetime) }.to raise_error(TypeError)
    expect(PythonCall.pyconvert(Object, aware_datetime)).to be_a(PythonCall::Py)
  end

  it "supports pyrowlist and pycollist helpers" do
    matrix = [[1, 2], [3, 4]]
    rows = PythonCall.pyrowlist(matrix)
    cols = PythonCall.pycollist(matrix)

    rows_arr = PythonCall.pyconvert(PythonCall.pyarrayof(PythonCall.pyarrayof(Integer)), rows)
    cols_arr = PythonCall.pyconvert(PythonCall.pyarrayof(PythonCall.pyarrayof(Integer)), cols)

    expect(rows_arr).to eq([[1, 2], [3, 4]])
    expect(cols_arr).to eq([[1, 3], [2, 4]])
  end

  it "converts Python range objects to Ruby StepRange and unit Range targets" do
    step_range = PythonCall.pyconvert(PythonCall::StepRange, PythonCall.pyrange(3, 9, 2))
    expect(step_range).to be_a(PythonCall::StepRange)
    expect(step_range.first).to eq(3)
    expect(step_range.step).to eq(2)
    expect(step_range.last).to eq(8)
    expect(step_range.to_a).to eq([3, 5, 7])

    descending = PythonCall.pyconvert(Object, PythonCall.pyrange(5, 0, -2))
    expect(descending).to be_a(PythonCall::StepRange)
    expect(descending.to_a).to eq([5, 3, 1])

    unit_range = PythonCall.pyconvert(Range, PythonCall.pyrange(2, 6))
    expect(unit_range).to eq(2...6)
    expect(unit_range.to_a).to eq([2, 3, 4, 5])

    preferred = PythonCall.pyconvert(Object, PythonCall.pyrange(4))
    expect(preferred).to be_a(PythonCall::StepRange)
    expect(preferred.to_a).to eq([0, 1, 2, 3])

    expect { PythonCall.pyconvert(Range, PythonCall.pyrange(1, 6, 2)) }.to raise_error(TypeError)
  end

  it "supports arithmetic/comparison/bitwise operator helpers" do
    expect(PythonCall.pyconvert(Integer, PythonCall.pyabs(-5))).to eq(5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyneg(5))).to eq(-5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pypos(-5))).to eq(-5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyindex(7))).to eq(7)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyinv(2))).to eq(-3)

    expect(PythonCall.pyconvert(Integer, PythonCall.pyadd(2, 3))).to eq(5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pysub(9, 4))).to eq(5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pymul(3, 4))).to eq(12)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyfloordiv(7, 3))).to eq(2)
    expect(PythonCall.pyconvert(Float, PythonCall.pytruediv(7, 2))).to eq(3.5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pymod(10, 3))).to eq(1)
    expect(PythonCall.pyconvert(Array, PythonCall.pydivmod(10, 3))).to eq([3, 1])
    expect(PythonCall.pyconvert(Integer, PythonCall.pypow(2, 5))).to eq(32)
    expect(PythonCall.pyconvert(Integer, PythonCall.pylshift(3, 2))).to eq(12)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyrshift(12, 2))).to eq(3)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyand(6, 3))).to eq(2)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyxor(6, 3))).to eq(5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyor(6, 3))).to eq(7)

    expect(PythonCall.pyconvert(Object, PythonCall.pyeq(2, 2))).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pyne(2, 3))).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pyle(2, 3))).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pylt(2, 3))).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pyge(3, 3))).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pygt(4, 3))).to eq(true)
  end

  it "supports in-place operator helpers" do
    py_list = PythonCall.py([1, 2])
    PythonCall.pyiadd(py_list, [3, 4])
    expect(PythonCall.pyconvert(Array, py_list)).to eq([1, 2, 3, 4])

    expect(PythonCall.pyconvert(Integer, PythonCall.pyisub(10, 4))).to eq(6)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyimul(3, 5))).to eq(15)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyifloordiv(7, 3))).to eq(2)
    expect(PythonCall.pyconvert(Float, PythonCall.pyitruediv(7, 2))).to eq(3.5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyimod(10, 3))).to eq(1)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyipow(2, 4))).to eq(16)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyilshift(2, 3))).to eq(16)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyirshift(16, 2))).to eq(4)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyiand(6, 3))).to eq(2)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyixor(6, 3))).to eq(5)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyior(6, 3))).to eq(7)
  end

  it "only treats missing attrs and items as absent" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbAttrRuntimeError:
            def __getattr__(self, name):
                raise RuntimeError("attr boom")

        class _PythonCallRbItemRuntimeError:
            def __getitem__(self, key):
                raise RuntimeError("item boom")
      PY
      main_dict,
      main_dict
    )

    attr_obj = main._PythonCallRbAttrRuntimeError.call
    item_obj = main._PythonCallRbItemRuntimeError.call

    expect { PythonCall.pyhasattr(attr_obj, "x") }.to raise_error(PythonCall::PythonError)
    expect { PythonCall.pyhasitem(item_obj, "x") }.to raise_error(PythonCall::PythonError)
  end

  it "supports extended pyimport forms" do
    math, counter = PythonCall.pyimport("math", {"collections" => "Counter"})
    counter_cls, defaultdict_cls = PythonCall.pyimport("collections" => ["Counter", "defaultdict"])
    collections = PythonCall.import("collections")
    from_counter = PythonCall.from("collections", :Counter)
    from_counter_2, from_defaultdict = PythonCall.from("collections", :Counter, :defaultdict)
    from_path_cwd = PythonCall.from("pathlib", "Path.cwd")

    expect(PythonCall.pyconvert(Float, math.pi)).to be_within(1e-12).of(Math::PI)
    expect(PythonCall.pyconvert(String, counter.__name__)).to eq("Counter")
    expect(PythonCall.pyconvert(String, counter_cls.__name__)).to eq("Counter")
    expect(PythonCall.pyconvert(String, defaultdict_cls.__name__)).to eq("defaultdict")
    expect(PythonCall.pyconvert(String, collections.Counter.__name__)).to eq("Counter")
    expect(PythonCall.pyconvert(String, from_counter.__name__)).to eq("Counter")
    expect(PythonCall.pyconvert(String, from_counter_2.__name__)).to eq("Counter")
    expect(PythonCall.pyconvert(String, from_defaultdict.__name__)).to eq("defaultdict")
    expect(PythonCall.pyconvert(String, from_path_cwd.__name__)).to eq("cwd")
    expect { PythonCall.from("collections") }.to raise_error(ArgumentError)
  end

  it "supports pywith context manager helpers" do
    contextlib = PythonCall.pyimport("contextlib")
    suppress = PythonCall.pycall(contextlib.suppress, PythonCall.pybuiltins.ValueError)
    raiser = PythonCall.pyeval("lambda: (_ for _ in ()).throw(ValueError('boom'))")

    value = PythonCall.pywith(suppress, :suppressed) do |_manager|
      PythonCall.pycall(raiser)
    end
    expect(value).to eq(:suppressed)

    via_block = PythonCall.pywith(PythonCall.pycall(contextlib.nullcontext, 123)) do |entered|
      PythonCall.pyconvert(Integer, entered)
    end
    via_callable = PythonCall.pywith(
      ->(entered) { PythonCall.pyconvert(Integer, entered) + 1 },
      PythonCall.pycall(contextlib.nullcontext, 123)
    )
    expect(via_block).to eq(123)
    expect(via_callable).to eq(124)
  end

  it "wraps Python exceptions as PyException objects" do
    builtins = PythonCall.pybuiltins
    py_exc_value = builtins.ValueError.call("boom")

    exc = PythonCall.pyconvert(PythonCall::PyException, py_exc_value)
    preferred = PythonCall.pyconvert(Object, py_exc_value)

    expect(exc).to be_a(PythonCall::PyException)
    expect(preferred).to be_a(PythonCall::PyException)
    expect(PythonCall.ispy(exc)).to eq(true)
    expect(exc.t).to be_a(PythonCall::Py)
    expect(exc.v).to be_a(PythonCall::Py)
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(exc.t, "__name__"))).to eq("ValueError")
    expect(PythonCall.pyconvert(String, PythonCall.pystr(exc.v))).to eq("boom")
    expect(PythonCall.pyis(PythonCall.py(exc), py_exc_value)).to eq(true)
  end

  it "raises PythonError as a PyException subclass with Python objects attached" do
    error = nil

    begin
      PythonCall.pyeval("1 / 0")
    rescue PythonCall::PythonError => e
      error = e
    end

    expect(error).to be_a(PythonCall::PythonError)
    expect(error).to be_a(PythonCall::PyException)
    expect(error.context).to eq("PyObject_Call")
    expect(error.t).to be_a(PythonCall::Py)
    expect(error.v).to be_a(PythonCall::Py)
    expect(error.b).to be_a(PythonCall::Py)
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(error.t, "__name__"))).to eq("ZeroDivisionError")
    expect(error.formatted_traceback).to include("ZeroDivisionError")
  end

  it "exposes top-level wrapper aliases and pyconvert result helpers" do
    expect(PythonCall::PyList).to eq(PythonCall::Wrap::PyList)
    expect(PythonCall::PyDict).to eq(PythonCall::Wrap::PyDict)
    expect(PythonCall::PySet).to eq(PythonCall::Wrap::PySet)
    expect(PythonCall::PyArray).to eq(PythonCall::Wrap::PyArray)
    expect(PythonCall::PyIO).to eq(PythonCall::Wrap::PyIO)
    expect(PythonCall::PyIterable).to eq(PythonCall::Wrap::PyIterable)
    expect(PythonCall::PyTable).to eq(PythonCall::Wrap::PyTable)
    expect(PythonCall::PyPandasDataFrame).to eq(PythonCall::Wrap::PyPandasDataFrame)
    expect(PythonCall.pyconvert_return(5)).to eq(5)
    expect(PythonCall.pyconvert_unconverted).to equal(PythonCall::Convert::UNCONVERTED)
  end

  it "exposes runtime metadata helpers and config defaults" do
    PythonCall.init

    expect(PythonCall::CONFIG.meta).to eq("")
    expect(PythonCall::CONFIG.auto_sys_last_traceback).to eq(true)
    expect(PythonCall::CONFIG.auto_fix_qt_plugin_path).to eq(true)

    expect(PythonCall.python_executable_path).to be_a(String)
    expect(PythonCall.python_library_path).to be_a(String)
    expect(PythonCall.python_library_handle).not_to be_nil
    expect(PythonCall.python_version).to be_a(Gem::Version)
    expect(PythonCall.python_version.segments.fetch(0)).to eq(3)
  end

  it "supports Julia-style pyconst caching" do
    fetch_dict = -> { PythonCall.pyconst { {"answer" => 42} } }
    cached_a = fetch_dict.call
    cached_b = fetch_dict.call

    expect(cached_a).to equal(cached_b)
    expect(PythonCall.pyconvert(Hash, cached_a)).to eq("answer" => 42)
    expect(PythonCall.pyconvert(Object, PythonCall.pyis(cached_a, cached_b))).to eq(true)

    keyed_a = PythonCall.pyconst(key: :pyconst_key_a) { {"answer" => 42} }
    keyed_b = PythonCall.pyconst(key: :pyconst_key_b) { {"answer" => 42} }
    expect(keyed_a).not_to equal(keyed_b)
    expect(PythonCall.pyconvert(Object, PythonCall.pyis(keyed_a, keyed_b))).to eq(false)

    fetch_string = -> { PythonCall.pyconst("pythoncall-pyconst-demo") }
    interned_a = fetch_string.call
    interned_b = fetch_string.call
    sys = PythonCall.pyimport("sys")
    expect(interned_a).to equal(interned_b)
    expect(PythonCall.pyconvert(Object, PythonCall.pyis(interned_a, PythonCall.pycall(sys.intern, "pythoncall-pyconst-demo")))).to eq(true)

    expect { PythonCall.pyconst }.to raise_error(ArgumentError)
    expect { PythonCall.pyconst(1) { 2 } }.to raise_error(ArgumentError)
  end

  it "supports Py lifecycle helpers and unsafe iterator advancement" do
    expect(PythonCall.pyisnull(PythonCall::PyNULL)).to eq(true)
    expect(PythonCall.getptr(PythonCall::PyNULL)).to eq(0)

    src = PythonCall.py(123)
    dst = PythonCall.pynew

    expect(PythonCall.pyisnull(dst)).to eq(true)

    PythonCall.pycopy!(dst, src)
    expect(PythonCall.pyisnull(dst)).to eq(false)
    expect(PythonCall.getptr(dst)).to eq(PythonCall.getptr(src))
    expect(PythonCall.pyconvert(Integer, dst)).to eq(123)

    PythonCall.pydel!(dst)
    expect(PythonCall.pyisnull(dst)).to eq(true)

    iter_obj = PythonCall.pyiter([1])
    expect(PythonCall.pyconvert(Integer, PythonCall.unsafe_pynext(iter_obj))).to eq(1)
    expect(PythonCall.pyisnull(PythonCall.unsafe_pynext(iter_obj))).to eq(true)
  end

  it "exposes ispy and PythonError compatibility" do
    py_obj = PythonCall.py(123)
    expect(PythonCall.ispy(py_obj)).to eq(true)
    expect(PythonCall.ispy(123)).to eq(false)
    expect(PythonCall::PythonError < PythonCall::PyException).to eq(true)
  end

  it "uses wrapper-first semantics for mutable sequences" do
    py_list = PythonCall.py([1, 2, 3])
    wrapped = PythonCall.pyconvert(Object, py_list)
    expect(wrapped).to be_a(PythonCall::Wrap::PyList)

    wrapped.push(4)
    expect(PythonCall.pyconvert(Array, py_list)).to eq([1, 2, 3, 4])
  end

  it "uses wrapper-first semantics for mutable mappings" do
    py_dict = PythonCall.py({"a" => 1, "b" => 2})
    wrapped = PythonCall.pyconvert(Object, py_dict)
    expect(wrapped).to be_a(PythonCall::Wrap::PyDict)

    wrapped["c"] = 3
    expect(PythonCall.pyconvert(Hash, py_dict)).to eq("a" => 1, "b" => 2, "c" => 3)
  end

  it "supports non-string keys when converting Ruby Hash to Python dict" do
    key = PythonCall.pytuple(1, 2)
    py_dict = PythonCall.py({1 => "one", key => "pair"})

    roundtrip = PythonCall.pyconvert(Hash, py_dict)
    expect(roundtrip[1]).to eq("one")
    expect(roundtrip[[1, 2]]).to eq("pair")
  end

  it "uses wrapper-first semantics for Python sets" do
    py_set = PythonCall.pyimport("builtins").set([1, 2])
    wrapped = PythonCall.pyconvert(Object, py_set)
    expect(wrapped).to be_a(PythonCall::Wrap::PySet)

    wrapped.add(3)
    expect(PythonCall.pyconvert(Set, py_set)).to eq(Set[1, 2, 3])
  end

  it "defaults canonical mutable wrappers to Py-typed elements" do
    wrapped_list = PythonCall.pyconvert(Object, PythonCall.py([1, 2, 3]))
    expect(wrapped_list[0]).to be_a(PythonCall::Py)
    expect(PythonCall.pyconvert(Integer, wrapped_list[0])).to eq(1)

    wrapped_dict = PythonCall.pyconvert(Object, PythonCall.py({"foo" => 12}))
    expect(wrapped_dict.fetch("foo")).to be_a(PythonCall::Py)
    expect(PythonCall.pyconvert(Integer, wrapped_dict.fetch("foo"))).to eq(12)

    wrapped_set = PythonCall.pyconvert(Object, PythonCall.pyset([1, 2]))
    expect(wrapped_set.each.to_a).to all(be_a(PythonCall::Py))
    expect(wrapped_set.each.to_a.map { |item| PythonCall.pyconvert(Integer, item) }.sort).to eq([1, 2])
  end

  it "supports expanded PyList wrapper helpers" do
    wrapped = PythonCall.pyconvert(PythonCall.pylisttype(Integer), PythonCall.py([1, 2, 3]))
    expect(wrapped).to be_a(PythonCall::Wrap::PyList)
    expect(wrapped.size).to eq(3)
    expect(wrapped).not_to be_empty

    copy = wrapped.copy
    expect(copy).to be_a(PythonCall::Wrap::PyList)
    expect(PythonCall.pyis(copy.py, wrapped.py)).to eq(false)

    expect(copy.push!(4, 5)).to eq(copy)
    expect(copy.pushfirst!(-1, 0)).to eq(copy)
    expect(copy.append!([6, 7])).to eq(copy)
    expect(copy.prepend!([-3, -2])).to eq(copy)
    expect(copy.to_a).to eq([-3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7])
    expect { copy.push!("x") }.to raise_error(TypeError)
    expect(copy.popfirst!).to eq(-3)
    expect(copy.popat!(0)).to eq(-2)
    expect(copy.pop).to eq(7)
    expect(copy.empty!).to eq(copy)
    expect(copy).to be_empty
    expect(wrapped.to_a).to eq([1, 2, 3])
  end

  it "supports expanded PyDict wrapper helpers" do
    wrapped = PythonCall.pyconvert(PythonCall.pydicttype(String, Integer), PythonCall.py({"foo" => 12}))
    expect(wrapped).to be_a(PythonCall::Wrap::PyDict)
    expect(wrapped.size).to eq(1)
    expect(wrapped).not_to be_empty
    expect(wrapped.key?("foo")).to eq(true)
    expect(wrapped.haskey("foo")).to eq(true)
    expect(wrapped.include?("foo")).to eq(true)
    expect(wrapped.fetch("foo")).to eq(12)
    expect(wrapped.fetch("bar", 99)).to eq(99)
    expect(wrapped.fetch("bar") { |key| "missing:#{key}" }).to eq("missing:bar")
    expect(wrapped.get("bar", Array)).to eq([])
    expect { wrapped["bar"] }.to raise_error(KeyError)

    copy = wrapped.copy
    expect(copy).to be_a(PythonCall::Wrap::PyDict)
    expect(PythonCall.pyis(copy.py, wrapped.py)).to eq(false)
    expect(copy.get!("bar", 34)).to eq(34)
    expect(copy.fetch_or_store("baz") { 56 }).to eq(56)
    expect { copy["zap"] = "x" }.to raise_error(TypeError)
    expect(copy.keys.sort).to eq(["bar", "baz", "foo"])
    expect(copy.values.sort).to eq([12, 34, 56])
    expect(copy.delete("baz")).to eq(56)
    expect(copy.delete!(:missing)).to eq(copy)
    expect(copy.clear).to eq(copy)
    expect(copy).to be_empty
    expect(wrapped.to_h).to eq("foo" => 12)
  end

  it "supports expanded PySet wrapper helpers and immutable-set guards" do
    wrapped = PythonCall.pyconvert(PythonCall.pysettype(Integer), PythonCall.pyset([1, 2, 3]))
    expect(wrapped).to be_a(PythonCall::Wrap::PySet)
    expect(wrapped.size).to eq(3)
    expect(wrapped).not_to be_empty
    expect(wrapped.member?(2)).to eq(true)

    copy = wrapped.copy
    expect(copy).to be_a(PythonCall::Wrap::PySet)
    expect(PythonCall.pyis(copy.py, wrapped.py)).to eq(false)
    expect(copy.push!(4, 5)).to eq(copy)
    expect(copy.to_set).to eq(Set[1, 2, 3, 4, 5])
    expect(copy.pop(4.0)).to eq(4)
    expect(copy.pop(99, :missing)).to eq(:missing)
    expect(copy.delete!(5)).to eq(copy)

    removed = copy.pop
    expect([1, 2, 3]).to include(removed)
    expect(copy.include?(removed)).to eq(false)
    expect(copy.empty!).to eq(copy)
    expect(copy).to be_empty
    expect(wrapped.to_set).to eq(Set[1, 2, 3])

    frozen = PythonCall.pyconvert(PythonCall.pysettype(Integer), PythonCall.pyfrozenset([1, 2]))
    expect(frozen).to be_a(PythonCall::Wrap::PySet)
    expect { frozen.push!(3) }.to raise_error(TypeError)
    expect { frozen.delete!(1) }.to raise_error(TypeError)
    expect { frozen.empty! }.to raise_error(TypeError)
  end

  it "supports iterable and io wrappers" do
    iterable = PythonCall.pyconvert(PythonCall::PyIterable, PythonCall.py([1, 2, 3]))
    expect(iterable).to be_a(PythonCall::PyIterable)
    values = iterable.each.to_a
    expect(values).to all(be_a(PythonCall::Py))
    expect(values.map { |item| PythonCall.pyconvert(Integer, item) }).to eq([1, 2, 3])

    typed_iterable = PythonCall.pyconvert(PythonCall.pyiterabletype(Symbol), PythonCall.py(["a", "b"]))
    expect(typed_iterable.each.to_a).to eq([:a, :b])

    io_mod = PythonCall.pyimport("io")
    wrapped_io = PythonCall.pyconvert(PythonCall::PyIO, PythonCall.pycall(io_mod.StringIO, "hello"))
    expect(wrapped_io).to be_a(PythonCall::PyIO)
    expect(wrapped_io.read(2)).to eq("he")
    expect { wrapped_io.tell }.to raise_error(IOError)
    expect(wrapped_io.read(3)).to eq("llo")
    expect(wrapped_io.tell).to eq(5)
    expect(wrapped_io.position).to eq(5)
    wrapped_io.seek(0)
    wrapped_io.skip(2)
    expect(wrapped_io.read(2)).to eq("ll")
    wrapped_io.seekstart
    expect { wrapped_io.skip(-1) }.to raise_error(IOError)
    expect(wrapped_io.readbyte).to eq("h".ord)
    wrapped_io.seekend
    expect(wrapped_io.eof?).to eq(true)
    expect(wrapped_io.open?).to eq(true)
    wrapped_io.close
    expect(wrapped_io.closed?).to eq(true)

    wrapped_binary = PythonCall.pyconvert(PythonCall::PyIO, PythonCall.pycall(io_mod.BytesIO, PythonCall.pybytes([97, 98, 99])))
    expect(wrapped_binary.readbyte).to eq(97)
    wrapped_binary.seekstart
    wrapped_binary.skip(2)
    expect(wrapped_binary.position).to eq(2)
    expect(wrapped_binary.readbyte).to eq(99)
    wrapped_binary.seekstart
    wrapped_binary.writebyte(100)
    wrapped_binary.seekstart
    expect(wrapped_binary.read.bytes).to include(100)

    temp_io = PythonCall.pyconvert(PythonCall::PyIO, PythonCall.pyeval("__import__('tempfile').TemporaryFile(mode='w+b')"))
    expect(temp_io.fd).to be_a(Integer)
    temp_io.close

    value = PythonCall::PyIO.open(PythonCall.pycall(io_mod.StringIO, "abc"), own: false) do |io|
      @captured_pyio_for_release = io
      io.read
    end
    expect(value).to eq("abc")
    expect(@captured_pyio_for_release.py.null?).to eq(true)
  end

  it "uses Julia-style line buffering for PyIO output" do
    io_mod = PythonCall.pyimport("io")

    text_target = PythonCall.pycall(io_mod.StringIO)
    text_io = PythonCall::PyIO.new(text_target, line_buffering: true, buflen: 8)
    expect(text_io.write("a\nb")).to eq(3)
    expect(PythonCall.pyconvert(String, PythonCall.pycall(PythonCall.pygetattr(text_target, "getvalue")))).to eq("a\n")
    text_io.flush
    expect(PythonCall.pyconvert(String, PythonCall.pycall(PythonCall.pygetattr(text_target, "getvalue")))).to eq("a\nb")

    binary_target = PythonCall.pycall(io_mod.BytesIO)
    binary_io = PythonCall::PyIO.new(binary_target, line_buffering: true, buflen: 8)
    expect(binary_io.write("a\nb".b)).to eq(3)
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(PythonCall.pygetattr(binary_target, "getvalue")))).to eq([97, 10])
    binary_io.flush
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(PythonCall.pygetattr(binary_target, "getvalue")))).to eq([97, 10, 98])
  end

  it "handles multibyte text writes across PyIO buffer boundaries" do
    io_mod = PythonCall.pyimport("io")
    target = PythonCall.pycall(io_mod.StringIO)
    wrapped = PythonCall::PyIO.new(target, buflen: 6)

    expect(wrapped.write("touché!")).to eq(8)
    wrapped.flush

    expect(PythonCall.pyconvert(String, PythonCall.pycall(PythonCall.pygetattr(target, "getvalue")))).to eq("touché!")
  end

  it "supports raw-style PyIO partial reads and writes" do
    io_mod = PythonCall.pyimport("io")

    binary = PythonCall::PyIO.new(PythonCall.pycall(io_mod.BytesIO, PythonCall.pybytes([97, 98, 99])))
    expect(binary.readpartial(2).bytes).to eq([97, 98])
    expect(binary.sysread(2).bytes).to eq([99])
    expect { binary.readpartial(1) }.to raise_error(EOFError)
    expect { binary.sysread(1) }.to raise_error(EOFError)

    outbuf = +"seed".b
    binary.rewind
    expect(binary.readpartial(2, outbuf)).to equal(outbuf)
    expect(outbuf.bytes).to eq([97, 98])
    expect(binary.getc).to eq("c".b)
    expect(binary.getc).to be_nil

    sink = PythonCall::PyIO.new(PythonCall.pycall(io_mod.BytesIO))
    expect(sink.syswrite("xy".b)).to eq(2)
    sink.rewind
    expect(sink.read.bytes).to eq([120, 121])

    text = PythonCall::PyIO.new(PythonCall.pycall(io_mod.StringIO, "abc"))
    out = +"seed"
    expect(text.readpartial(2, out)).to equal(out)
    expect(out).to eq("ab")
    expect(text.sysread(2)).to eq("c")
    expect { text.sysread(1) }.to raise_error(EOFError)
    text.rewind
    expect(text.getc).to eq("a")
  end

  it "supports Ruby-style PyIO line and pushback helpers" do
    io_mod = PythonCall.pyimport("io")

    text = PythonCall::PyIO.new(PythonCall.pycall(io_mod.StringIO, "abc\nxyz"))
    expect(text.gets).to eq("abc\n")
    expect(text.gets(2)).to eq("xy")
    expect(text.gets).to eq("z")
    expect(text.gets).to be_nil

    text.rewind
    expect(text.each_line.to_a).to eq(["abc\n", "xyz"])
    expect(text.ungetc("Q")).to be_nil
    expect(text.getc).to eq("Q")
    expect(text.ungetc(?Z)).to be_nil
    expect(text.getc).to eq("Z")

    binary = PythonCall::PyIO.new(PythonCall.pycall(io_mod.BytesIO, PythonCall.pybytes([97, 98])))
    expect(binary.getbyte).to eq(97)
    expect(binary.ungetbyte(120)).to be_nil
    expect(binary.getbyte).to eq(120)
    expect(binary.ungetc("yz".b)).to be_nil
    expect(binary.read.bytes).to eq([121, 122, 98])
  end

  it "uses buffer wrapper semantics for bytearray" do
    py_buffer = PythonCall.pyimport("builtins").bytearray([1, 2, 3])
    wrapped = PythonCall.pyconvert(Object, py_buffer)
    expect(wrapped).to be_a(PythonCall::Wrap::PyArray)

    wrapped[1] = 9
    expect(PythonCall.pyconvert(Array, py_buffer)).to eq([1, 9, 3])
  end

  it "exposes PyArray metadata from Python memoryview" do
    py_buffer = PythonCall.pyimport("builtins").bytearray([1, 2, 3, 4])
    wrapped = PythonCall.pyconvert(Object, py_buffer)

    expect(wrapped.ndim).to eq(1)
    expect(wrapped.shape).to eq([4])
    expect(wrapped.itemsize).to eq(1)
    expect(wrapped.format).to eq("B")
    expect(wrapped.readonly?).to eq(false)
    expect(wrapped.bytesize).to eq(4)
  end

  it "supports multidimensional indexing and Ruby Range slices for PyArray" do
    builtins = PythonCall.pyimport("builtins")
    py_view = PythonCall.pycall(
      builtins.eval,
      "memoryview(bytearray(range(1, 10))).cast('B', (3, 3))",
      PythonCall.pyimport("__main__").__dict__,
      PythonCall.pyimport("__main__").__dict__
    )
    wrapped = PythonCall.pyconvert(Object, py_view)

    expect(wrapped.ndim).to eq(2)
    expect(wrapped[1, 2]).to eq(6)

    wrapped[2, 1] = 99
    expect(wrapped[2, 1]).to eq(99)
  end

  it "supports Ruby Range slices for one-dimensional PyArray" do
    py_buffer = PythonCall.pyimport("builtins").bytearray([10, 20, 30, 40])
    wrapped = PythonCall.pyconvert(Object, py_buffer)

    # Keep a focused 1D slice regression here; mixed multi-dimensional subviews
    # are covered separately below via the wrapper's internal slice path.
    window = wrapped[1..2]
    expect(window).to be_a(PythonCall::Wrap::PyArray)
    expect(window.to_a).to eq([20, 30])
  end

  it "supports explicit PythonCall.pyslice keys for PyArray" do
    py_buffer = PythonCall.pyimport("builtins").bytearray([10, 20, 30, 40])
    wrapped = PythonCall.pyconvert(Object, py_buffer)
    subview = wrapped[PythonCall.pyslice(1, 3)]

    expect(subview).to be_a(PythonCall::Wrap::PyArray)
    expect(subview.to_a).to eq([20, 30])
  end

  it "supports mixed integer and slice subviews for memoryview-backed PyArray" do
    wrapped = PythonCall.pyconvert(
      Object,
      PythonCall.pyeval("memoryview(bytearray(range(1, 10))).cast('B', (3, 3))")
    )

    row = wrapped[1]
    expect(row).to be_a(PythonCall::Wrap::PyArray)
    expect(row.to_a).to eq([4, 5, 6])

    window = wrapped[1, 0..1]
    expect(window).to be_a(PythonCall::Wrap::PyArray)
    expect(window.to_a).to eq([4, 5])

    column = wrapped[0..2, PythonCall.pyslice(1, 2)]
    expect(column).to be_a(PythonCall::Wrap::PyArray)
    expect(column.shape).to eq([3, 1])
    expect(column.to_a).to eq([[2], [5], [8]])
  end

  it "exposes PyArray layout traits" do
    wrapped = PythonCall.pyconvert(
      Object,
      PythonCall.pyeval("memoryview(bytearray(range(1, 10))).cast('B', (3, 3))")
    )

    expect(wrapped.size).to eq([3, 3])
    expect(wrapped.empty?).to eq(false)
    expect(wrapped.mutable?).to eq(true)
    expect(wrapped.pointer).to be_a(Integer)
    expect(wrapped.pointer).to be > 0
    expect(wrapped.element_strides).to eq([3, 1])
    expect(wrapped.c_contiguous?).to eq(true)
    expect(wrapped.f_contiguous?).to eq(false)
    expect(wrapped.contiguous?).to eq(true)
    expect(wrapped.linear?).to eq(false)

    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      return
    end

    fortran = PythonCall::PyArray.new(
      PythonCall.pyeval("__import__('numpy').asfortranarray(__import__('numpy').array([[1, 2], [3, 4]], dtype=__import__('numpy').int32))")
    )
    expect(fortran.element_strides).to eq([1, 2])
    expect(fortran.c_contiguous?).to eq(false)
    expect(fortran.f_contiguous?).to eq(true)
    expect(fortran.contiguous?).to eq(true)
    expect(fortran.linear?).to eq(true)
  end

  it "supports typed PyArray wrapper targets and Julia-style linear constraints" do
    numpy =
      begin
        PythonCall.pyimport("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    c_matrix = PythonCall.pyeval("__import__('numpy').array([[1, 2], [3, 4]], dtype=__import__('numpy').int32)")
    wrapped = PythonCall.pyconvert(
      PythonCall.pymatrixtype(Float, mutable: false, linear: false, raw: Integer),
      c_matrix
    )

    expect(wrapped).to be_a(PythonCall::Wrap::PyArray)
    expect(wrapped.element_type).to eq(Float)
    expect(wrapped.raw_type).to eq(Integer)
    expect(wrapped.linear?).to eq(false)
    expect(wrapped[0, 1]).to eq(2.0)

    wrapped[1, 0] = 7.0
    expect(PythonCall.pyconvert(Integer, PythonCall::Core.pygetitem(wrapped.py, PythonCall.pytuple(1, 0)))).to eq(7)

    expect {
      PythonCall.pyconvert(PythonCall.pymatrixtype(Integer, linear: true, raw: Integer), c_matrix)
    }.to raise_error(TypeError)

    f_matrix = PythonCall.pyeval("__import__('numpy').asfortranarray(__import__('numpy').array([[1, 2], [3, 4]], dtype=__import__('numpy').int32))")
    linear = PythonCall.pyconvert(PythonCall.pymatrixtype(Integer, linear: true, raw: Integer), f_matrix)

    expect(linear).to be_a(PythonCall::Wrap::PyArray)
    expect(linear.linear?).to eq(true)
    expect(linear.f_contiguous?).to eq(true)
  end

  it "infers broad PyArray element types from dtype while preserving explicit Object requests" do
    numpy =
      begin
        PythonCall.pyimport("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    ints = PythonCall.pyconvert(Object, numpy.array.call([1, 2], dtype: numpy.int64))
    expect(ints.element_type).to eq(Integer)
    expect(ints.raw_type).to eq(Integer)
    expect(ints[0]).to eq(1)

    flags = PythonCall.pyconvert(Object, numpy.array.call([true], dtype: numpy.bool_))
    expect(flags.element_type).to eq(:boolean)
    expect(flags.raw_type).to eq(:boolean)
    expect(flags[0]).to eq(true)

    inline_s = PythonCall::NumpyDates::InlineDateTime64[:s]
    timeline = PythonCall.pyconvert(Object, numpy.array.call([numpy.datetime64.call("2024-01-02T03:04:05", "s")]))
    expect(timeline.element_type).to eq(inline_s)
    expect(timeline.raw_type).to eq(inline_s)
    expect(timeline[0]).to eq(inline_s.new(1_704_164_645))

    objects = PythonCall.pyconvert(Object, PythonCall.pyeval("__import__('numpy').array([1], dtype=object)"))
    expect(objects.element_type).to eq(PythonCall::Py)
    expect(objects.raw_type).to eq(PythonCall::Py)
    expect(objects[0]).to be_a(PythonCall::Py)
    expect(objects[0].to_i).to eq(1)

    explicit = PythonCall::PyArray.new(numpy.array.call([1, 2], dtype: numpy.int64), element_type: Object)
    expect(explicit.element_type).to eq(Object)
    expect(explicit.raw_type).to eq(Integer)
    expect(explicit[0]).to eq(1)
  end

  it "routes numpy array -> Array conversion through PyArray-backed rules instead of iterable fallback" do
    numpy =
      begin
        PythonCall.pyimport("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    allow(PythonCall::Convert).to receive(:convert_sequence).and_raise("unexpected numpy iterable fallback")

    typed = PythonCall.pyconvert(PythonCall.pyarrayof(Float), numpy.array.call([1, 2, 3], dtype: numpy.int64))
    expect(typed).to eq([1.0, 2.0, 3.0])

    broad_objects = PythonCall.pyconvert(Array, numpy.array.call([1, 2], dtype: numpy.object_))
    expect(broad_objects).to all(be_a(PythonCall::Py))
    expect(broad_objects.map(&:to_i)).to eq([1, 2])

    broad_temporal = PythonCall.pyconvert(Array, numpy.array.call([numpy.datetime64.call("2024-01-02T03:04:05", "s")]))
    expect(broad_temporal.length).to eq(1)
    expect(broad_temporal.first).to be_a(PythonCall::NumpyDates::InlineDateTime64[:s])
    expect(broad_temporal.first.to_i).to eq(1_704_164_645)
  end

  it "supports typed object PyArray wrappers with explicit raw Py elements" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall.pyeval("__import__('numpy').array(['aa', 'bb'], dtype=object)")
    wrapped = PythonCall.pyconvert(PythonCall.pyvectortype(String, raw: PythonCall::Py), vector)

    expect(wrapped).to be_a(PythonCall::Wrap::PyArray)
    expect(wrapped.element_type).to eq(String)
    expect(wrapped.raw_type).to eq(PythonCall::Py)
    expect(wrapped[0]).to eq("aa")
    expect(wrapped[1]).to eq("bb")

    wrapped[0] = "cc"
    expect(PythonCall.pyconvert(String, PythonCall::Core.pygetitem(wrapped.py, 0))).to eq("cc")
  end

  it "rejects incompatible typed PyArray element requests" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall.pyeval("__import__('numpy').array([1, 2, 3], dtype=__import__('numpy').int32)")

    expect {
      PythonCall.pyconvert(PythonCall.pyvectortype(String, raw: Integer), vector)
    }.to raise_error(TypeError)
  end

  it "supports PyArray wrapping via __array_interface__ without buffer protocol" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes

        class _PythonCallRbArrayInterfaceDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_int * 4)(1, 2, 3, 4)
                self.__array_interface__ = {
                    "shape": (2, 2),
                    "strides": (8, 4),
                    "typestr": "<i4",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }
      PY
      main_dict,
      main_dict
    )

    wrapped = PythonCall.pyconvert(Object, main._PythonCallRbArrayInterfaceDemo.call)
    expect(wrapped).to be_a(PythonCall::Wrap::PyArray)
    expect(wrapped.shape).to eq([2, 2])
    expect(wrapped.format).to eq("<i")
    expect(wrapped[1, 0]).to eq(3)

    wrapped[0, 1] = 9
    expect(wrapped.to_a).to eq([[1, 9], [3, 4]])
  end

  it "supports 16-byte integer PyArray codecs via __array_interface__" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes

        class _PythonCallRbInt128InterfaceDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_ubyte * 16)()
                self._write(-(1 << 100) + 123)
                self.__array_interface__ = {
                    "shape": (1,),
                    "typestr": "<i16",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }

            def _write(self, value):
                payload = int(value).to_bytes(16, "little", signed=True)
                for index, byte in enumerate(payload):
                    self._buf[index] = byte

        class _PythonCallRbUInt128InterfaceDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_ubyte * 16)()
                self._write((1 << 120) + 45)
                self.__array_interface__ = {
                    "shape": (1,),
                    "typestr": "<u16",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }

            def _write(self, value):
                payload = int(value).to_bytes(16, "little", signed=False)
                for index, byte in enumerate(payload):
                    self._buf[index] = byte
      PY
      main_dict,
      main_dict
    )

    signed = PythonCall::PyArray.new(main._PythonCallRbInt128InterfaceDemo.call)
    expect(signed[0]).to eq(-(1 << 100) + 123)
    signed[0] = (1 << 110) + 7
    expect(signed[0]).to eq((1 << 110) + 7)

    typed = PythonCall.pyconvert(
      PythonCall.pyvectortype(Integer, raw: Integer),
      main._PythonCallRbInt128InterfaceDemo.call
    )
    expect(typed).to be_a(PythonCall::Wrap::PyArray)
    expect(typed.raw_type).to eq(Integer)
    expect(typed[0]).to eq(-(1 << 100) + 123)

    unsigned = PythonCall::PyArray.new(main._PythonCallRbUInt128InterfaceDemo.call)
    expect(unsigned[0]).to eq((1 << 120) + 45)
    unsigned[0] = (1 << 127) - 1
    expect(unsigned[0]).to eq((1 << 127) - 1)
  end

  it "supports __array_interface__ object-backed data and None-data memoryview fallback" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbArrayInterfaceDataObjectDemo:
            def __init__(self):
                self._buf = bytearray([1, 2, 3, 4])
                self.__array_interface__ = {
                    "shape": (4,),
                    "typestr": "|u1",
                    "data": memoryview(self._buf),
                    "version": 3,
                }

        class _PythonCallRbArrayInterfaceDataNoneDemo(bytearray):
            def __init__(self):
                super().__init__([5, 6, 7, 8])

            @property
            def __array_interface__(self):
                return {
                    "shape": (4,),
                    "typestr": "|u1",
                    "data": None,
                    "version": 3,
                }
      PY
      main_dict,
      main_dict
    )

    object_data = PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceDataObjectDemo.call)
    expect(object_data.to_a).to eq([1, 2, 3, 4])
    object_data[1] = 9
    expect(object_data.to_a).to eq([1, 9, 3, 4])

    none_data = PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceDataNoneDemo.call)
    expect(none_data.to_a).to eq([5, 6, 7, 8])
    none_data[2] = 11
    expect(none_data.to_a).to eq([5, 6, 11, 8])
  end

  it "rejects unsupported __array_interface__ mask and offset fields" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbArrayInterfaceOffsetDemo:
            def __init__(self):
                self._buf = bytearray([1, 2, 3, 4])
                self.__array_interface__ = {
                    "shape": (3,),
                    "typestr": "|u1",
                    "data": memoryview(self._buf),
                    "offset": 1,
                    "version": 3,
                }

        class _PythonCallRbArrayInterfaceMaskDemo:
            def __init__(self):
                self._buf = bytearray([1, 2, 3, 4])
                self.__array_interface__ = {
                    "shape": (4,),
                    "typestr": "|u1",
                    "data": memoryview(self._buf),
                    "mask": object(),
                    "version": 3,
                }
      PY
      main_dict,
      main_dict
    )

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceOffsetDemo.call)
    }.to raise_error(TypeError)

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceMaskDemo.call)
    }.to raise_error(TypeError)
  end

  it "rejects unsupported __array_interface__ endianness prefixes" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes
        import sys as _pythoncall_rb_sys

        class _PythonCallRbArrayInterfaceEqualsPrefixDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_int * 4)(1, 2, 3, 4)
                self.__array_interface__ = {
                    "shape": (2, 2),
                    "typestr": "=i4",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }

        class _PythonCallRbArrayInterfaceNoPrefixDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_int * 4)(1, 2, 3, 4)
                self.__array_interface__ = {
                    "shape": (2, 2),
                    "typestr": "i4",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }

        class _PythonCallRbArrayInterfaceSwappedDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_int * 4)(1, 2, 3, 4)
                prefix = ">" if _pythoncall_rb_sys.byteorder == "little" else "<"
                self.__array_interface__ = {
                    "shape": (2, 2),
                    "typestr": prefix + "i4",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }
      PY
      main_dict,
      main_dict
    )

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceEqualsPrefixDemo.call)
    }.to raise_error(TypeError)

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceNoPrefixDemo.call)
    }.to raise_error(TypeError)

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceSwappedDemo.call)
    }.to raise_error(TypeError)
  end

  it "rejects unsupported __array_interface__ byte-string and pointer dtypes without buffer fallback" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes

        class _PythonCallRbArrayInterfaceBytesDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_char * 5)(*b"abcde")
                self.__array_interface__ = {
                    "shape": (1,),
                    "typestr": "|S5",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }

        class _PythonCallRbArrayInterfacePointerDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_void_p * 1)(0x1234)
                self.__array_interface__ = {
                    "shape": (1,),
                    "typestr": "|P",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }
      PY
      main_dict,
      main_dict
    )

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayInterfaceBytesDemo.call)
    }.to raise_error(TypeError)

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayInterfacePointerDemo.call)
    }.to raise_error(TypeError)
  end

  it "supports PyArray wrapping via __array_struct__ without buffer protocol" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes

        class _PythonCallRbPyArrayInterface(_pythoncall_rb_ctypes.Structure):
            _fields_ = [
                ("two", _pythoncall_rb_ctypes.c_int),
                ("nd", _pythoncall_rb_ctypes.c_int),
                ("typekind", _pythoncall_rb_ctypes.c_char),
                ("itemsize", _pythoncall_rb_ctypes.c_int),
                ("flags", _pythoncall_rb_ctypes.c_int),
                ("shape", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("strides", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("data", _pythoncall_rb_ctypes.c_void_p),
                ("descr", _pythoncall_rb_ctypes.c_void_p),
            ]

        _pythoncall_rb_capsule_new = _pythoncall_rb_ctypes.pythonapi.PyCapsule_New
        _pythoncall_rb_capsule_new.restype = _pythoncall_rb_ctypes.py_object
        _pythoncall_rb_capsule_new.argtypes = [
            _pythoncall_rb_ctypes.c_void_p,
            _pythoncall_rb_ctypes.c_char_p,
            _pythoncall_rb_ctypes.c_void_p,
        ]

        class _PythonCallRbArrayStructDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_int * 4)(1, 2, 3, 4)
                self._shape = (_pythoncall_rb_ctypes.c_ssize_t * 2)(2, 2)
                self._strides = (_pythoncall_rb_ctypes.c_ssize_t * 2)(8, 4)
                self._interface = _PythonCallRbPyArrayInterface(
                    2,
                    2,
                    b"i",
                    _pythoncall_rb_ctypes.sizeof(_pythoncall_rb_ctypes.c_int),
                    0x0200 | 0x0400,
                    self._shape,
                    self._strides,
                    _pythoncall_rb_ctypes.addressof(self._buf),
                    None,
                )
                self.__array_struct__ = _pythoncall_rb_capsule_new(
                    _pythoncall_rb_ctypes.addressof(self._interface),
                    None,
                    None,
                )
      PY
      main_dict,
      main_dict
    )

    wrapped = PythonCall.pyconvert(Object, main._PythonCallRbArrayStructDemo.call)
    expect(wrapped).to be_a(PythonCall::Wrap::PyArray)
    expect(wrapped.shape).to eq([2, 2])
    expect(wrapped.format).to eq("i")
    expect(wrapped[1, 0]).to eq(3)

    wrapped[0, 1] = 9
    expect(wrapped.to_a).to eq([[1, 9], [3, 4]])
  end

  it "rejects __array_struct__ byte-string dtypes without array-interface fallback" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes

        class _PythonCallRbPyArrayInterface(_pythoncall_rb_ctypes.Structure):
            _fields_ = [
                ("two", _pythoncall_rb_ctypes.c_int),
                ("nd", _pythoncall_rb_ctypes.c_int),
                ("typekind", _pythoncall_rb_ctypes.c_char),
                ("itemsize", _pythoncall_rb_ctypes.c_int),
                ("flags", _pythoncall_rb_ctypes.c_int),
                ("shape", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("strides", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("data", _pythoncall_rb_ctypes.c_void_p),
                ("descr", _pythoncall_rb_ctypes.c_void_p),
            ]

        _pythoncall_rb_capsule_new = _pythoncall_rb_ctypes.pythonapi.PyCapsule_New
        _pythoncall_rb_capsule_new.restype = _pythoncall_rb_ctypes.py_object
        _pythoncall_rb_capsule_new.argtypes = [
            _pythoncall_rb_ctypes.c_void_p,
            _pythoncall_rb_ctypes.c_char_p,
            _pythoncall_rb_ctypes.c_void_p,
        ]

        class _PythonCallRbArrayStructBytesDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_char * 5)(*b"abcde")
                self._shape = (_pythoncall_rb_ctypes.c_ssize_t * 1)(1)
                self._strides = (_pythoncall_rb_ctypes.c_ssize_t * 1)(5)
                self._interface = _PythonCallRbPyArrayInterface(
                    2,
                    1,
                    b"S",
                    5,
                    0x0200 | 0x0400,
                    self._shape,
                    self._strides,
                    _pythoncall_rb_ctypes.addressof(self._buf),
                    None,
                )
                self.__array_struct__ = _pythoncall_rb_capsule_new(
                    _pythoncall_rb_ctypes.addressof(self._interface),
                    None,
                    None,
                )
      PY
      main_dict,
      main_dict
    )

    expect {
      PythonCall::PyArray.new(main._PythonCallRbArrayStructBytesDemo.call)
    }.to raise_error(TypeError)
  end

  it "falls back from __array_struct__ to __array_interface__ for 16-byte integer dtypes" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes

        class _PythonCallRbPyArrayInterface(_pythoncall_rb_ctypes.Structure):
            _fields_ = [
                ("two", _pythoncall_rb_ctypes.c_int),
                ("nd", _pythoncall_rb_ctypes.c_int),
                ("typekind", _pythoncall_rb_ctypes.c_char),
                ("itemsize", _pythoncall_rb_ctypes.c_int),
                ("flags", _pythoncall_rb_ctypes.c_int),
                ("shape", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("strides", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("data", _pythoncall_rb_ctypes.c_void_p),
                ("descr", _pythoncall_rb_ctypes.c_void_p),
            ]

        _pythoncall_rb_capsule_new = _pythoncall_rb_ctypes.pythonapi.PyCapsule_New
        _pythoncall_rb_capsule_new.restype = _pythoncall_rb_ctypes.py_object
        _pythoncall_rb_capsule_new.argtypes = [
            _pythoncall_rb_ctypes.c_void_p,
            _pythoncall_rb_ctypes.c_char_p,
            _pythoncall_rb_ctypes.c_void_p,
        ]

        class _PythonCallRbArrayStructInt128FallbackDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_ubyte * 16)()
                self._shape = (_pythoncall_rb_ctypes.c_ssize_t * 1)(1)
                self._strides = (_pythoncall_rb_ctypes.c_ssize_t * 1)(16)
                self._interface = _PythonCallRbPyArrayInterface(
                    2,
                    1,
                    b"i",
                    16,
                    0x0200 | 0x0400,
                    self._shape,
                    self._strides,
                    _pythoncall_rb_ctypes.addressof(self._buf),
                    None,
                )
                self.__array_struct__ = _pythoncall_rb_capsule_new(
                    _pythoncall_rb_ctypes.addressof(self._interface),
                    None,
                    None,
                )
                self.__array_interface__ = {
                    "shape": (1,),
                    "typestr": "<i16",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }
                self.write(-(1 << 100) + 123)

            def write(self, value):
                payload = int(value).to_bytes(16, "little", signed=True)
                for index, byte in enumerate(payload):
                    self._buf[index] = byte

            def read(self):
                return int.from_bytes(bytes(self._buf), "little", signed=True)
      PY
      main_dict,
      main_dict
    )

    wrapped = PythonCall::PyArray.new(main._PythonCallRbArrayStructInt128FallbackDemo.call)
    expect(wrapped.format).to eq("<r")
    expect(wrapped[0]).to eq(-(1 << 100) + 123)

    wrapped[0] = (1 << 99) + 7
    expect(wrapped[0]).to eq((1 << 99) + 7)
    expect(PythonCall.pyconvert(Integer, PythonCall.pycall(wrapped.py.read))).to eq((1 << 99) + 7)
  end

  it "supports a README-style numpy SVD example from a Ruby matrix" do
    numpy =
      begin
        PythonCall.import("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    ruby_matrix = [
      [3.0, 1.0],
      [1.0, 3.0]
    ]

    u, singular_values, vt = numpy.linalg.svd(ruby_matrix).to_ruby(Array)

    expect(u).to be_a(PythonCall::Wrap::PyArray)
    expect(singular_values).to be_a(PythonCall::Wrap::PyArray)
    expect(vt).to be_a(PythonCall::Wrap::PyArray)
    u_ruby = u.to_a
    singular_values_ruby = singular_values.copy
    vt_ruby = vt.to_a
    expect(u_ruby).to be_a(Array)
    expect(singular_values_ruby[0]).to be_within(1e-12).of(4.0)
    expect(singular_values_ruby[1]).to be_within(1e-12).of(2.0)
    expect(vt_ruby).to be_a(Array)

    sigma = numpy.diag(singular_values_ruby)
    reconstructed = numpy.matmul(u_ruby, numpy.matmul(sigma, vt_ruby))

    expect(numpy.allclose(reconstructed, ruby_matrix).to_ruby(Object)).to eq(true)
  end

  it "supports typed PyArray copy materialization" do
    numpy =
      begin
        PythonCall.import("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    ints = PythonCall::PyArray.new(numpy.array.call([1, 2, 3], dtype: numpy.int64))
    matrix = PythonCall::PyArray.new(numpy.array.call([[1, 2], [3, 4]], dtype: numpy.int64))
    objects = PythonCall::PyArray.new(numpy.array.call([1], dtype: numpy.object_))
    scalar = PythonCall::PyArray.new(numpy.array.call(7))

    expect(ints.copy).to eq([1, 2, 3])
    expect(ints.copy(element_type: Float)).to eq([1.0, 2.0, 3.0])
    expect(matrix.copy).to eq([[1, 2], [3, 4]])
    expect(matrix.copy(element_type: Float)).to eq([[1.0, 2.0], [3.0, 4.0]])
    expect(matrix).to eq([[1, 2], [3, 4]])
    expect(matrix).to eq(PythonCall::PyArray.new(numpy.array.call([[1, 2], [3, 4]], dtype: numpy.int64)))
    expect(objects.copy.first).to be_a(PythonCall::Py)
    expect(objects.copy.first.to_i).to eq(1)
    expect(scalar.copy).to eq(7)
  end

  it "supports a README-style live Ruby matrix wrapper example" do
    ruby_matrix = [
      [1, 2],
      [3, 4]
    ]

    py_matrix = PythonCall.pyrb(ruby_matrix)

    expect(py_matrix.shape.to_a).to eq([2, 2])
    expect(py_matrix.ndim.to_i).to eq(2)
    expect(py_matrix[1, 0].to_i).to eq(3)

    py_matrix[0, 1] = 9
    expect(ruby_matrix).to eq([[1, 9], [3, 4]])
    expect(py_matrix.reshape(4).to_a).to eq([1, 9, 3, 4])

    copied = PythonCall.pycall(py_matrix.copy)
    copied[0, 0] = -1
    expect(copied.to_a).to eq([[-1, 9], [3, 4]])
    expect(ruby_matrix).to eq([[1, 9], [3, 4]])

    numpy =
      begin
        PythonCall.import("numpy")
      rescue StandardError
        nil
      end
    if numpy
      expect(PythonCall.pyconvert(Integer, numpy.trace(py_matrix))).to eq(5)
      expect(PythonCall.pyconvert(Array, PythonCall.pycall(py_matrix.to_numpy).shape)).to eq([2, 2])
    end
  end

  it "uses shape-based truthiness for wrapped Ruby arrays" do
    expect(PythonCall.pytruth(PythonCall.pyrb([]))).to eq(false)
    expect(PythonCall.pytruth(PythonCall.pyrb([[]]))).to eq(false)
    expect(PythonCall.pytruth(PythonCall.pyrb([[1], [2]]))).to eq(true)
  end

  it "uses column-major reshape semantics for wrapped Ruby vectors" do
    vector = PythonCall.pyrb([1, 2, 3, 4, 5, 6, 7, 8])

    expect(vector.reshape(2, 4).to_a).to eq([[1, 3, 5, 7], [2, 4, 6, 8]])
  end

  it "rejects copy false for wrapped Ruby array numpy exports" do
    begin
      PythonCall.import("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall.pyrb([1.0, 2.0, 3.0])

    expect { vector.__array__(copy: false) }.to raise_error(PythonCall::PythonError)
    expect { vector.to_numpy(copy: false) }.to raise_error(PythonCall::PythonError)
  end

  it "supports a README-style Python class example with collections.Counter" do
    counter_class = PythonCall.import("collections").Counter
    words = %w[ruby python ruby docs ruby python]
    counts = counter_class.call(words)

    expect(counts.most_common(2).to_a).to eq([["ruby", 3], ["python", 2]])

    counts.update(docs: 3)

    expect(counts["docs"].to_i).to eq(4)
    expect(counts.isinstance?(counter_class)).to eq(true)
  end

  it "supports a README-style pyexpr splat example" do
    highest = PythonCall.pyexpr("max(*numbers)", numbers: [1, 2, 3])
    settings = PythonCall.pyexpr("dict(base: 1, **extra)", extra: {docs: 3, ruby: 4})

    expect(highest.to_i).to eq(3)
    expect(settings.to_h).to eq({"base" => 1, "docs" => 3, "ruby" => 4})
  end

  it "supports complex scalar PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array([1+2j], dtype=__import__('numpy').complex128)"))
    scalar = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array(1+2j, dtype=__import__('numpy').complex128)"))

    expect(vector[0]).to eq(Complex(1, 2))
    expect(scalar.to_a).to eq(Complex(1, 2))

    vector[0] = Complex(3, 4)
    expect(PythonCall.pyconvert(Complex, PythonCall::Core.pygetitem(vector.py, 0))).to eq(Complex(3, 4))
  end

  it "supports complex-half scalar PyArray codecs via __array_interface__ and __array_struct__" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes
        import struct as _pythoncall_rb_struct

        class _PythonCallRbPyArrayInterface(_pythoncall_rb_ctypes.Structure):
            _fields_ = [
                ("two", _pythoncall_rb_ctypes.c_int),
                ("nd", _pythoncall_rb_ctypes.c_int),
                ("typekind", _pythoncall_rb_ctypes.c_char),
                ("itemsize", _pythoncall_rb_ctypes.c_int),
                ("flags", _pythoncall_rb_ctypes.c_int),
                ("shape", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("strides", _pythoncall_rb_ctypes.POINTER(_pythoncall_rb_ctypes.c_ssize_t)),
                ("data", _pythoncall_rb_ctypes.c_void_p),
                ("descr", _pythoncall_rb_ctypes.c_void_p),
            ]

        _pythoncall_rb_capsule_new = _pythoncall_rb_ctypes.pythonapi.PyCapsule_New
        _pythoncall_rb_capsule_new.restype = _pythoncall_rb_ctypes.py_object
        _pythoncall_rb_capsule_new.argtypes = [
            _pythoncall_rb_ctypes.c_void_p,
            _pythoncall_rb_ctypes.c_char_p,
            _pythoncall_rb_ctypes.c_void_p,
        ]

        class _PythonCallRbComplexHalfInterfaceDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_ubyte * 4)()
                self.__array_interface__ = {
                    "shape": (1,),
                    "typestr": "<c4",
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }
                self.write(1.5, -2.0)

            def write(self, real, imag):
                payload = _pythoncall_rb_struct.pack("<ee", float(real), float(imag))
                for index, byte in enumerate(payload):
                    self._buf[index] = byte

            def read(self):
                return _pythoncall_rb_struct.unpack("<ee", bytes(self._buf))

        class _PythonCallRbComplexHalfStructDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_ubyte * 4)()
                self._shape = (_pythoncall_rb_ctypes.c_ssize_t * 1)(1)
                self._strides = (_pythoncall_rb_ctypes.c_ssize_t * 1)(4)
                self._interface = _PythonCallRbPyArrayInterface(
                    2,
                    1,
                    b"c",
                    4,
                    0x0200 | 0x0400,
                    self._shape,
                    self._strides,
                    _pythoncall_rb_ctypes.addressof(self._buf),
                    None,
                )
                self.__array_struct__ = _pythoncall_rb_capsule_new(
                    _pythoncall_rb_ctypes.addressof(self._interface),
                    None,
                    None,
                )
                self.write(1.5, -2.0)

            def write(self, real, imag):
                payload = _pythoncall_rb_struct.pack("<ee", float(real), float(imag))
                for index, byte in enumerate(payload):
                    self._buf[index] = byte

            def read(self):
                return _pythoncall_rb_struct.unpack("<ee", bytes(self._buf))
      PY
      main_dict,
      main_dict
    )

    interface_array = PythonCall::PyArray.new(main._PythonCallRbComplexHalfInterfaceDemo.call)
    struct_array = PythonCall::PyArray.new(main._PythonCallRbComplexHalfStructDemo.call)

    expect(interface_array[0]).to eq(Complex(1.5, -2.0))
    expect(struct_array[0]).to eq(Complex(1.5, -2.0))

    interface_array[0] = Complex(3.25, -4.5)
    struct_array[0] = Complex(-1.25, 2.5)

    expect(PythonCall.pyconvert(Array, PythonCall.pycall(interface_array.py.read))).to eq([3.25, -4.5])
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(struct_array.py.read))).to eq([-1.25, 2.5])
  end

  it "supports float16 scalar PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array([1.5], dtype=__import__('numpy').float16)"))
    scalar = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array(1.5, dtype=__import__('numpy').float16)"))

    expect(vector[0]).to be_within(1.0e-6).of(1.5)
    expect(scalar.to_a).to be_within(1.0e-6).of(1.5)

    vector[0] = 2.25
    expect(PythonCall.pyconvert(Float, PythonCall::Core.pygetitem(vector.py, 0))).to be_within(1.0e-6).of(2.25)
  end

  it "rejects fixed-width bytes scalar PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    expect {
      PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array([b\"abc\"], dtype='S5')"))
    }.to raise_error(TypeError)

    expect {
      PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array(b\"abc\", dtype='S5')"))
    }.to raise_error(TypeError)
  end

  it "supports fixed-width unicode scalar PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array([\"abc\"], dtype='U4')"))
    scalar = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array(\"abc\", dtype='U4')"))

    expect(vector[0]).to eq("abc")
    expect(scalar.to_a).to eq("abc")

    vector[0] = "xy"
    expect(PythonCall.pyconvert(String, PythonCall::Core.pygetitem(vector.py, 0))).to eq("xy")

    vector[0] = "alphabet"
    expect(PythonCall.pyconvert(String, PythonCall::Core.pygetitem(vector.py, 0))).to eq("alph")
  end

  it "supports structured void PyArray codecs via __array_interface__" do
    main = PythonCall.pyimport("__main__")
    main_dict = PythonCall.pygetattr(main, "__dict__")

    PythonCall.pyexec(
      <<~PY,
        import ctypes as _pythoncall_rb_ctypes
        import struct as _pythoncall_rb_struct

        class _PythonCallRbStructuredInterfaceDemo:
            def __init__(self):
                self._buf = (_pythoncall_rb_ctypes.c_ubyte * 12)()
                _pythoncall_rb_struct.pack_into("<id", self._buf, 0, 1, 2.5)
                self.__array_interface__ = {
                    "shape": (1,),
                    "typestr": "|V12",
                    "descr": [("a", "<i4"), ("b", "<f8")],
                    "data": (_pythoncall_rb_ctypes.addressof(self._buf), False),
                    "version": 3,
                }

        _pythoncall_rb_structured_interface_demo = _PythonCallRbStructuredInterfaceDemo()
      PY
      main_dict,
      main_dict
    )

    wrapped = PythonCall::PyArray.new(main._pythoncall_rb_structured_interface_demo)
    expect(wrapped[0]).to eq(PythonCall::NamedTuple.new(names: %i[a b], values: [1, 2.5]))

    wrapped[0] = {a: 3, b: 4.5}
    expect(wrapped[0]).to eq(PythonCall::NamedTuple.new(names: %i[a b], values: [3, 4.5]))
  end

  it "supports tuple-like structured PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall::PyArray.new(
      PythonCall.pyeval("__import__('numpy').array([(1, 2, 3)], dtype=[('f0','<i4'), ('f1','<i4'), ('f2','<i4')])")
    )

    expect(vector[0]).to eq([1, 2, 3])

    vector[0] = [4, 5, 6]
    expect(vector[0]).to eq([4, 5, 6])
  end

  it "supports nested and shaped structured PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    nested = PythonCall::PyArray.new(
      PythonCall.pyeval("__import__('numpy').array([((1, 2), 3)], dtype=[('a', [('x','<i4'), ('y','<i4')]), ('b','<i4')])")
    )
    expect(nested[0]).to eq(
      PythonCall::NamedTuple.new(
        names: %i[a b],
        values: [
          PythonCall::NamedTuple.new(names: %i[x y], values: [1, 2]),
          3
        ]
      )
    )

    nested[0] = {a: {x: 4, y: 5}, b: 6}
    expect(nested[0]).to eq(
      PythonCall::NamedTuple.new(
        names: %i[a b],
        values: [
          PythonCall::NamedTuple.new(names: %i[x y], values: [4, 5]),
          6
        ]
      )
    )

    shaped = PythonCall::PyArray.new(
      PythonCall.pyeval("__import__('numpy').array([([1, 2], 3)], dtype=[('a','<i4',(2,)), ('b','<i4')])")
    )
    expect(shaped[0]).to eq(PythonCall::NamedTuple.new(names: %i[a b], values: [[1, 2], 3]))

    shaped[0] = {a: [7, 8], b: 9}
    expect(shaped[0]).to eq(PythonCall::NamedTuple.new(names: %i[a b], values: [[7, 8], 9]))
  end

  it "supports datetime64 scalar PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array(['2024-01-02T03:04:05.123456'], dtype='datetime64[us]')"))
    scalar = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array('2024-01-02T03:04:05.123456', dtype='datetime64[us]')"))
    inline_us = PythonCall::NumpyDates::InlineDateTime64[:us]

    expect(vector.raw_type).to eq(inline_us)
    expect(vector[0]).to eq(inline_us.new(1_704_164_645_123_456))
    expect(vector[0]).to be_a(inline_us)
    expect(scalar.to_a).to eq(inline_us.new(1_704_164_645_123_456))
    expect(scalar.to_a).to be_a(inline_us)

    written = DateTime.iso8601("2024-01-03T04:05:06.654321+00:00")
    vector[0] = written
    expect(PythonCall.pyconvert(DateTime, PythonCall::Core.pygetitem(vector.py, 0))).to eq(DateTime.iso8601("2024-01-03T04:05:06.654+00:00"))
  end

  it "supports timedelta64 scalar PyArray codecs for numpy arrays" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    vector = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array([1500], dtype='timedelta64[ms]')"))
    scalar = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array(1500, dtype='timedelta64[ms]')"))
    inline_ms = PythonCall::NumpyDates::InlineTimeDelta64[:ms]

    expect(vector.raw_type).to eq(inline_ms)
    expect(vector[0]).to eq(inline_ms.new(1_500))
    expect(vector[0]).to be_a(inline_ms)
    expect(scalar.to_a).to eq(inline_ms.new(1_500))
    expect(scalar.to_a).to be_a(inline_ms)

    written = PythonCall::TimeDelta.new(2_500_000)
    vector[0] = written
    expect(PythonCall.pyconvert(PythonCall::TimeDelta, PythonCall::Core.pygetitem(vector.py, 0))).to eq(written)

    months = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array([1], dtype='timedelta64[M]')"))
    expect { months[0] = PythonCall::TimeDelta.new(1_000_000) }.to raise_error(TypeError)
  end

  it "supports generic timedelta64 scalar conversions and PyArray codecs" do
    begin
      PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    scalar = PythonCall.pyeval("__import__('numpy').timedelta64(1)")
    nat = PythonCall.pyeval("__import__('numpy').timedelta64('NaT')")
    inline_generic_td = PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS]

    expect(PythonCall.pyconvert(Object, scalar)).to eq(PythonCall::NumpyDates::TimeDelta64.new(1, nil))
    expect(PythonCall.pyconvert(PythonCall::Missing, nat)).to eq(PythonCall::MISSING)
    expect { PythonCall.pyconvert(PythonCall::TimeDelta, scalar) }.to raise_error(TypeError)

    vector = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array([1], dtype='timedelta64')"))
    zero_dim = PythonCall::PyArray.new(PythonCall.pyeval("__import__('numpy').array(1, dtype='timedelta64')"))

    expect(vector[0]).to eq(inline_generic_td.new(1))
    expect(vector[0]).to be_a(inline_generic_td)
    expect(zero_dim.to_a).to eq(inline_generic_td.new(1))
    expect(zero_dim.to_a).to be_a(inline_generic_td)

    vector[0] = PythonCall::NumpyDates::TimeDelta64.new(5, nil)
    expect(vector[0]).to eq(inline_generic_td.new(5))
    expect { vector[0] = PythonCall::TimeDelta.new(1_000_000) }.to raise_error(RangeError)
  end

  it "supports Ruby callbacks as Python callables with pyfunc" do
    double = PythonCall.pyfunc(->(x) { PythonCall.pyconvert(Integer, x) * 2 })
    builtins = PythonCall.pyimport("builtins")

    mapped = PythonCall.pycall(
      builtins.list,
      PythonCall.pycall(builtins.map, double, [1, 2, 3])
    )

    expect(PythonCall.pyconvert(Array, mapped)).to eq([2, 4, 6])
  end

  it "supports pyfunc metadata options" do
    callback = PythonCall.pyfunc(
      ->(x) { PythonCall.pyconvert(Integer, x) + 1 },
      name: "increment",
      qualname: "Demo.increment",
      doc: "Increment x by one."
    )

    expect(PythonCall.pyconvert(String, callback.__name__)).to eq("increment")
    expect(PythonCall.pyconvert(String, callback.__qualname__)).to eq("Demo.increment")
    expect(PythonCall.pyconvert(String, callback.__doc__)).to eq("Increment x by one.")
    expect(PythonCall.pyconvert(Integer, callback.call(5))).to eq(6)
  end

  it "supports disabling pyfunc wrapping via wrap: false" do
    callback = PythonCall.pyfunc(->(x) { PythonCall.pyconvert(Integer, x) * 3 }, wrap: false)
    expect(PythonCall.pyconvert(Integer, callback.call(4))).to eq(12)
  end

  it "passes raw Py arguments into Ruby callbacks and restores Python exceptions" do
    seen = nil
    callback = PythonCall.pyfunc(
      lambda do |x|
        seen = x
        raise PythonCall.pyconvert(PythonCall::PyException, PythonCall.pybuiltins.ValueError.call("boom"))
      end,
      wrap: false
    )

    expect { PythonCall.pycall(callback, 5) }.to raise_error(PythonCall::PythonError) { |error|
      expect(PythonCall.pyconvert(String, PythonCall.pygetattr(error.t, "__name__"))).to eq("ValueError")
      expect(PythonCall.pyconvert(String, PythonCall.pystr(error.v))).to eq("boom")
    }
    expect(seen).to be_a(PythonCall::Py)
  end

  it "supports pyfunc wrap pair form" do
    callback = PythonCall.pyfunc(
      ->(x) { PythonCall.pyconvert(Integer, x) + 1 },
      wrap: [[2], "lambda f, factor: (lambda x: f(x) * factor)"]
    )

    expect(PythonCall.pyconvert(Integer, callback.call(4))).to eq(10)
  end

  it "supports kwargs when Python invokes Ruby callbacks via pyfunc" do
    builtins = PythonCall.pyimport("builtins")
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pycall(
      builtins.exec,
      "def _pythoncall_rb_call_with_kwargs(f):\n    return f(3, scale=5, offset=2)\n",
      main_dict,
      main_dict
    )
    call_with_kwargs = main._pythoncall_rb_call_with_kwargs
    callback = PythonCall.pyfunc(
      lambda do |x, scale: nil, offset: nil|
        PythonCall.pyconvert(Integer, x) * PythonCall.pyconvert(Integer, scale) + PythonCall.pyconvert(Integer, offset)
      end
    )

    result = PythonCall.pycall(call_with_kwargs, callback)
    expect(PythonCall.pyconvert(Integer, result)).to eq(17)
  end

  it "supports pyclassmethod and pystaticmethod helper descriptors" do
    builtins = PythonCall.pyimport("builtins")
    klass = PythonCall.pycall(builtins.type, "PythonCallRbDescriptorDemo", PythonCall.pytuple, {})

    klass.identity = PythonCall.pyclassmethod(->(_cls, x) { x })
    klass.add = PythonCall.pystaticmethod(->(x, y) { PythonCall.pyadd(x, y) })

    expect(PythonCall.pyconvert(Integer, klass.identity(9))).to eq(9)
    instance = klass.call
    expect(PythonCall.pyconvert(Integer, instance.identity(8))).to eq(8)
    expect(PythonCall.pyconvert(Integer, instance.add(3, 4))).to eq(7)
  end

  it "supports pyproperty helper with getter and setter callables" do
    builtins = PythonCall.pyimport("builtins")
    klass = PythonCall.pycall(builtins.type, "PythonCallRbPropertyDemo", PythonCall.pytuple, {})

    klass.x = PythonCall.pyproperty(
      ->(obj) { obj._x },
      set: ->(obj, value) { obj._x = value; nil },
      doc: "demo property"
    )

    instance = klass.call
    instance.x = 42
    expect(PythonCall.pyconvert(Integer, instance.x)).to eq(42)
    expect(PythonCall.pyconvert(String, klass.x.__doc__)).to eq("demo property")
  end

  it "supports pytable helpers and pandas table wrapping" do
    rows = [{"name" => "Ada", "age" => 36}, {"name" => "Grace", "age" => 40}]
    columns = {"name" => ["Ada", "Grace"], "age" => [36, 40]}

    rowdicts = PythonCall.pytable(columns, :rowdicts)
    expect(PythonCall.pyconvert(PythonCall.pyarrayof(PythonCall.pyhashof(String, Object)), rowdicts)).to eq(rows)

    rows_table = PythonCall.pytable(columns, :rows)
    converted_rows = PythonCall.pyconvert(Array, rows_table)
    expect(converted_rows).to all(be_a(PythonCall::NamedTuple))
    expect(converted_rows.map(&:to_h)).to eq([{name: "Ada", age: 36}, {name: "Grace", age: 40}])

    column_table = PythonCall.pytable(rows, :columns)
    expect(PythonCall.pyconvert(PythonCall.pyhashof(String, PythonCall.pyarrayof(Object)), column_table)).to eq(columns)

    begin
      pandas = PythonCall.pyimport("pandas")
    rescue PythonCall::PythonError
      skip("pandas not available")
    end

    df = PythonCall.pytable(rows, :pandas)
    expect(PythonCall.pyisinstance(df, pandas.DataFrame)).to eq(true)

    wrapped_df = PythonCall.pyconvert(PythonCall::PyPandasDataFrame, df)
    expect(wrapped_df).to be_a(PythonCall::PyPandasDataFrame)
    expect(wrapped_df.shape).to eq([2, 2])
    expect(wrapped_df.row_count).to eq(2)
    expect(wrapped_df.column_count).to eq(2)
    expect(wrapped_df.columns).to eq(["name", "age"])
    expect(wrapped_df.inspect).to include("2x2 PyPandasDataFrame")
    expect(wrapped_df.to_a).to eq(rows)

    dup_df = pandas.DataFrame.call([[1, 2], [3, 4]], columns: ["x", "x"])
    dup_df.index.name = "x"
    dup_wrapped = PythonCall.pyconvert(PythonCall::PyPandasDataFrame, dup_df)
    expect(dup_wrapped.inspect).to include("2x3 PyPandasDataFrame")
    expect(dup_wrapped.index_name).to eq("x")
    expect(dup_wrapped.column_names).to eq(["x", "x_2", "x_3"])
    expect(dup_wrapped.to_columns).to eq(
      {
        "x" => [0, 1],
        "x_2" => [1, 3],
        "x_3" => [2, 4]
      }
    )
    expect(dup_wrapped.to_h(types: {x: Integer, x_2: Integer, x_3: Integer})).to eq(
      {
        "x" => [0, 1],
        "x_2" => [1, 3],
        "x_3" => [2, 4]
      }
    )

    mixed_df = pandas.DataFrame.call(
      {
        "kind" => ["ok", 1, nil],
        "note" => ["x", Float::NAN, nil],
        "score" => [1.5, Float::NAN, 2.5]
      }
    )
    mixed_wrapped = PythonCall.pyconvert(PythonCall::PyPandasDataFrame, mixed_df)
    mixed_columns = mixed_wrapped.to_columns
    expect(mixed_columns["kind"]).to eq(["ok", 1, PythonCall::MISSING])
    expect(mixed_columns["note"]).to eq(["x", PythonCall::MISSING, PythonCall::MISSING])
    expect(mixed_columns["score"].fetch(0)).to eq(1.5)
    expect(mixed_columns["score"].fetch(1)).to be_nan
    expect(mixed_columns["score"].fetch(2)).to eq(2.5)
  end

  it "supports wrapped Ruby value bridge helpers" do
    capture_stdout = lambda do |&block|
      previous_stdout = $stdout
      buffer = StringIO.new
      $stdout = buffer
      begin
        block.call
        buffer.string
      ensure
        $stdout = previous_stdout
      end
    end

    klass = Class.new do
      attr_accessor :label

      def initialize
        @values = [1, 2, 3]
        @grid = [[10, 20], [30, 40]]
        @label = "initial"
      end

      def greet(name)
        "hi #{name}"
      end

      def call(a, b = 1)
        a * b
      end

      def answer
        42
      end

      def []( *index)
        if index.length == 1
          @values[index.first]
        else
          index.reduce(@grid) { |memo, idx| memo[idx] }
        end
      end

      def []=(*parts)
        value = parts.pop
        if parts.length == 1
          @values[parts.first] = value
        else
          target = @grid
          parts[0...-1].each { |idx| target = target[idx] }
          target[parts.last] = value
        end
      end

      def delete(*index)
        if index.length == 1
          @values.delete_at(index.first)
        else
          target = @grid
          index[0...-1].each { |idx| target = target[idx] }
          target.delete_at(index.last)
        end
      end

      def grid
        @grid
      end
    end

    obj = klass.new
    wrapped = PythonCall.py(obj)
    raw = PythonCall.pyrbraw(obj)
    named = PythonCall.pyrb(Math)

    expect(PythonCall.pyisrb(wrapped)).to eq(true)
    expect(PythonCall.pyisrb(raw)).to eq(true)
    expect(PythonCall.pyrbvalue(wrapped)).to equal(obj)
    expect(PythonCall.pyrbvalue(raw)).to equal(obj)
    expect(PythonCall.pyisinstance(wrapped, PythonCall.pyrbtype(obj))).to eq(true)
    expect(PythonCall.pyconvert(String, wrapped.greet("Ada"))).to eq("hi Ada")
    expect(PythonCall.pyconvert(Integer, wrapped.answer)).to eq(42)
    expect(PythonCall.pyconvert(Object, wrapped)).to equal(obj)
    expect(PythonCall).not_to respond_to(:pyjl)
    expect(PythonCall).not_to respond_to(:pyisjl)

    wrapped[1] = 9
    wrapped_grid_value = wrapped[1, 0]
    wrapped[0, 1] = 88
    wrapped_raw = wrapped._rb_raw.call
    wrapped_call = wrapped._rb_call_nogil(5, 6)
    wrapped.label = "changed"
    raw_result = raw.greet("Bea")
    raw_grid_value = raw[1, 0]
    raw[1, 1] = 99
    raw_any = raw._rb_any
    raw_call = raw._rb_call_nogil(6, 7)
    display_out = capture_stdout.call { named._rb_display.call }
    help_out = capture_stdout.call { named._rb_help.call }
    mimebundle = named._repr_mimebundle_.call

    expect(PythonCall.pyconvert(Integer, wrapped[1])).to eq(9)
    expect(PythonCall.pyconvert(Integer, wrapped_grid_value)).to eq(30)
    expect(PythonCall.pyrbvalue(wrapped_raw)).to equal(obj)
    expect(PythonCall.pyconvert(Integer, wrapped_call)).to eq(30)
    expect(PythonCall.pyconvert(String, wrapped.label)).to eq("changed")
    expect(PythonCall.pyconvert(Object, raw_result)).to eq("hi Bea")
    expect(PythonCall.pyconvert(Integer, raw_grid_value)).to eq(30)
    expect(PythonCall.pyconvert(Object, raw_any)).to equal(obj)
    expect(PythonCall.pyconvert(Integer, raw_call)).to eq(42)
    expect(PythonCall.pyconvert(String, named.__name__)).to eq("Math")
    expect(PythonCall.pyconvert(Hash, mimebundle)).to include("text/plain" => "Math")
    expect(display_out).to include("Math")
    expect(help_out).to include("Math (Module)")
    expect(PythonCall.pyhasattr(wrapped, "__name__")).to eq(false)
    expect { wrapped.__name__ }.to raise_error(PythonCall::PythonError)
    expect(PythonCall.pyhasattr(wrapped, "does_not_exist")).to eq(false)
    expect { wrapped.does_not_exist }.to raise_error(PythonCall::PythonError)
    expect(PythonCall.pyconvert(Array, PythonCall.pydir(wrapped))).to include("greet", "label")
    expect(obj[1]).to eq(9)
    expect(obj.grid).to eq([[10, 88], [30, 99]])
    expect(obj.label).to eq("changed")
  end

  it "treats released wrapped Ruby values as explicit NULL wrappers" do
    wrapped = PythonCall.pyrb([1, 2, 3])
    wrapped_id = PythonCall.pyconvert(Integer, PythonCall.pygetattr(wrapped, "_rb_id"))

    expect(PythonCall.pyrbisnull(wrapped)).to eq(false)

    PythonCall::RubyWrap.release(wrapped_id)

    expect(PythonCall.pyrbisnull(wrapped)).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pycall(PythonCall.pygetattr(wrapped, "_rb_isnull")))).to eq(true)
    expect(PythonCall.pyconvert(String, PythonCall.pycall(PythonCall.pybuiltins.repr, wrapped))).to eq("<rb NULL>")
    expect(PythonCall.pyconvert(String, PythonCall.pycall(PythonCall.pybuiltins.str, wrapped))).to eq("NULL")
    expect { PythonCall.pyrbvalue(wrapped) }.to raise_error(RuntimeError, "Ruby value is NULL")
    expect { wrapped[0] }.to raise_error(PythonCall::PythonError) do |error|
      expect(PythonCall.pyconvert(String, PythonCall.pygetattr(error.t, "__name__"))).to eq("TypeError")
      expect(PythonCall.pyconvert(String, PythonCall.pycall(PythonCall.pybuiltins.str, error.v))).to include("Ruby object is NULL")
    end
  end

  it "supports generic wrapped Ruby operators" do
    klass = Class.new do
      attr_reader :value

      def initialize(value)
        @value = value
      end

      def to_s
        value.to_s
      end

      def +@
        "+ #{value}"
      end

      def -@
        "- #{value}"
      end

      def abs
        "abs #{value}"
      end

      def ~
        "~ #{value}"
      end

      def +(other)
        "#{value} + #{other.value}"
      end

      def -(other)
        "#{value} - #{other.value}"
      end

      def *(other)
        "#{value} * #{other.value}"
      end

      def /(other)
        "#{value} / #{other.value}"
      end

      def div(other)
        "#{value} ÷ #{other.value}"
      end

      def %(other)
        "#{value} % #{other.value}"
      end

      def **(other)
        "#{value} ^ #{other.value}"
      end

      def pow(other, modulo)
        "powmod(#{value}, #{other.value}, #{modulo.value})"
      end

      def <<(other)
        "#{value} << #{other.value}"
      end

      def >>(other)
        "#{value} >> #{other.value}"
      end

      def &(other)
        "#{value} & #{other.value}"
      end

      def |(other)
        "#{value} | #{other.value}"
      end

      def <=(other)
        value <= other.value
      end

      def <(other)
        value < other.value
      end

      def >=(other)
        value >= other.value
      end

      def >(other)
        value > other.value
      end

      def ==(other)
        other.is_a?(self.class) && value == other.value
      end

      def hash
        value.hash
      end
    end

    one = PythonCall.pyrb(klass.new(1))
    two = PythonCall.pyrb(klass.new(2))
    three = PythonCall.pyrb(klass.new(3))
    raw_one = PythonCall.pyrbraw(klass.new(1))

    expect(PythonCall.pyconvert(String, +one)).to eq("+ 1")
    expect(PythonCall.pyconvert(String, -one)).to eq("- 1")
    expect(PythonCall.pyconvert(String, one.abs)).to eq("abs 1")
    expect(PythonCall.pyconvert(String, ~one)).to eq("~ 1")
    expect(PythonCall.pyconvert(String, one + two)).to eq("1 + 2")
    expect(PythonCall.pyconvert(String, raw_one + two)).to eq("1 + 2")
    expect(PythonCall.pyconvert(String, one - two)).to eq("1 - 2")
    expect(PythonCall.pyconvert(String, one * two)).to eq("1 * 2")
    expect(PythonCall.pyconvert(String, one / two)).to eq("1 / 2")
    expect(PythonCall.pyconvert(String, PythonCall.pyfloordiv(one, two))).to eq("1 ÷ 2")
    expect(PythonCall.pyconvert(String, one % two)).to eq("1 % 2")
    expect(PythonCall.pyconvert(String, one**two)).to eq("1 ^ 2")
    expect(PythonCall.pyconvert(String, PythonCall.pypow(one, two, three))).to eq("powmod(1, 2, 3)")
    expect(PythonCall.pyconvert(String, two.__rpow__(one, three))).to eq("powmod(1, 2, 3)")
    expect(PythonCall.pyconvert(String, one << two)).to eq("1 << 2")
    expect(PythonCall.pyconvert(String, one >> two)).to eq("1 >> 2")
    expect(PythonCall.pyconvert(String, one & two)).to eq("1 & 2")
    expect(PythonCall.pyconvert(String, one | two)).to eq("1 | 2")
    expect(PythonCall.pyconvert(Object, PythonCall.pyeq(one, PythonCall.pyrb(klass.new(1))))).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pylt(one, two))).to eq(true)
    expect(PythonCall.pyconvert(Object, PythonCall.pyge(two, one))).to eq(true)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyhash(one))).to eq(1.hash)
  end

  it "supports generic wrapped Ruby reverse iteration" do
    klass = Class.new do
      def initialize(values)
        @values = values
      end

      def each(&block)
        @values.each(&block)
      end

      def reverse_each(&block)
        @values.reverse_each(&block)
      end
    end

    builtins = PythonCall.pyimport("builtins")
    wrapped = PythonCall.pyrb(klass.new([1, 2, 3]))

    expect(PythonCall.pyconvert(Array, builtins.list.call(builtins.reversed.call(wrapped)))).to eq([3, 2, 1])
  end

  it "supports a README-style wrapped Ruby operator example" do
    point_class = Struct.new(:x, :y) do
      def +(other)
        self.class.new(x + other.x, y + other.y)
      end
    end

    sum = (PythonCall.pyrb(point_class.new(1, 2)) + PythonCall.pyrb(point_class.new(3, 4))).to_ruby(Object)

    expect([sum.x, sum.y]).to eq([4, 6])
  end

  it "supports Ruby IO bridge helpers" do
    io_mod = PythonCall.pyimport("io")
    builtins = PythonCall.pyimport("builtins")
    binary = StringIO.new("ab\ncd".b)
    text = StringIO.new("hello\nworld")

    py_binary = PythonCall.pybinaryio(binary)
    py_text = PythonCall.pytextio(text)

    expect(PythonCall.pyisrb(py_binary)).to eq(true)
    expect(PythonCall.pyisrb(py_text)).to eq(true)
    expect(PythonCall.pyisinstance(py_binary, io_mod.RawIOBase)).to eq(true)
    expect(PythonCall.pyisinstance(py_text, io_mod.TextIOBase)).to eq(true)
    expect(PythonCall.pyconvert(Array, py_binary.read(2))).to eq([97, 98])
    expect(PythonCall.pyconvert(String, py_text.read(3))).to eq("hel")
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(py_binary.readline))).to eq([10])
    expect(PythonCall.pyconvert(String, PythonCall.pycall(py_text.readline))).to eq("lo\n")

    py_binary.seek(0)
    target = builtins.bytearray([0, 0, 0])
    expect(PythonCall.pyconvert(Integer, py_binary.readinto(target))).to eq(3)
    expect(PythonCall.pyconvert(Array, target)).to eq([97, 98, 10])

    expect(PythonCall.pyconvert(Array, PythonCall.pycall(py_binary.read, PythonCall.pybuiltins.None))).to eq([99, 100])
    expect { py_binary.seek(0, 9) }.to raise_error(PythonCall::PythonError)

    readonly_target = PythonCall.pybytes([0, 0, 0])
    expect { py_binary.seek(0); py_binary.readinto(readonly_target) }.to raise_error(PythonCall::PythonError)

    noncontiguous_target = PythonCall.pyeval("memoryview(bytearray(b'\\x00\\x00\\x00\\x00'))[::2]")
    expect { py_binary.seek(0); py_binary.readinto(noncontiguous_target) }.to raise_error(PythonCall::PythonError)

    noncontiguous_source = PythonCall.pyeval("memoryview(bytearray(b'abcd'))[::2]")
    expect { py_binary.write(noncontiguous_source) }.to raise_error(PythonCall::PythonError)

    translated_text = StringIO.new("hello\r\nworld\ragain")
    py_translated_text = PythonCall.pytextio(translated_text)
    expect(PythonCall.pyconvert(String, PythonCall.pycall(py_translated_text.read, PythonCall.pybuiltins.None))).to eq("hello\nworld\nagain")

    text_writer = StringIO.new
    py_text_writer = PythonCall.pytextio(text_writer)
    expect(PythonCall.pyconvert(Integer, py_text_writer.write("é\n"))).to eq(2)
    expect(text_writer.string).to eq("é\n")
    expect { py_text_writer.write(PythonCall.pybytes([97])) }.to raise_error(PythonCall::PythonError)
  end

  it "uses specialized wrapped Ruby container and module types" do
    abc = PythonCall.pyimport("collections.abc")
    py_abs = PythonCall.pybuiltins.pyattr("abs")

    vector = [1, 2]
    py_vector = PythonCall.pyrb(vector)
    expect(PythonCall.pyisinstance(py_vector, abc.MutableSequence)).to eq(true)
    py_vector.append(3)
    py_vector.insert(1, 9)
    py_vector.extend(PythonCall.pylist([4, 5]))
    expect(vector).to eq([1, 9, 2, 3, 4, 5])
    expect(PythonCall.pyconvert(Integer, PythonCall.pycall(py_vector.pop))).to eq(5)
    expect(PythonCall.pyconvert(Integer, py_vector.count(9))).to eq(1)
    expect(PythonCall.pyconvert(Integer, py_vector.index(9))).to eq(1)
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(PythonCall.pybuiltins.list, py_vector))).to eq([1, 9, 2, 3, 4])
    expect(vector).to eq([1, 9, 2, 3, 4])

    sortable = [4, -6, 2, -3, 7, -6, 1]
    py_sortable = PythonCall.pyrb(sortable)
    py_sortable.sort(key: py_abs, reverse: true)
    expect(sortable).to eq([7, -6, -6, 4, -3, 2, 1])

    mutable_text = String.new("ruby")
    py_text = PythonCall.pyrb(mutable_text)
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(PythonCall.pybuiltins.dir, py_text))).to include("upcase_b")
    expect(PythonCall.pyconvert(Object, PythonCall.pycall(PythonCall.pygetattr(py_text, "upcase_b")))).to eq("RUBY")
    expect(mutable_text).to eq("RUBY")

    bang_class = Class.new do
      attr_reader :value

      def initialize(value)
        @value = value
      end

      def append!(suffix)
        @value << suffix
      end
    end
    bang_value = bang_class.new(String.new("rb"))
    py_bang_value = PythonCall.pyrb(bang_value)
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(PythonCall.pybuiltins.dir, py_bang_value))).to include("append_b")
    append_method = PythonCall.pygetattr(py_bang_value, "append_b")
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(append_method, "__name__"))).to eq("append_b")
    expect(PythonCall.pyconvert(Object, PythonCall.pycall(append_method, "y"))).to eq("rby")
    expect(bang_value.value).to eq("rby")

    dict = {"a" => 1}
    py_dict = PythonCall.pyrb(dict)
    expect(PythonCall.pyisinstance(py_dict, abc.MutableMapping)).to eq(true)
    py_dict["b"] = 2
    py_dict.update({"c" => 3})
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(PythonCall.pybuiltins.list, py_dict))).to eq(["a", "b", "c"])
    expect(PythonCall.pyconvert(Hash, PythonCall.pycall(py_dict.copy))).to eq("a" => 1, "b" => 2, "c" => 3)
    expect(PythonCall.pyconvert(Array, PythonCall.pycall(py_dict.popitem))).to eq(["a", 1])
    expect(dict).to eq("b" => 2, "c" => 3)

    set = Set[1, 2]
    py_set = PythonCall.pyrb(set)
    expect(PythonCall.pyisinstance(py_set, abc.MutableSet)).to eq(true)
    py_set.add(3)
    py_set.discard(1)
    py_set.update([4, 5])
    py_set.intersection_update([2, 5, 9])
    expect(PythonCall.pyconvert(Set, PythonCall.pycall(PythonCall.pybuiltins.set, py_set))).to eq(Set[2, 5])
    expect(set).to eq(Set[2, 5])

    mod = Module.new do
      VALUE = 40
    end
    py_mod = PythonCall.pyrb(mod)
    expect(PythonCall.pyconvert(Integer, py_mod.seval("VALUE + 2"))).to eq(42)

    py_type = PythonCall.pyrb(String)
    expect(PythonCall.pyisinstance(py_type, PythonCall.pyrbtype(String))).to eq(true)
  end

  it "supports wrapped Ruby type numpy dtypes" do
    numpy =
      begin
        PythonCall.import("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    integer_type = PythonCall.pyrb(Integer)
    complex_type = PythonCall.pyrb(Complex)
    datetime_type = PythonCall.pyrb(PythonCall::NumpyDates::InlineDateTime64[:s, 5])
    timedelta_type = PythonCall.pyrb(PythonCall::NumpyDates::InlineTimeDelta64)
    generic_datetime_type = PythonCall.pyrb(PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS])
    generic_timedelta_type = PythonCall.pyrb(PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS])

    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(integer_type, "__numpy_dtype__").name)).to eq("int64")
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(complex_type, "__numpy_dtype__").name)).to eq("complex128")
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(datetime_type, "__numpy_dtype__").name)).to eq("datetime64[5s]")
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(timedelta_type, "__numpy_dtype__").name)).to eq("timedelta64")
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(generic_datetime_type, "__numpy_dtype__").name)).to eq("datetime64")
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(generic_timedelta_type, "__numpy_dtype__").name)).to eq("timedelta64")

    expect(PythonCall.pyconvert(String, numpy.dtype(integer_type).name)).to eq("int64")
    expect(PythonCall.pyconvert(String, numpy.dtype(datetime_type).name)).to eq("datetime64[5s]")
    expect(PythonCall.pyconvert(String, numpy.dtype(generic_datetime_type).name)).to eq("datetime64")
    expect(PythonCall.pyconvert(String, numpy.dtype(generic_timedelta_type).name)).to eq("timedelta64")

    inline_base_type = PythonCall.pyrb(PythonCall::NumpyDates::InlineDateTime64)
    inline_param_type = inline_base_type["s", 5]
    expect(PythonCall.pyisinstance(inline_param_type, PythonCall.pyrbtype(String))).to eq(true)
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(inline_param_type, "__numpy_dtype__").name)).to eq("datetime64[5s]")
    expect(PythonCall.pyconvert(String, numpy.dtype(inline_param_type).name)).to eq("datetime64[5s]")

    tuple_type = PythonCall.pyrb(PythonCall.pytupletype(Integer, Integer))
    named_tuple_type = PythonCall.pyrb(PythonCall.pynamedtupleof(x: Integer, y: Integer))
    empty_tuple_type = PythonCall.pyrb(PythonCall.pytupletype)
    empty_named_tuple_type = PythonCall.pyrb(PythonCall.pynamedtupleof)

    expect(PythonCall.pyconvert(Array, numpy.dtype(tuple_type).names)).to eq(%w[f0 f1])
    expect(PythonCall.pyconvert(String, numpy.dtype(tuple_type).fields["f0"][0].name)).to eq("int64")
    expect(PythonCall.pyconvert(Array, numpy.dtype(named_tuple_type).names)).to eq(%w[x y])
    expect(PythonCall.pyconvert(String, numpy.dtype(named_tuple_type).fields["x"][0].name)).to eq("int64")
    expect(PythonCall.pyconvert(Array, numpy.dtype(empty_tuple_type).names)).to eq([])
    expect(PythonCall.pyconvert(Array, numpy.dtype(empty_named_tuple_type).names)).to eq([])

    string_type = PythonCall.pyrb(String)
    expect(PythonCall.pyhasattr(string_type, "__numpy_dtype__")).to eq(false)
    expect { PythonCall.pygetattr(string_type, "__numpy_dtype__") }.to raise_error(PythonCall::PythonError)
    expect { numpy.dtype(string_type) }.to raise_error(PythonCall::PythonError)

    vararg_tuple_type = PythonCall.pyrb(PythonCall.pytupletype(Integer, rest: Integer))
    expect(PythonCall.pyhasattr(vararg_tuple_type, "__numpy_dtype__")).to eq(false)
    expect { numpy.dtype(vararg_tuple_type) }.to raise_error(PythonCall::PythonError)

    unsupported_tuple_type = PythonCall.pyrb(PythonCall.pytupletype(String))
    expect(PythonCall.pyhasattr(unsupported_tuple_type, "__numpy_dtype__")).to eq(false)
    expect { numpy.dtype(unsupported_tuple_type) }.to raise_error(PythonCall::PythonError)

    object_type = PythonCall.pyrb(Object)
    expect { object_type[0] }.to raise_error(PythonCall::PythonError)
  end

  it "uses specialized wrapped Ruby numeric types" do
    numbers = PythonCall.pyimport("numbers")
    builtins = PythonCall.pybuiltins

    py_int = PythonCall.pyrb(7)
    py_rational = PythonCall.pyrb(Rational(3, 4))
    py_real = PythonCall.pyrb(1.23)
    py_complex = PythonCall.pyrb(Complex(1, 2))

    expect(PythonCall.pyisinstance(py_int, numbers.Integral)).to eq(true)
    expect(PythonCall.pyisinstance(py_rational, numbers.Rational)).to eq(true)
    expect(PythonCall.pyisinstance(py_real, numbers.Real)).to eq(true)
    expect(PythonCall.pyisinstance(py_complex, numbers.Complex)).to eq(true)
    expect(PythonCall.pyisinstance(py_int, PythonCall.pyrbtype(7))).to eq(true)

    expect(PythonCall.pytruth(PythonCall.pyrb(0))).to eq(false)
    expect(PythonCall.pytruth(py_real)).to eq(true)

    expect(PythonCall.pyconvert(Integer, PythonCall.pyadd(py_int, 5))).to eq(12)
    expect(PythonCall.pyconvert(Integer, PythonCall.pyinv(py_int))).to eq(-8)
    expect(PythonCall.pyconvert(Integer, py_int.__rpow__(2))).to eq(128)
    expect(PythonCall.pyconvert(Integer, builtins.int(py_int))).to eq(7)
    expect(PythonCall.pyconvert(String, PythonCall.pyeval("['a', 'b', 'c', 'd'][i]", {i: PythonCall.pyrb(2)}))).to eq("c")

    expect(PythonCall.pyconvert(Integer, builtins.round(py_real))).to eq(1)
    expect(PythonCall.pyconvert(Float, py_real.__round__(1))).to eq(1.2)
    expect(PythonCall.pyconvert(Float, builtins.float(py_real))).to eq(1.23)

    expect(PythonCall.pyconvert(Integer, py_rational.numerator)).to eq(3)
    expect(PythonCall.pyconvert(Integer, py_rational.denominator)).to eq(4)

    expect(PythonCall.pyconvert(Object, py_complex.real)).to eq(1)
    expect(PythonCall.pyconvert(Object, py_complex.imag)).to eq(2)
    expect(PythonCall.pyconvert(Complex, PythonCall.pycall(py_complex.conjugate))).to eq(Complex(1, -2))
    py_complex_value = builtins.complex(py_complex)
    expect(PythonCall.pyconvert(Float, py_complex_value.real)).to eq(1.0)
    expect(PythonCall.pyconvert(Float, py_complex_value.imag)).to eq(2.0)
  end

  it "supports PyObjectArray compatibility containers" do
    matrix = PythonCall::PyObjectMatrix.new([[1, 2], [3, 4]])
    vector = PythonCall::PyObjectVector.new(:undef, 2)

    expect(matrix.shape).to eq([2, 2])
    expect(matrix.size).to eq([2, 2])
    expect(PythonCall.pyconvert(Integer, matrix[1, 0])).to eq(3)

    matrix[0, 1] = 9
    expect(PythonCall.pyconvert(Integer, matrix[0, 1])).to eq(9)

    expect(vector.size).to eq([2])
    expect(vector.isassigned?(0)).to eq(false)
    expect(vector.isassigned?(3)).to eq(false)
    expect { vector[0] }.to raise_error(PythonCall::UndefRefError, /undefined reference/)
    vector[1] = "x"
    expect(vector.isassigned?(1)).to eq(true)
    expect(PythonCall.pyconvert(String, vector[1])).to eq("x")
    expect(vector.delete_at!(0)).to eq(vector)
    expect(vector.shape).to eq([1])
    expect(PythonCall.pyconvert(String, vector[0])).to eq("x")
  end

  it "exposes a GIL helper for explicit synchronization" do
    called = false
    PythonCall::GIL.with_gil do
      called = true
    end
    expect(called).to eq(true)
  end

  it "supports deferred decref queue draining" do
    PythonCall.init
    ptr = PythonCall::GIL.with_gil do
      PythonCall::C::API.call(:PyLong_FromLongLong, 1234)
    end
    expect(ptr.to_i).not_to eq(0)

    before = PythonCall::PyGC.pending_count
    PythonCall::PyGC.defer_dec_ref(ptr)
    expect(PythonCall::PyGC.pending_count).to eq(before + 1)

    drained = PythonCall::PyGC.drain!
    expect(drained).to be >= 1
    expect(PythonCall::PyGC.pending_count).to eq(0)
  end

  it "invalidates pyconvert rule caches when new rules are added" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbConvertCacheDemo:
            pass
      PY
      main_dict,
      main_dict
    )

    obj = main._PythonCallRbConvertCacheDemo.call
    expect { PythonCall.pyconvert(String, obj) }.to raise_error(TypeError)
    expect(PythonCall.pyconvert(Object, obj)).to be_a(PythonCall::Py)

    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbConvertCacheDemo",
      String,
      ->(_requested, _pyobj) { "cached-ok" }
    )

    expect(PythonCall.pyconvert(String, obj)).to eq("cached-ok")
    expect(PythonCall.pyconvert(Object, obj)).to eq("cached-ok")
  end

  it "reports preferred pyconvert targets for concrete Python types" do
    expect(PythonCall::Convert.pyconvert_preferred_type(PythonCall.pytype(PythonCall.pystr("hello")))).to eq(String)
    expect(PythonCall::Convert.pyconvert_preferred_type(PythonCall.pytype(PythonCall.pyint(7)))).to eq(Integer)
    expect(PythonCall::Convert.pyconvert_preferred_type(PythonCall.pytype(PythonCall.pyrange(4)))).to eq(PythonCall::StepRange)
    expect(PythonCall::Convert.pyconvert_preferred_type(PythonCall.pytype(PythonCall.pylist([1, 2, 3])))).to eq(PythonCall::Wrap::PyList)
    expect(PythonCall::Convert.pyconvert_preferred_type(PythonCall.pytype(PythonCall.pyeval("__import__('ctypes').c_int(7)")))).to eq(Integer)
  end

  it "supports ctypes scalar numeric conversions" do
    expect(PythonCall.pyconvert(Object, PythonCall.pyeval("__import__('ctypes').c_int(123)"))).to eq(123)
    expect(PythonCall.pyconvert(Rational, PythonCall.pyeval("__import__('ctypes').c_int(123)"))).to eq(Rational(123, 1))
    expect(PythonCall.pyconvert(Object, PythonCall.pyeval("__import__('ctypes').c_double(1.25)"))).to eq(1.25)
    expect(PythonCall.pyconvert(Complex, PythonCall.pyeval("__import__('ctypes').c_double(1.25)"))).to eq(Complex(1.25, 0))
    expect(PythonCall.pyconvert(Object, PythonCall.pyeval("__import__('ctypes').c_wchar('A')"))).to eq(65)
    expect { PythonCall.pyconvert(Integer, PythonCall.pyeval("__import__('ctypes').c_double(1.25)")) }.to raise_error(TypeError)
  end

  it "supports ctypes pointer conversions" do
    ptr = PythonCall.pyconvert(Object, PythonCall.pyeval("__import__('ctypes').c_char_p(b'hello')"))
    expect(ptr).to be_a(Fiddle::Pointer)
    expect(ptr[0, 5]).to eq("hello")
    expect(PythonCall.pyconvert(String, PythonCall.pyeval("__import__('ctypes').c_char_p(b'hi\\xff')")).bytes).to eq([104, 105, 255])
    expect(PythonCall.pyconvert(String, PythonCall.pyeval("__import__('ctypes').c_wchar_p('hello')"))).to eq("hello")
    expect { PythonCall.pyconvert(String, PythonCall.pyeval("__import__('ctypes').c_char_p(None)")) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(String, PythonCall.pyeval("__import__('ctypes').c_wchar_p(None)")) }.to raise_error(TypeError)

    raw = PythonCall.pyconvert(Fiddle::Pointer, PythonCall.pyeval("__import__('ctypes').c_void_p(0x1234)"))
    expect(raw.to_i).to eq(0x1234)

    null_ptr = PythonCall.pyconvert(Object, PythonCall.pyeval("__import__('ctypes').c_void_p(None)"))
    expect(null_ptr).to be_a(Fiddle::Pointer)
    expect(null_ptr.to_i).to eq(0)
  end

  it "supports numpy scalar numeric conversions" do
    numpy =
      begin
        PythonCall.pyimport("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    expect(PythonCall::Convert.pyconvert_preferred_type(PythonCall.pytype(numpy.int64.call(7)))).to eq(Integer)
    expect(PythonCall.pyconvert(Object, numpy.bool_.call(true))).to eq(true)
    expect(PythonCall.pyconvert(Object, numpy.int64.call(7))).to eq(7)
    expect(PythonCall.pyconvert(Rational, numpy.uint64.call(7))).to eq(Rational(7, 1))
    expect(PythonCall.pyconvert(Object, numpy.float32.call(1.25))).to eq(1.25)
    expect(PythonCall.pyconvert(Complex, numpy.float32.call(1.25))).to eq(Complex(1.25, 0))
    expect(PythonCall.pyconvert(Object, numpy.complex128.call(Complex(1, 2)))).to eq(Complex(1, 2))
    expect(PythonCall::PyArray.new(numpy.int64.call(7)).to_a).to eq(7)
    expect(PythonCall::PyArray.new(numpy.float16.call(1.5)).to_a).to eq(1.5)
    expect { PythonCall.pyconvert(Integer, numpy.float32.call(1.25)) }.to raise_error(TypeError)
  end

  it "decodes numpy numeric scalars without falling back to item() or PyArray wrapper helpers" do
    numpy =
      begin
        PythonCall.pyimport("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    allow(PythonCall::Core).to receive(:pygetattr).and_wrap_original do |original, py, name|
      raise "unexpected numpy scalar item()/tolist() fallback" if name == "item" || name == "tolist"

      original.call(py, name)
    end
    allow(PythonCall::Convert).to receive(:decode_numpy_scalar_via_pyarray).and_raise("unexpected numpy scalar PyArray fallback")

    expect(PythonCall.pyconvert(Object, numpy.bool_.call(true))).to eq(true)
    expect(PythonCall.pyconvert(Integer, numpy.int64.call(7))).to eq(7)
    expect(PythonCall.pyconvert(Rational, numpy.uint64.call(7))).to eq(Rational(7, 1))
    expect(PythonCall.pyconvert(Float, numpy.float16.call(1.5))).to eq(1.5)
    expect(PythonCall.pyconvert(Float, numpy.float32.call(1.25))).to eq(1.25)
    expect(PythonCall.pyconvert(Complex, numpy.complex128.call(Complex(1, 2)))).to eq(Complex(1, 2))
    expect(PythonCall::PyArray.new(numpy.array.call(7)).to_a).to eq(7)
  end

  it "supports numpy datetime64 and timedelta64 conversions" do
    numpy =
      begin
        PythonCall.pyimport("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    py_dt = numpy.datetime64.call("2024-01-02T03:04:05.123456789", "ns")
    dt = PythonCall.pyconvert(Object, py_dt)
    expect(dt).to be_a(PythonCall::NumpyDates::DateTime64)
    expect(dt.unit).to eq("ns")
    expect(dt.step).to eq(1)
    converted = PythonCall.pyconvert(DateTime, py_dt)
    expect(converted.strftime("%F %T")).to eq("2024-01-02 03:04:05")
    expect(converted.sec_fraction).to eq(Rational(123, 1_000))
    expect(PythonCall.pyconvert(Date, numpy.datetime64.call("2024-01-02", "D"))).to eq(Date.new(2024, 1, 2))
    expect(PythonCall.pyconvert(PythonCall::NumpyDates::DatesInstant, numpy.datetime64.call("2024-01-02", "D"))).to eq(Date.new(2024, 1, 2))
    expect(PythonCall.pyconvert(PythonCall::NumpyDates::DatesInstant, py_dt)).to eq(converted)

    nat_dt = numpy.datetime64.call("NaT")
    expect(PythonCall.pyconvert(PythonCall::Missing, nat_dt)).to eq(PythonCall::MISSING)
    expect(PythonCall.pyconvert(NilClass, nat_dt)).to be_nil
    expect { PythonCall.pyconvert(PythonCall::NumpyDates::DatesInstant, nat_dt) }.to raise_error(TypeError)

    py_td = numpy.timedelta64.call(1_500, "ms")
    td = PythonCall.pyconvert(Object, py_td)
    expect(td).to be_a(PythonCall::NumpyDates::TimeDelta64)
    expect(td.unit).to eq("ms")
    expect(PythonCall.pyconvert(PythonCall::TimeDelta, py_td)).to eq(PythonCall::TimeDelta.new(1_500_000))
    expect(PythonCall::PyArray.new(py_dt).to_a).to eq(PythonCall::NumpyDates::InlineDateTime64[:ns].new(dt.to_i))
    expect(PythonCall::PyArray.new(py_td).to_a).to eq(PythonCall::NumpyDates::InlineTimeDelta64[:ms].new(td.to_i))

    nat_td = numpy.timedelta64.call("NaT")
    expect(PythonCall.pyconvert(PythonCall::Missing, nat_td)).to eq(PythonCall::MISSING)
    expect(PythonCall.pyconvert(NilClass, nat_td)).to be_nil

    expect { PythonCall.pyconvert(PythonCall::TimeDelta, numpy.timedelta64.call(1, "M")) }.to raise_error(TypeError)
  end

  it "decodes numpy temporal scalars without falling back to astype('int64') or PyArray wrapper helpers" do
    numpy =
      begin
        PythonCall.pyimport("numpy")
      rescue StandardError
        skip("numpy not available")
      end

    allow(PythonCall::Core).to receive(:pygetattr).and_wrap_original do |original, py, name|
      raise "unexpected numpy scalar astype('int64')/tolist() fallback" if name == "astype" || name == "tolist"

      original.call(py, name)
    end
    allow(PythonCall::Convert).to receive(:decode_numpy_scalar_via_pyarray).and_raise("unexpected numpy temporal PyArray fallback")

    dt = PythonCall.pyconvert(PythonCall::NumpyDates::DateTime64, numpy.datetime64.call("2024-01-02T03:04:05.123456", "us"))
    td = PythonCall.pyconvert(PythonCall::NumpyDates::TimeDelta64, numpy.timedelta64.call(1_500, "ms"))
    inline_us = PythonCall::NumpyDates::InlineDateTime64[:us]
    inline_ms = PythonCall::NumpyDates::InlineTimeDelta64[:ms]

    expect(dt).to eq(PythonCall::NumpyDates::DateTime64.new("2024-01-02 03:04:05.123456", :us, format: "%Y-%m-%d %H:%M:%S.%N"))
    expect(td).to eq(PythonCall::NumpyDates::TimeDelta64.new(1_500, :ms))
    expect(PythonCall.pyconvert(PythonCall::Missing, numpy.datetime64.call("NaT"))).to eq(PythonCall::MISSING)
    expect(PythonCall.pyconvert(NilClass, numpy.timedelta64.call("NaT"))).to be_nil
    expect(PythonCall::PyArray.new(numpy.array.call(numpy.datetime64.call("2024-01-02T03:04:05.123456", "us"))).to_a).to eq(inline_us.new(dt.to_i))
    expect(PythonCall::PyArray.new(numpy.array.call(numpy.timedelta64.call(1_500, "ms"))).to_a).to eq(inline_ms.new(td.to_i))
  end

  it "supports richer NumpyDates constructors and unit rescaling" do
    expect(PythonCall::NumpyDates::YEARS).to eq("Y")
    expect(PythonCall::NumpyDates::MICROSECONDS).to eq("us")
    expect(PythonCall::NumpyDates::OverflowError < RangeError).to eq(true)
    expect(PythonCall::NumpyDates::InexactError < RangeError).to eq(true)
    expect(PythonCall::NumpyDates.unit(:ms)).to eq("ms")
    expect(PythonCall::NumpyDates.unit_symbol(:ms)).to eq(:ms)
    expect(PythonCall::NumpyDates.unitscale(:us, :ms)).to eq([1, 1_000])
    expect(PythonCall::NumpyDates.unitscale(:ms, :us)).to eq([1_000, 1])
    expect(PythonCall::NumpyDates.rescale(2_001, :ms, :s)).to eq([2, 1])
    expect(PythonCall::NumpyDates.rescale(-1, :us, :ms)).to eq([-1, 999])
    expect(PythonCall::NumpyDates.rescale(900, [:s, 1], [:m, 15])).to eq([1, 0])
    expect(PythonCall::NumpyDates.normalize_unit(:ms)).to eq("ms")
    expect(PythonCall::NumpyDates.normalize_unit(Date)).to eq("D")
    expect(PythonCall::NumpyDates.normalize_unit(PythonCall::NumpyDates::Minute)).to eq("m")
    expect(PythonCall::NumpyDates.unitparam(:m, 15)).to eq(["m", 15])
    expect(PythonCall::NumpyDates.unit(PythonCall::NumpyDates::InlineDateTime64[:s, 5])).to eq("s")
    expect(PythonCall::NumpyDates.unitparam(PythonCall::NumpyDates::InlineDateTime64[:s, 5])).to eq(["s", 5])
    expect(PythonCall::NumpyDates.defaultunit("hello")).to eq("ns")
    expect(PythonCall::NumpyDates.defaultunit(Date.new(2024, 1, 2))).to eq("D")
    expect(PythonCall::NumpyDates.defaultunit(PythonCall::NumpyDates::Minute)).to eq("m")
    expect(Date.new(2024, 1, 2)).to be_a(PythonCall::NumpyDates::DatesInstant)
    expect(DateTime.iso8601("2024-01-02T03:04:05+00:00")).to be_a(PythonCall::NumpyDates::DatesInstant)
    expect(PythonCall::NumpyDates::Minute.new(15)).to be_a(PythonCall::NumpyDates::DatesPeriod)
    expect(PythonCall::NumpyDates::Picosecond.new(2_500)).not_to be_a(PythonCall::NumpyDates::DatesPeriod)
    expect(PythonCall::NumpyDates.instant_class_for(:D)).to eq(Date)
    expect(PythonCall::NumpyDates.instant_class_for(:ns)).to eq(DateTime)
    expect(PythonCall::NumpyDates.period_class_for(:ms)).to eq(PythonCall::NumpyDates::Millisecond)
    expect(PythonCall::NumpyDates.dates_period_class_for(:ms)).to eq(PythonCall::NumpyDates::Millisecond)
    expect(PythonCall::NumpyDates.dates_period_class_for(:ps)).to eq(nil)
    expect(PythonCall::NumpyDates.dates_period_classes).to include(PythonCall::NumpyDates::Millisecond)
    expect(PythonCall::NumpyDates.dates_period_classes).not_to include(PythonCall::NumpyDates::Picosecond)
    inline_us = PythonCall::NumpyDates::InlineDateTime64[:us]
    inline_ms = PythonCall::NumpyDates::InlineTimeDelta64[:ms]
    expect(inline_us.new(DateTime.iso8601("2024-01-02T03:04:05.123456+00:00"))).to be_a(inline_us)
    expect(inline_ms.new(PythonCall::TimeDelta.new(2_000_000))).to be_a(inline_ms)
    expect(PythonCall::NumpyDates::InlineDateTime64.new(Date.new(2024, 1, 2))).to be_a(PythonCall::NumpyDates::InlineDateTime64["D"])
    expect(PythonCall::NumpyDates::InlineTimeDelta64.new(PythonCall::TimeDelta.new(2_000_000), :ms)).to be_a(inline_ms)
    expect { PythonCall::NumpyDates::InlineDateTime64.new(1) }.to raise_error(ArgumentError)
    expect { PythonCall::NumpyDates::InlineTimeDelta64.new(1) }.to raise_error(ArgumentError)

    dt_day = PythonCall::NumpyDates::DateTime64.new(Date.new(2024, 1, 2))
    dt_pre_epoch = PythonCall::NumpyDates::DateTime64.new(Date.new(1969, 12, 31), :ns)
    dt_month = PythonCall::NumpyDates::DateTime64.new("1999-12-31", :M)
    dt_inline_tuple = PythonCall::NumpyDates::InlineDateTime64[:s, 2].new(1_800)
    dt_negative = DateTime.iso8601("1969-12-31T23:59:59+00:00")
    expect(dt_day.unit).to eq("D")
    expect(dt_day.step).to eq(1)
    expect(PythonCall::NumpyDates.defaultunit(dt_day)).to eq(["D", 1])
    expect(PythonCall::NumpyDates.value(dt_day)).to eq(dt_day.to_i)
    expect(dt_day.to_i).to eq(19_724)
    expect(dt_day.to_date).to eq(Date.new(2024, 1, 2))
    expect(dt_day.to_instant).to eq(Date.new(2024, 1, 2))
    expect(dt_day.to_s).to eq("2024-01-02")
    expect(dt_day.inspect).to eq('PythonCall::NumpyDates::DateTime64("2024-01-02", PythonCall::NumpyDates::DAYS)')
    expect(dt_pre_epoch.to_i).to eq(-86_400_000_000_000)
    expect(dt_month.to_i).to eq(359)
    expect(dt_inline_tuple.to_i).to eq(1_800)
    expect(dt_inline_tuple.to_datetime).to eq(DateTime.iso8601("1970-01-01T01:00:00+00:00"))
    expect(dt_inline_tuple.class.inspect).to eq("PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::SECONDS, 2]")
    expect(PythonCall::NumpyDates::DateTime64.new(1_800, [:s, 2]).inspect).to eq('PythonCall::NumpyDates::DateTime64("1970-01-01T01:00:00+00:00", (PythonCall::NumpyDates::SECONDS, 2))')
    expect(PythonCall::NumpyDates::DateTime64.new(dt_negative, :D).to_i).to eq(-1)
    expect(PythonCall::NumpyDates::DateTime64.new(dt_negative, :h).to_i).to eq(-1)
    expect(PythonCall::NumpyDates::DateTime64.new(dt_negative, :m).to_i).to eq(-1)
    expect(PythonCall::NumpyDates::DateTime64.new(dt_negative, :s).to_i).to eq(-1)

    dt_fine = PythonCall::NumpyDates::DateTime64.new(DateTime.iso8601("2024-01-02T03:04:05.123456+00:00"), "us")
    dt_parsed = PythonCall::NumpyDates::DateTime64.new("2024-01-02 03:04:05.123456", :us, format: "%Y-%m-%d %H:%M:%S.%N")
    expect(dt_parsed.unit).to eq("us")
    expect(PythonCall::NumpyDates.defaultunit(dt_parsed)).to eq(["us", 1])
    expect(PythonCall::NumpyDates::DateTime64.new(1, :us).to_s).to eq("1")
    expect(PythonCall::NumpyDates::DateTime64.new(1, :us).inspect).to eq("PythonCall::NumpyDates::DateTime64(1, PythonCall::NumpyDates::MICROSECONDS)")
    expect(PythonCall::NumpyDates::DateTime64.new("NaT", :D).inspect).to eq('PythonCall::NumpyDates::DateTime64("NaT", PythonCall::NumpyDates::DAYS)')
    expect(PythonCall::NumpyDates::DateTime64.new(-1, :us).to_datetime).to eq(DateTime.iso8601("1969-12-31T23:59:59.999+00:00"))
    expect(dt_parsed.to_unit(:ms).to_datetime.sec_fraction).to eq(Rational(123, 1000))
    dt_coarse = dt_fine.to_unit(:ms)
    expect(dt_coarse.unit).to eq("ms")
    expect(dt_fine.to_instant).to eq(DateTime.iso8601("2024-01-02T03:04:05.123+00:00"))
    expect(dt_fine.to_s).to eq(dt_fine.value.to_s)
    expect(dt_coarse.to_datetime.sec_fraction).to eq(Rational(123, 1000))
    expect(PythonCall::NumpyDates::DateTime64.new("NaT", :ms, format: "%Y").nat?).to eq(true)
    expect(PythonCall::NumpyDates::DateTime64.new("NaT").nat?).to eq(true)
    expect(PythonCall::NumpyDates.nan?(dt_day)).to eq(false)
    expect(PythonCall::NumpyDates.nan?(PythonCall::NumpyDates::DateTime64.new("NaT"))).to eq(true)
    expect(PythonCall::NumpyDates.isnan(PythonCall::NumpyDates::TimeDelta64.new("NaT"))).to eq(true)

    td = PythonCall::NumpyDates::TimeDelta64.new(PythonCall::TimeDelta.new(1_500_000), PythonCall::NumpyDates::MILLISECONDS)
    td_day = PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Day.new(1), :D)
    td_inline_tuple = PythonCall::NumpyDates::InlineTimeDelta64[:s, 2].new(1_800)
    expect(td.value).to eq(1_500)
    expect(PythonCall::NumpyDates.defaultunit(td)).to eq(["ms", 1])
    expect(PythonCall::NumpyDates.value(td_day)).to eq(1)
    expect(td_day.to_i).to eq(1)
    expect(td.to_time_delta).to eq(PythonCall::TimeDelta.new(1_500_000))
    td_exact = PythonCall::NumpyDates::TimeDelta64.new(PythonCall::TimeDelta.new(2_000_000), :ms)
    td_period = PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Minute.new(15))
    td_months = PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Month.new(3))
    expect(td_exact.to_unit(:s)).to eq(PythonCall::NumpyDates::TimeDelta64.new(2, "s"))
    expect(td_inline_tuple.to_second).to eq(PythonCall::NumpyDates::Second.new(3_600))
    expect(td_period.to_second).to eq(PythonCall::NumpyDates::Second.new(900))
    expect(td_months.to_month).to eq(PythonCall::NumpyDates::Month.new(3))
    expect(td_months.to_period).to eq(PythonCall::NumpyDates::Month.new(3))
    expect(PythonCall::NumpyDates.period_class_for(:ps)).to eq(PythonCall::NumpyDates::Picosecond)
    expect(PythonCall::NumpyDates::TimeDelta64.new(2_500, :ps).to_picosecond).to eq(PythonCall::NumpyDates::Picosecond.new(2_500))
    expect(PythonCall::NumpyDates::TimeDelta64.new(3_000, :fs).to_femtosecond).to eq(PythonCall::NumpyDates::Femtosecond.new(3_000))
    expect(PythonCall::NumpyDates::TimeDelta64.new(4_000, :as).to_attosecond).to eq(PythonCall::NumpyDates::Attosecond.new(4_000))
    expect(PythonCall::NumpyDates::TimeDelta64.new("NaT").nat?).to eq(true)
    expect(PythonCall::NumpyDates::TimeDelta64.new("NaT", :s).inspect).to eq('PythonCall::NumpyDates::TimeDelta64("NaT", PythonCall::NumpyDates::SECONDS)')
    expect(PythonCall::NumpyDates::TimeDelta64.new(1_800, [:s, 2]).inspect).to eq("PythonCall::NumpyDates::TimeDelta64(1800, (PythonCall::NumpyDates::SECONDS, 2))")
    expect(PythonCall::NumpyDates::InlineTimeDelta64[:s, 2].inspect).to eq("PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::SECONDS, 2]")
    expect { PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Millisecond.new(3_001), :s) }.to raise_error(PythonCall::NumpyDates::InexactError)
    expect { PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Day.new(-1), :W) }.to raise_error(PythonCall::NumpyDates::InexactError)
    expect { PythonCall::NumpyDates.normalize_pair(:s, 1 << 63) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { PythonCall::NumpyDates::DateTime64.new(1 << 63, :s) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { PythonCall::NumpyDates::TimeDelta64.new(1 << 63, :s) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { PythonCall::NumpyDates.rescale(1 << 63, :s, :ms) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { PythonCall::NumpyDates.rescale(PythonCall::NumpyDates::NAT, :s, 1, :ms, 1) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { PythonCall::NumpyDates.rescale(10, :s, 1, :as, 1) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { PythonCall::NumpyDates::DateTime64.new(DateTime.iso8601("1970-01-01T00:00:10+00:00"), :as) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Second.new(10), :as) }.to raise_error(PythonCall::NumpyDates::OverflowError)
    expect { td.to_unit(:s) }.to raise_error(RangeError)
    expect { PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Second.new(1)).to_minute }.to raise_error(PythonCall::NumpyDates::InexactError)
    expect { PythonCall::NumpyDates::TimeDelta64.new(PythonCall::TimeDelta.new(1), "ms") }.to raise_error(PythonCall::NumpyDates::InexactError)
  end

  it "supports inline NumpyDates targets for numpy scalars and typed PyArray wrappers" do
    begin
      numpy = PythonCall.pyimport("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    inline_us = PythonCall::NumpyDates::InlineDateTime64[:us]
    inline_ms = PythonCall::NumpyDates::InlineTimeDelta64[:ms]
    inline_generic_dt = PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS]
    inline_generic_td = PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS]
    py_dt = numpy.datetime64.call("2024-01-02T03:04:05.123456", "us")
    py_td = numpy.timedelta64.call(1_500, "ms")

    dt_inline = PythonCall.pyconvert(inline_us, py_dt)
    td_inline = PythonCall.pyconvert(inline_ms, py_td)
    dt_generic_inline = PythonCall.pyconvert(inline_generic_dt, py_dt)
    td_generic_inline = PythonCall.pyconvert(inline_generic_td, py_td)
    dt_base_inline = PythonCall.pyconvert(PythonCall::NumpyDates::InlineDateTime64, py_dt)
    td_base_inline = PythonCall.pyconvert(PythonCall::NumpyDates::InlineTimeDelta64, py_td)

    expect(dt_inline).to be_a(inline_us)
    expect(td_inline).to be_a(inline_ms)
    expect(dt_generic_inline).to be_a(inline_generic_dt)
    expect(td_generic_inline).to be_a(inline_generic_td)
    expect(dt_base_inline).to be_a(inline_us)
    expect(td_base_inline).to be_a(inline_ms)

    datetime_array = numpy.array.call([py_dt])
    timedelta_array = numpy.array.call([py_td])
    wrapped_dt = PythonCall.pyconvert(PythonCall.pyarraytype(inline_us), datetime_array)
    wrapped_td = PythonCall.pyconvert(PythonCall.pyarraytype(inline_ms), timedelta_array)
    wrapped_generic_dt = PythonCall.pyconvert(PythonCall.pyarraytype(inline_generic_dt), datetime_array)
    wrapped_generic_td = PythonCall.pyconvert(PythonCall.pyarraytype(inline_generic_td), timedelta_array)

    expect(wrapped_dt[0]).to be_a(inline_us)
    expect(wrapped_td[0]).to be_a(inline_ms)
    expect(wrapped_generic_dt[0]).to be_a(inline_generic_dt)
    expect(wrapped_generic_td[0]).to be_a(inline_generic_td)

    wrapped_dt[0] = DateTime.iso8601("2024-01-02T03:04:06+00:00")
    wrapped_td[0] = PythonCall::TimeDelta.new(2_000_000)

    expect(wrapped_dt[0]).to be_a(inline_us)
    expect(wrapped_dt[0]).to eq(inline_us.new("2024-01-02 03:04:06.000000", format: "%Y-%m-%d %H:%M:%S.%N"))
    expect(wrapped_td[0]).to eq(inline_ms.new(PythonCall::TimeDelta.new(2_000_000)))

    wrapped_generic_dt[0] = dt_inline.to_i
    wrapped_generic_td[0] = td_inline.to_i

    expect(wrapped_generic_dt[0]).to eq(inline_generic_dt.new(dt_inline.to_i))
    expect(wrapped_generic_td[0]).to eq(inline_generic_td.new(td_inline.to_i))

    generic_datetime_array = numpy.array.call([py_dt])
    generic_timedelta_array = numpy.array.call([py_td])
    wrapped_generic_dt_from_ruby = PythonCall.pyconvert(PythonCall.pyarraytype(inline_generic_dt), generic_datetime_array)
    wrapped_generic_td_from_ruby = PythonCall.pyconvert(PythonCall.pyarraytype(inline_generic_td), generic_timedelta_array)

    ruby_dt = DateTime.iso8601("2024-01-02T03:04:07+00:00")
    ruby_td = PythonCall::TimeDelta.new(2_000_000)
    wrapped_generic_dt_from_ruby[0] = ruby_dt
    wrapped_generic_td_from_ruby[0] = ruby_td

    expected_generic_dt_raw = PythonCall::NumpyDates::DateTime64.new(ruby_dt, :us).to_i
    expected_generic_td_raw = PythonCall::NumpyDates::TimeDelta64.new(ruby_td, :ms).to_i
    expect(wrapped_generic_dt_from_ruby[0]).to eq(inline_generic_dt.new(expected_generic_dt_raw))
    expect(wrapped_generic_td_from_ruby[0]).to eq(inline_generic_td.new(expected_generic_td_raw))
  end

  it "supports a README-style NumpyDates instant and period example" do
    begin
      numpy = PythonCall.import("numpy")
    rescue StandardError
      skip("numpy not available")
    end

    stamp = PythonCall::NumpyDates::DateTime64.new(
      "2024-01-02 03:04:05.123456",
      :us,
      format: "%Y-%m-%d %H:%M:%S.%N"
    )
    calendar = PythonCall.pyconvert(PythonCall::NumpyDates::DatesInstant, numpy.datetime64.call("2024-01-02", "D"))
    clock = PythonCall.pyconvert(PythonCall::NumpyDates::DatesInstant, numpy.datetime64.call("2024-01-02T03:04:05", "s"))
    scaled = PythonCall::NumpyDates.rescale(2_001, :ms, :s)
    quarter = PythonCall.pyconvert(PythonCall::NumpyDates::Month, numpy.timedelta64.call(3, "M"))
    clock_period = PythonCall.pyconvert(PythonCall::NumpyDates::DatesPeriod, numpy.timedelta64.call(15, "m"))
    fine_period = PythonCall.pyconvert(PythonCall::NumpyDates::Picosecond, numpy.timedelta64.call(2_500, "ps"))
    delay = PythonCall::NumpyDates::TimeDelta64.new(PythonCall::NumpyDates::Minute.new(15))

    expect(stamp.to_i).to eq(1_704_164_645_123_456)
    expect(stamp.to_unit(:ms).inspect).to eq('PythonCall::NumpyDates::DateTime64("2024-01-02T03:04:05+00:00", PythonCall::NumpyDates::MILLISECONDS)')
    expect(PythonCall::NumpyDates::InlineDateTime64[:us].inspect).to eq("PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::MICROSECONDS]")
    expect(PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS].inspect).to eq("PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS]")
    expect(PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS].inspect).to eq("PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS]")
    expect(calendar).to eq(Date.new(2024, 1, 2))
    expect(clock).to eq(DateTime.iso8601("2024-01-02T03:04:05+00:00"))
    expect(scaled).to eq([2, 1])
    expect(quarter).to eq(PythonCall::NumpyDates::Month.new(3))
    expect(clock_period).to eq(PythonCall::NumpyDates::Minute.new(15))
    expect(clock_period).to be_a(PythonCall::NumpyDates::DatesPeriod)
    expect(fine_period).to eq(PythonCall::NumpyDates::Picosecond.new(2_500))
    expect { PythonCall.pyconvert(PythonCall::NumpyDates::DatesPeriod, numpy.timedelta64.call(2_500, "ps")) }.to raise_error(TypeError)
    expect(delay.to_second).to eq(PythonCall::NumpyDates::Second.new(900))
  end

  it "supports explicit UNBOUND_UNITS inline temporal types" do
    generic_dt_type = PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS]
    generic_td_type = PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS]

    generic_dt = generic_dt_type.new("NaT")
    generic_td = generic_td_type.new(PythonCall::NumpyDates::NAT)

    expect(generic_dt).to be_a(generic_dt_type)
    expect(generic_td).to be_a(generic_td_type)
    expect(generic_dt.nat?).to eq(true)
    expect(generic_td.nat?).to eq(true)
    expect(generic_dt.unit).to be_nil
    expect(generic_td.unit).to be_nil
    expect(generic_dt.class.inspect).to eq("PythonCall::NumpyDates::InlineDateTime64[PythonCall::NumpyDates::UNBOUND_UNITS]")
    expect(generic_td.class.inspect).to eq("PythonCall::NumpyDates::InlineTimeDelta64[PythonCall::NumpyDates::UNBOUND_UNITS]")
  end

  it "passes intersected targets into pyconvert rules for broad requests" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbConvertTargetDemo:
            pass
      PY
      main_dict,
      main_dict
    )

    obj = main._PythonCallRbConvertTargetDemo.call

    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbConvertTargetDemo",
      String,
      ->(requested, _pyobj) { requested.name }
    )

    expect(PythonCall.pyconvert(String, obj)).to eq("String")
    expect(PythonCall.pyconvert(Object, obj)).to eq("String")
  end

  it "keeps broader same-converter fallback rules after narrower ones" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbConvertDedupDemo:
            pass
      PY
      main_dict,
      main_dict
    )

    obj = main._PythonCallRbConvertDedupDemo.call
    converter = lambda do |requested, _pyobj|
      requested == Object ? "wide-ok" : PythonCall.pyconvert_unconverted
    end

    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbConvertDedupDemo",
      String,
      converter
    )
    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbConvertDedupDemo",
      Object,
      converter
    )

    expect { PythonCall.pyconvert(String, obj) }.to raise_error(TypeError)
    expect(PythonCall.pyconvert(Object, obj)).to eq("wide-ok")
  end

  it "passes nested typed intersections into pyconvert rules" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbConvertTypedIntersectionDemo:
            pass
      PY
      main_dict,
      main_dict
    )

    obj = main._PythonCallRbConvertTypedIntersectionDemo.call

    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbConvertTypedIntersectionDemo",
      PythonCall.pyarrayof(Object),
      lambda do |requested, _pyobj|
        [requested.element_type == Symbol ? :typed : "typed"]
      end
    )

    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbConvertTypedIntersectionDemo",
      PythonCall.pyhashof(Symbol, Object),
      lambda do |requested, _pyobj|
        {answer: requested.value_type == Integer ? 42 : "42"}
      end
    )

    expect(PythonCall.pyconvert(PythonCall.pyarrayof(Symbol), obj)).to eq([:typed])
    expect(PythonCall.pyconvert(PythonCall.pyhashof(Symbol, Integer), obj)).to eq({answer: 42})
  end

  it "supports union pyconvert targets and explodes union-valued rules" do
    union = PythonCall.pyunion(String, Symbol)
    expect(PythonCall.pyconvert(union, PythonCall.pystr("hello"))).to eq("hello")
    expect(PythonCall.pyconvert(PythonCall.pyunion(NilClass, Integer), PythonCall.pybuiltins.None)).to be_nil
    expect(PythonCall::Convert.pyconvert_result(union, :hello)).to eq(:hello)
    expect { PythonCall.pyconvert(union, PythonCall.pyint(5)) }.to raise_error(TypeError)

    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbConvertUnionDemo:
            pass
      PY
      main_dict,
      main_dict
    )

    obj = main._PythonCallRbConvertUnionDemo.call

    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbConvertUnionDemo",
      PythonCall.pyunion(String, Symbol),
      lambda do |requested, _pyobj|
        requested == Symbol ? :union_symbol : "union_string"
      end
    )

    expect(PythonCall.pyconvert(String, obj)).to eq("union_string")
    expect(PythonCall.pyconvert(Symbol, obj)).to eq(:union_symbol)
    expect(PythonCall.pyconvert(PythonCall.pyunion(String, Symbol), obj)).to eq("union_string")
    expect(PythonCall.pyconvert(Object, obj)).to eq("union_string")
  end

  it "uses fast-path scalar conversion ahead of later rules" do
    main = PythonCall.pyimport("__main__")
    main_dict = main.__dict__
    PythonCall.pyexec(
      <<~PY,
        class _PythonCallRbFastStr(str):
            pass
      PY
      main_dict,
      main_dict
    )

    obj = main._PythonCallRbFastStr.call("hello")

    PythonCall.pyconvert_add_rule(
      "__main__:_PythonCallRbFastStr",
      String,
      ->(_requested, _pyobj) { "slow-custom" },
      PythonCall::PYCONVERT_PRIORITY_WRAP + 1
    )

    expect(PythonCall.pyconvert(String, obj)).to eq("hello")
    expect(PythonCall.pyconvert(PythonCall.pyunion(String, Symbol), obj)).to eq("hello")
    expect(PythonCall.pyconvert(Object, obj)).to eq("slow-custom")
  end

  it "supports pyconvert defaults and wrapped Ruby value conversion" do
    wrapped = PythonCall.py(Object.new)
    expect(PythonCall.pyconvert(Object, wrapped)).to equal(PythonCall.pyrbvalue(wrapped))

    obj = PythonCall.pyeval("object()")
    expect(PythonCall.pyconvert(String, obj, "fallback")).to eq("fallback")
  end

  it "exposes Convert helper results and pyconvertarg" do
    success = PythonCall::Convert.pyconvert_tryconvert(String, PythonCall.pystr("hello"))
    failure = PythonCall::Convert.pyconvert_tryconvert(String, PythonCall.pyeval("object()"))

    expect(success).to eq("hello")
    expect(PythonCall::Convert.pyconvert_isunconverted(success)).to eq(false)
    expect(PythonCall::Convert.pyconvert_isunconverted(failure)).to eq(true)
    expect(PythonCall::Convert.pyconvert_result(String, success)).to eq("hello")
    expect(PythonCall::Convert.pyconvert_result(success)).to eq("hello")
    expect { PythonCall::Convert.pyconvert_result(String, failure) }.to raise_error(TypeError)

    expect(PythonCall::Convert.pyconvertarg(String, PythonCall.pystr("ok"), "value")).to eq("ok")

    error = nil
    begin
      PythonCall::Convert.pyconvertarg(String, PythonCall.pyeval("object()"), "value")
    rescue PythonCall::PythonError => e
      error = e
    end

    expect(error).to be_a(PythonCall::PythonError)
    expect(error.context).to eq("pyconvertarg(value)")
    expect(PythonCall.pyconvert(String, PythonCall.pygetattr(error.t, "__name__"))).to eq("TypeError")
    expect(PythonCall.pyconvert(String, PythonCall.pystr(error.v))).to include("Cannot convert argument 'value'")
    expect(PythonCall.pyconvert(String, PythonCall.pystr(error.v))).to include("Ruby 'String'")
  end

  it "supports Symbol and concrete boolean-class pyconvert targets" do
    expect(PythonCall.pyconvert(Symbol, PythonCall.pystr("hello"))).to eq(:hello)
    expect(PythonCall.pyconvert(Object, PythonCall.pystr("hello"))).to eq("hello")
    expect(PythonCall.pyconvert(TrueClass, PythonCall.pybool(1))).to eq(true)
    expect(PythonCall.pyconvert(FalseClass, PythonCall.pybool(0))).to eq(false)
    expect { PythonCall.pyconvert(TrueClass, PythonCall.pybool(0)) }.to raise_error(TypeError)
  end

  it "supports broader Julia-style numeric fallback conversions" do
    frac = PythonCall.pyeval("__import__('fractions').Fraction(3, 4)")
    whole_frac = PythonCall.pyeval("__import__('fractions').Fraction(6, 3)")
    big_int = PythonCall.pyeval("3**200")

    expect(PythonCall.pyconvert(Numeric, PythonCall.pybool(1))).to eq(1)
    expect(PythonCall.pyconvert(Integer, PythonCall.pybool(1))).to eq(1)
    expect(PythonCall.pyconvert(Float, PythonCall.pybool(1))).to eq(1.0)

    expect(PythonCall.pyconvert(Float, PythonCall.pyint(5))).to eq(5.0)
    expect(PythonCall.pyconvert(Rational, PythonCall.pyint(5))).to eq(Rational(5, 1))
    expect(PythonCall.pyconvert(Complex, PythonCall.pyint(5))).to eq(Complex(5, 0))

    expect(PythonCall.pyconvert(Integer, PythonCall.pyfloat(5.0))).to eq(5)
    expect(PythonCall.pyconvert(Rational, PythonCall.pyfloat(0.5))).to eq(Rational(1, 2))
    expect(PythonCall.pyconvert(NilClass, PythonCall.pyfloat(Float::NAN))).to be_nil
    expect { PythonCall.pyconvert(Integer, PythonCall.pyfloat(1.25)) }.to raise_error(TypeError)

    expect(PythonCall.pyconvert(Integer, PythonCall.pyeval("1+0j"))).to eq(1)
    expect(PythonCall.pyconvert(Float, PythonCall.pyeval("1+0j"))).to eq(1.0)
    expect(PythonCall.pyconvert(Rational, PythonCall.pyeval("1+0j"))).to eq(Rational(1, 1))
    expect { PythonCall.pyconvert(Integer, PythonCall.pyeval("1+1j")) }.to raise_error(TypeError)

    expect(PythonCall.pyconvert(Float, frac)).to eq(0.75)
    expect(PythonCall.pyconvert(Complex, frac)).to eq(Complex(0.75, 0))
    expect(PythonCall.pyconvert(Integer, whole_frac)).to eq(2)
    expect { PythonCall.pyconvert(Integer, frac) }.to raise_error(TypeError)

    expect(PythonCall.pyconvert(Integer, big_int)).to eq(3**200)
    expect(PythonCall.pyconvert(Object, big_int)).to eq(3**200)
  end

  it "supports typed collection conversion targets" do
    expect(PythonCall.pyconvert(PythonCall.pyarrayof(Integer), PythonCall.pylist([1, 2, 3]))).to eq([1, 2, 3])
    expect(PythonCall.pyconvert(PythonCall.pyarrayof(PythonCall.pyunion(Integer, String)), PythonCall.pylist([1, "x"]))).to eq([1, "x"])
    expect { PythonCall.pyconvert(PythonCall.pyarrayof(Integer), PythonCall.pylist([1, "x"])) }.to raise_error(TypeError)

    expect(PythonCall.pyconvert(PythonCall.pysetof(Symbol), PythonCall.pyset(["a", "b"]))).to eq(Set[:a, :b])

    typed_hash = PythonCall.pyconvert(PythonCall.pyhashof(Symbol, Integer), PythonCall.pydict({"a" => 1, "b" => 2}))
    expect(typed_hash).to eq({a: 1, b: 2})
    expect(PythonCall::Convert.pyconvert_result(PythonCall.pyhashof(Symbol, Integer), typed_hash)).to eq({a: 1, b: 2})
    expect { PythonCall.pyconvert(PythonCall.pyhashof(Symbol, Integer), PythonCall.pydict({"a" => "x"})) }.to raise_error(TypeError)

    pair = PythonCall.pyconvert(PythonCall.pypairof(Symbol, Integer), PythonCall.py(PythonCall.pytuple("a", 2)))
    expect(pair).to eq(PythonCall::Pair.new(:a, 2))
    expect { PythonCall.pyconvert(PythonCall.pypairof(Symbol, Integer), PythonCall.py(PythonCall.pytuple("a", "x"))) }.to raise_error(TypeError)
  end

  it "supports typed tuple and namedtuple conversion targets" do
    tuple_value = PythonCall.py(PythonCall.pytuple(1, "x"))
    expect(PythonCall.pyconvert(PythonCall.pytupletype(Integer, Symbol), tuple_value)).to eq([1, :x])
    expect(PythonCall.pyconvert(PythonCall.pytupletype(Integer, rest: Symbol), PythonCall.py(PythonCall.pytuple([1])))).to eq([1])
    expect(PythonCall.pyconvert(PythonCall.pytupletype(Integer, rest: Symbol), PythonCall.py(PythonCall.pytuple(1, "x", "y")))).to eq([1, :x, :y])
    expect { PythonCall.pyconvert(PythonCall.pytupletype(Integer, Symbol), PythonCall.py(PythonCall.pytuple([1]))) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(PythonCall.pytupletype(Integer, rest: Symbol), PythonCall.py(PythonCall.pytuple(["x"]))) }.to raise_error(TypeError)
    expect { PythonCall.pyconvert(PythonCall.pytupletype(Integer, rest: Symbol), PythonCall.py(PythonCall.pytuple(1, 2))) }.to raise_error(TypeError)

    parts = PythonCall.import("pathlib").PurePosixPath.call("/tmp/demo.txt").parts
    expect(parts.to_ruby(PythonCall.pytupletype(String, rest: String))).to eq(["/", "tmp", "demo.txt"])

    namedtuple_value = PythonCall.pyeval("__import__('collections').namedtuple('Point', 'x y')('a', 2)")
    converted = PythonCall.pyconvert(PythonCall.pynamedtupleof(x: Symbol, y: Integer), namedtuple_value)
    expect(converted).to eq(PythonCall::NamedTuple.new(names: %i[x y], values: [:a, 2]))
    expect { PythonCall.pyconvert(PythonCall.pynamedtupleof(x: Symbol), namedtuple_value) }.to raise_error(TypeError)
  end
end
