# frozen_string_literal: true

require "ripper"

module PythonCall
  module PyExpr
    extend self

    BINARY_OPS = {
      "+" => :pyadd,
      "-" => :pysub,
      "*" => :pymul,
      "/" => :pytruediv,
      "**" => :pypow,
      "%" => :pymod,
      "<<" => :pylshift,
      ">>" => :pyrshift,
      "&" => :pyand,
      "|" => :pyor,
      "^" => :pyxor,
      "==" => :pyeq,
      "!=" => :pyne,
      "<=" => :pyle,
      "<" => :pylt,
      ">=" => :pyge,
      ">" => :pygt,
      "===" => :pyis
    }.freeze

    UNARY_OPS = {
      :-@ => :pyneg,
      :+@ => :pypos,
      :~ => :pyinv
    }.freeze

    HELPER_COMMANDS = %w[
      import from del rb
      rbbool rblen rbhash rbstr rbrepr rbascii rbbytes
      all any callable hasattr isinstance issubclass setattr delattr print help
      pycompile pyeval pyexec
    ].freeze
    COMPREHENSION_HELPERS = {
      "listfor" => :list,
      "tuplefor" => :tuple,
      "setfor" => :set,
      "dictfor" => :dict,
      "iterfor" => :iter
    }.freeze
    COMPILE_KEYWORDS = %i[mode filename flags dont_inherit optimize cached].freeze
    HOST_OPASSIGN_METHODS = {
      "+=" => :+,
      "-=" => :-,
      "*=" => :*,
      "/=" => :/,
      "%=" => :%,
      "**=" => :**,
      "<<=" => :<<,
      ">>=" => :>>,
      "&=" => :&,
      "|=" => :|,
      "^=" => :^
    }.freeze
    PY_OPASSIGN_METHODS = {
      "+=" => :pyiadd,
      "-=" => :pyisub,
      "*=" => :pyimul,
      "/=" => :pyitruediv,
      "%=" => :pyimod,
      "**=" => :pyipow,
      "<<=" => :pyilshift,
      ">>=" => :pyirshift,
      "&=" => :pyiand,
      "|=" => :pyior,
      "^=" => :pyixor
    }.freeze
    HOST_SAFE_NAV_NIL = Object.new.freeze

    def fetch_compile_cache(key)
      @compile_cache_lock ||= Mutex.new
      @compile_cache ||= {}

      @compile_cache_lock.synchronize do
        cached = @compile_cache[key]
        return cached unless cached.nil?

        @compile_cache[key] = yield
      end
    end

    def eval(source, env = nil, location: nil, **kwargs)
      env_hash = normalize_env(env, kwargs)
      sexp = Ripper.sexp(source)
      raise SyntaxError, "invalid pyexpr syntax" if sexp.nil?

      body = sexp.fetch(1)
      raise SyntaxError, "pyexpr expects a single expression" unless body.length == 1

      Evaluator.new(env_hash, location, backing_env: env).evaluate(body.first)
    end

    def exec(source, env = nil, location: nil, **kwargs)
      env_hash = normalize_env(env, kwargs)
      sexp = Ripper.sexp(source)
      raise SyntaxError, "invalid pyexpr syntax" if sexp.nil?

      Evaluator.new(env_hash, location, backing_env: env).evaluate_statements(sexp.fetch(1))
    end

    class Evaluator
      class HostNext < Exception
        attr_reader :value

        def initialize(value)
          @value = value
          super()
        end
      end

      class HostBreak < Exception
        attr_reader :value

        def initialize(value)
          @value = value
          super()
        end
      end

      class HostRedo < Exception
      end

      def initialize(env, location, backing_env: nil)
        @env = env.transform_keys(&:to_s)
        @location = location
        @backing_env = backing_env
        @py_local_scopes = []
        @host_local_scopes = []
      end

      def evaluate(node, index_context: false)
        raise SyntaxError, "unsupported empty pyexpr node" if node.nil?

        type = node.fetch(0)
        case type
        when :@int
          PythonCall.py(Integer(node.fetch(1)))
        when :@float
          PythonCall.py(Float(node.fetch(1)))
        when :string_literal
          PythonCall.py(evaluate_string_literal(node))
        when :symbol_literal
          evaluate_symbol_literal(node)
        when :array
          PythonCall.pylist(evaluate_array_entries(node.fetch(1)))
        when :hash
          evaluate_hash(node)
        when :vcall
          resolve_identifier(node.fetch(1))
        when :var_ref
          evaluate_var_ref(node.fetch(1))
        when :fcall
          resolve_identifier(node.fetch(1))
        when :call
          receiver = evaluate(node.fetch(1))
          PythonCall.pygetattr(receiver, token_text(node.fetch(3)))
        when :method_add_arg
          helper_token = helper_call_token(node.fetch(1))
          return evaluate_helper(token_text(helper_token), node.fetch(2), helper_token) unless helper_token.nil?

          callee = evaluate(node.fetch(1))
          args, kwargs = extract_call_args(node.fetch(2))
          call_value(callee, *args, **kwargs)
        when :method_add_block
          evaluate_method_add_block(node)
        when :aref
          receiver = evaluate(node.fetch(1))
          key = build_index_key(node.fetch(2))
          PythonCall.pygetitem(receiver, key)
        when :command
          evaluate_command(node.fetch(1), node.fetch(2))
        when :command_call
          receiver = evaluate(node.fetch(1))
          args, kwargs = extract_call_args(node.fetch(4))
          call_value(resolve_command_receiver(receiver, node.fetch(3)), *args, **kwargs)
        when :binary
          evaluate_binary(node.fetch(1), node.fetch(2), node.fetch(3))
        when :unary
          evaluate_unary(node.fetch(1), node.fetch(2))
        when :paren
          evaluate_program(node.fetch(1))
        when :ifop
          condition = evaluate(node.fetch(1))
          PythonCall.pytruth(condition) ? evaluate(node.fetch(2)) : evaluate(node.fetch(3))
        when :if_mod
          PythonCall.pytruth(evaluate(node.fetch(1))) ? evaluate(node.fetch(2)) : py_none
        when :unless_mod
          PythonCall.pytruth(evaluate(node.fetch(1))) ? py_none : evaluate(node.fetch(2))
        when :assign, :opassign
          evaluate_statement(node)
        when :begin, :if, :unless, :while, :for
          evaluate_statement(node)
        when :dot2
          build_slice(node.fetch(1), node.fetch(2), exclusive: false, index_context: index_context)
        when :dot3
          build_slice(node.fetch(1), node.fetch(2), exclusive: true, index_context: index_context)
        else
          raise SyntaxError, "unsupported pyexpr node #{type.inspect}"
        end
      end

      def evaluate_statements(nodes)
        return py_none if nodes.nil? || nodes.empty?

        result = py_none
        nodes.each do |node|
          next if node.nil? || node.fetch(0) == :void_stmt

          result = evaluate_statement(node)
        end
        result
      end

      private

      def evaluate_program(nodes)
        raise SyntaxError, "pyexpr expects a single expression" unless nodes.is_a?(Array) && nodes.length == 1

        evaluate(nodes.first)
      end

      def evaluate_statement(node)
        type = node.fetch(0)
        case type
        when :assign
          value = evaluate(node.fetch(2))
          assign_target(node.fetch(1), value)
          value
        when :opassign
          evaluate_py_opassign(node)
        when :command
          name = token_text(node.fetch(1))
          return evaluate_import_statement(name, node.fetch(2)) if %w[import from].include?(name)

          evaluate(node)
        when :if
          evaluate_conditional(node.fetch(1), node.fetch(2), node.fetch(3))
        when :unless
          condition = evaluate(node.fetch(1))
          PythonCall.pytruth(condition) ? evaluate_else_clause(node.fetch(3)) : evaluate_statements(node.fetch(2, []))
        when :while
          while PythonCall.pytruth(evaluate(node.fetch(1)))
            evaluate_statements(node.fetch(2, []))
          end
          py_none
        when :for
          evaluate_for(node.fetch(1), node.fetch(2), node.fetch(3))
        when :begin
          evaluate_body_stmt(node.fetch(1))
        else
          evaluate(node)
        end
      end

      def evaluate_command(name_token, args_node)
        name = token_text(name_token)
        return evaluate_helper(name, args_node, name_token) if HELPER_COMMANDS.include?(name)

        args, kwargs = extract_call_args(args_node)

        call_value(resolve_identifier(name_token), *args, **kwargs)
      end

      def evaluate_import_statement(name, args_node)
        args, kwargs = extract_control_args(args_node)
        case name
        when "import"
          bind_import_statement(args, kwargs)
        when "from"
          bind_from_statement(args, kwargs)
        else
          raise ArgumentError, "unsupported import statement #{name.inspect}"
        end
        py_none
      end

      def evaluate_conditional(condition_node, then_nodes, else_node)
        condition = evaluate(condition_node)
        if PythonCall.pytruth(condition)
          evaluate_statements(then_nodes)
        else
          evaluate_else_clause(else_node)
        end
      end

      def evaluate_else_clause(node)
        return py_none if node.nil?

        type = node.fetch(0)
        case type
        when :else
          evaluate_statements(node.fetch(1, []))
        when :elsif
          evaluate_conditional(node.fetch(1), node.fetch(2), node.fetch(3))
        else
          raise SyntaxError, "unsupported pyexpr else clause #{type.inspect}"
        end
      end

      def evaluate_body_stmt(node)
        raise SyntaxError, "unsupported pyexpr begin body" unless node.fetch(0) == :bodystmt
        raise SyntaxError, "rescue/ensure are not supported in pyexpr" unless node.fetch(2).nil? && node.fetch(3).nil? && node.fetch(4).nil?

        evaluate_statements(node.fetch(1, []))
      end

      def evaluate_for(target_node, iterable_node, body_nodes)
        iterator = PythonCall.pyiter(evaluate(iterable_node))
        begin
          loop do
            value = PythonCall.unsafe_pynext(iterator)
            break if PythonCall.pyisnull(value)

            begin
              assign_target(target_node, value)
              evaluate_statements(body_nodes)
            ensure
              PythonCall.pydel!(value)
            end
          end
        ensure
          PythonCall.pydel!(iterator)
        end
        py_none
      end

      def assign_target(target_node, value)
        type = target_node.fetch(0)
        case type
        when :var_field
          assign_identifier(token_text(target_node.fetch(1)), value)
        when :field
          receiver = evaluate(target_node.fetch(1))
          PythonCall.pysetattr(receiver, token_text(target_node.fetch(3)), value)
        when :aref_field
          receiver = evaluate(target_node.fetch(1))
          key = build_index_key(target_node.fetch(2))
          PythonCall.pysetitem(receiver, key, value)
        else
          raise SyntaxError, "unsupported pyexpr assignment target #{type.inspect}"
        end
      end

      def read_assign_target(target_node)
        type = target_node.fetch(0)
        case type
        when :var_field
          resolve_identifier(target_node.fetch(1))
        when :field
          receiver = evaluate(target_node.fetch(1))
          PythonCall.pygetattr(receiver, token_text(target_node.fetch(3)))
        when :aref_field
          receiver = evaluate(target_node.fetch(1))
          key = build_index_key(target_node.fetch(2))
          PythonCall.pygetitem(receiver, key)
        else
          raise SyntaxError, "unsupported pyexpr assignment target #{type.inspect}"
        end
      end

      def evaluate_py_opassign(node)
        target_node = node.fetch(1)
        operator = token_text(node.fetch(2))
        current = read_assign_target(target_node)
        value =
          case operator
          when "||="
            PythonCall.pytruth(current) ? current : evaluate(node.fetch(3))
          when "&&="
            PythonCall.pytruth(current) ? evaluate(node.fetch(3)) : current
          else
            helper = PY_OPASSIGN_METHODS.fetch(operator) { raise SyntaxError, "unsupported pyexpr opassign #{operator.inspect}" }
            PythonCall.public_send(helper, current, evaluate(node.fetch(3)))
          end
        assign_target(target_node, value)
        value
      end

      def bind_import_statement(args, kwargs)
        raise ArgumentError, "import requires at least one module name" if args.empty? && kwargs.empty?

        plain_imports = []
        aliased_imports = []

        args.each do |entry|
          if import_alias_pair?(entry)
            module_name, alias_name = entry
            aliased_imports << [normalize_module_name(module_name), normalize_binding_name(alias_name)]
          else
            plain_imports << normalize_module_name(entry)
          end
        end

        if kwargs == {as: kwargs[:as]}
          raise ArgumentError, "import with keyword aliases expects exactly one module name" unless plain_imports.length == 1 && aliased_imports.empty?

          aliased_imports << [plain_imports.pop, normalize_binding_name(kwargs[:as])]
        else
          kwargs.each do |module_name, alias_name|
            aliased_imports << [normalize_module_name(module_name), normalize_binding_name(alias_name)]
          end
        end

        plain_imports.each do |module_name|
          store_identifier(default_import_binding(module_name), PythonCall.import(module_name), wrap: false)
        end

        aliased_imports.each do |module_name, alias_name|
          store_identifier(alias_name, PythonCall.import(module_name), wrap: false)
        end
      end

      def bind_from_statement(args, kwargs)
        raise ArgumentError, "from requires a module name and at least one imported name" if args.empty?

        module_name = normalize_module_name(args.shift)
        raise ArgumentError, "from requires at least one imported name" if args.empty? && kwargs.empty?

        mod = PythonCall.import(module_name)
        args.each do |entry|
          if import_alias_pair?(entry)
            attr_name, alias_name = entry
            attr_name = normalize_attr_name(attr_name)
            store_identifier(normalize_binding_name(alias_name), resolve_nested_pyattr(mod, attr_name), wrap: false)
            next
          end

          attr_name = normalize_attr_name(entry)
          store_identifier(default_attr_binding(attr_name), resolve_nested_pyattr(mod, attr_name), wrap: false)
        end

        kwargs.each do |attr_name, alias_name|
          attr_name = normalize_attr_name(attr_name)
          store_identifier(normalize_binding_name(alias_name), resolve_nested_pyattr(mod, attr_name), wrap: false)
        end
      end

      def assign_identifier(name, value)
        @py_local_scopes.reverse_each do |scope|
          if scope.key?(name.to_s)
            scope[name.to_s] = value
            return value
          end
        end

        store_identifier(name, value)
      end

      def store_identifier(name, value, wrap: true)
        stored = wrap ? PythonCall.py(value) : value
        @env[name.to_s] = stored
        write_back_identifier(name, stored)
        stored
      end

      def write_back_identifier(name, value)
        return if @backing_env.nil?

        name = name.to_s
        if @backing_env.key?(name)
          @backing_env[name] = value
        elsif @backing_env.key?(name.to_sym)
          @backing_env[name.to_sym] = value
        else
          @backing_env[name.to_sym] = value
        end
      end

      def call_value(callee, *args, **kwargs)
        if PythonCall.ispy(callee)
          return kwargs.empty? ? PythonCall.pycall(callee, *args) : PythonCall.pycall(callee, *args, PythonCall.kwargs(**kwargs))
        end

        unless callee.respond_to?(:call)
          raise TypeError, "pyexpr target is not callable"
        end

        kwargs.empty? ? callee.call(*args) : callee.call(*args, **kwargs)
      end

      def resolve_command_receiver(receiver, method_token)
        method_name = token_text(method_token)
        if PythonCall.ispy(receiver)
          PythonCall.pygetattr(receiver, method_name)
        else
          receiver.method(method_name)
        end
      end

      def dispatch_ruby_helper(name, args, kwargs)
        if kwargs.empty?
          PythonCall.public_send(name, *args)
        else
          PythonCall.public_send(name, *args, **kwargs)
        end
      end

      def delete_targets(args_node)
        args_node = unwrap_args_node(args_node)

        targets = args_node.fetch(1, [])
        raise SyntaxError, "del requires at least one target" if targets.empty?

        targets.each { |target| delete_target(target) }
      end

      def delete_target(target_node)
        type = target_node.fetch(0)
        case type
        when :call
          receiver = evaluate(target_node.fetch(1))
          PythonCall.pydelattr(receiver, token_text(target_node.fetch(3)))
        when :aref
          receiver = evaluate(target_node.fetch(1))
          key = build_index_key(target_node.fetch(2))
          PythonCall.pydelitem(receiver, key)
        else
          raise SyntaxError, "del target must be an attribute or index expression"
        end
      end

      def evaluate_var_ref(token)
        token_type = token.fetch(0)
        case token_type
        when :@kw
          keyword = token.fetch(1)
          return Core.pygetattr(PythonCall.pybuiltins, "None") if keyword == "nil"
          return Core.pygetattr(PythonCall.pybuiltins, keyword.capitalize) if %w[true false].include?(keyword)
          return PythonCall.py(@location.path) if keyword == "__FILE__" && !@location.nil?
          return PythonCall.py(@location.lineno) if keyword == "__LINE__" && !@location.nil?

          raise NameError, "unsupported pyexpr keyword #{keyword}"
        when :@const, :@ident
          resolve_identifier(token)
        else
          raise SyntaxError, "unsupported pyexpr variable reference #{token_type.inspect}"
        end
      end

      def resolve_identifier(token)
        name = token_text(token)
        @py_local_scopes.reverse_each do |scope|
          return scope.fetch(name) if scope.key?(name)
        end
        builtin = resolve_builtin(name)
        return builtin unless builtin.nil?
        return @env.fetch(name) if @env.key?(name)
        return Object.const_get(name) if token.fetch(0) == :@const && Object.const_defined?(name)

        raise NameError, "unknown pyexpr identifier #{name.inspect}"
      end

      def resolve_builtin(name)
        return Core.pygetattr(PythonCall.pybuiltins, name) if Core.pyhasattr?(PythonCall.pybuiltins, name)

        nil
      end

      def control_name(node)
        type = node.fetch(0)
        case type
        when :vcall, :fcall
          token_text(node.fetch(1))
        when :var_ref
          control_name_from_token(node.fetch(1))
        when :call
          parent = control_name(node.fetch(1))
          "#{parent}.#{token_text(node.fetch(3))}"
        when :const_path_ref
          parent = control_name(node.fetch(1))
          "#{parent}.#{token_text(node.fetch(2))}"
        when :top_const_ref
          token_text(node.fetch(1))
        when :symbol_literal
          evaluate_symbol_literal(node).to_s
        when :string_literal
          evaluate_string_literal(node)
        else
          raise SyntaxError, "not a control-name expression"
        end
      end

      def control_name_from_token(token)
        token_type = token.fetch(0)
        case token_type
        when :@ident, :@const
          token_text(token)
        else
          raise SyntaxError, "not a control-name token"
        end
      end

      def evaluate_control_arg(node)
        if node.fetch(0) == :array
          entries = node.fetch(1, [])
          return [evaluate_control_arg(entries[0]), host_evaluate(entries[1])] if entries.length == 2
        end

        control_name(node)
      rescue SyntaxError
        host_evaluate(node)
      end

      def evaluate_hash(node)
        assoclist = node.fetch(1)
        dict = PythonCall.pydict({})
        return dict if assoclist.nil?

        assoclist.fetch(1, []).each do |entry|
          if entry.fetch(0) == :assoc_splat
            coerce_keyword_splat_hash(evaluate(entry.fetch(1)), evaluator: :evaluate).each do |key, value|
              PythonCall.pysetitem(dict, key, value)
            end
            next
          end

          key_node = entry.fetch(1)
          value_node = entry.fetch(2)
          key =
            if key_node.fetch(0) == :@label
              key_node.fetch(1).delete_suffix(":")
            else
              evaluate(key_node)
            end
          PythonCall.pysetitem(dict, key, evaluate(value_node))
        end
        dict
      end

      def extract_call_args(args_node)
        return [[], {}] if args_node.nil?

        positional = []
        keywords = {}

        expand_argument_entries(unwrap_args_node(args_node).fetch(1)).each do |arg|
          if splat_entry?(arg)
            positional.concat(coerce_splat_values(evaluate(arg.fetch(1)), context: "pyexpr"))
          elsif arg.fetch(0) == :bare_assoc_hash
            merge_keyword_hash!(keywords, arg.fetch(1, []))
          else
            positional << evaluate(arg)
          end
        end

        [positional, keywords]
      end

      def extract_control_args(args_node)
        return [[], {}] if args_node.nil?

        positional = []
        keywords = {}

        expand_argument_entries(unwrap_args_node(args_node).fetch(1)).each do |arg|
          if splat_entry?(arg)
            positional.concat(coerce_splat_values(host_evaluate(arg.fetch(1)), context: "pyexpr"))
          elsif arg.fetch(0) == :bare_assoc_hash
            merge_keyword_hash!(keywords, arg.fetch(1, []), evaluator: :host_evaluate)
          else
            positional << evaluate_control_arg(arg)
          end
        end

        [positional, keywords]
      end

      def build_positional_nodes(args_node)
        return [] if args_node.nil?

        expand_argument_entries(unwrap_args_node(args_node).fetch(1)).each do |arg|
          raise SyntaxError, "splat arguments are not supported for cached py helper forms" if splat_entry?(arg)
        end.reject { |arg| arg.fetch(0) == :bare_assoc_hash }
      end

      def extract_host_call_args(args_node)
        return [[], {}] if args_node.nil? || args_node == []

        positional = []
        keywords = {}

        expand_argument_entries(unwrap_args_node(args_node).fetch(1)).each do |arg|
          if splat_entry?(arg)
            positional.concat(coerce_splat_values(host_evaluate(arg.fetch(1)), context: "rb"))
          elsif arg.fetch(0) == :bare_assoc_hash
            merge_keyword_hash!(keywords, arg.fetch(1, []), evaluator: :host_evaluate)
          else
            positional << host_evaluate(arg)
          end
        end

        [positional, keywords]
      end

      def extract_host_call_parts(args_node)
        return [[], {}, nil] if args_node.nil? || args_node == []

        args_node = unwrap_host_call_args_node(args_node)
        positional = []
        keywords = {}

        expand_argument_entries(args_node.fetch(1)).each do |arg|
          if splat_entry?(arg)
            positional.concat(coerce_splat_values(host_evaluate(arg.fetch(1)), context: "rb"))
          elsif arg.fetch(0) == :bare_assoc_hash
            merge_keyword_hash!(keywords, arg.fetch(1, []), evaluator: :host_evaluate)
          else
            positional << host_evaluate(arg)
          end
        end

        [positional, keywords, build_host_block_pass(args_node.fetch(2))]
      end

      def merge_keyword_hash!(keywords, entries, evaluator: :evaluate)
        entries.each do |entry|
          if entry.fetch(0) == :assoc_splat
            coerce_keyword_splat_hash(send(evaluator, entry.fetch(1)), evaluator: evaluator).each do |key, val|
              keywords[key.to_sym] = val
            end
            next
          end

          key_node = entry.fetch(1)
          value_node = entry.fetch(2)
          key =
            if key_node.fetch(0) == :@label
              key_node.fetch(1).delete_suffix(":")
            else
              key_value = send(evaluator, key_node)
              key_value.is_a?(Symbol) ? key_value.to_s : key_value.to_s
            end
          keywords[key.to_sym] = send(evaluator, value_node)
        end
      end

      def build_index_key(args_node)
        raise SyntaxError, "unsupported pyexpr index args" unless args_node.fetch(0) == :args_add_block
        raise SyntaxError, "blocks are not supported in pyexpr indexes" unless args_node.fetch(2) == false

        keys = expand_argument_values(args_node.fetch(1), evaluator: :evaluate_index_entry, context: "pyexpr")
        raise SyntaxError, "pyexpr index requires at least one key" if keys.empty?

        keys.length == 1 ? keys.first : PythonCall.pytuple(*keys)
      end

      def evaluate_array_entries(entries_node)
        expand_argument_values(entries_node, evaluator: :evaluate, context: "pyexpr")
      end

      def evaluate_host_array_entries(entries_node)
        expand_argument_values(entries_node, evaluator: :host_evaluate, context: "rb")
      end

      def expand_argument_values(entries_node, evaluator:, context:)
        expand_argument_entries(entries_node).each_with_object([]) do |entry, values|
          if splat_entry?(entry)
            values.concat(coerce_splat_values(send(evaluator, entry.fetch(1)), context: context))
          else
            values << send(evaluator, entry)
          end
        end
      end

      def expand_argument_entries(entries_node)
        return [] if entries_node.nil?

        if entries_node.is_a?(Array) && !entries_node.empty? && entries_node.fetch(0) == :args_add_star
          return expand_argument_entries(entries_node.fetch(1)) +
            [[:__pythoncall_splat__, entries_node.fetch(2)]] +
            expand_argument_entries(entries_node.drop(3))
        end

        return entries_node if entries_node.is_a?(Array)

        raise SyntaxError, "unsupported pyexpr argument entries #{entries_node.inspect}"
      end

      def splat_entry?(entry)
        entry.is_a?(Array) && entry.fetch(0) == :__pythoncall_splat__
      end

      def coerce_splat_values(value, context:)
        return [] if value.nil?
        return value if value.is_a?(Array)

        if value.respond_to?(:to_a)
          converted = value.to_a
          return converted unless converted.nil?
        end

        if value.respond_to?(:to_ary)
          converted = value.to_ary
          return converted unless converted.nil?
        end

        raise TypeError, "#{context} splat must evaluate to an Array-like value"
      end

      def coerce_keyword_splat_hash(value, evaluator:)
        return value if value.is_a?(Hash)

        if evaluator == :host_evaluate
          if value.respond_to?(:to_hash)
            converted = value.to_hash
            return converted if converted.is_a?(Hash)
          end
        else
          if PythonCall.ispy(value)
            begin
              return PythonCall.pyconvert(Hash, value)
            rescue StandardError
              # fall through to to_h handling below
            end
          end

          if value.respond_to?(:to_h)
            converted = value.to_h
            return converted if converted.is_a?(Hash)
          end
        end

        raise TypeError, "keyword splat must evaluate to a Hash-like mapping"
      end

      def evaluate_index_entry(node)
        evaluate(node, index_context: true)
      end

      def evaluate_binary(lhs_node, op, rhs_node)
        if op == :"&&"
          lhs = evaluate(lhs_node)
          return lhs unless PythonCall.pytruth(lhs)

          return evaluate(rhs_node)
        end

        if op == :"||"
          lhs = evaluate(lhs_node)
          return lhs if PythonCall.pytruth(lhs)

          return evaluate(rhs_node)
        end

        helper = BINARY_OPS.fetch(op.to_s) { raise SyntaxError, "unsupported pyexpr binary operator #{op.inspect}" }
        PythonCall.public_send(helper, evaluate(lhs_node), evaluate(rhs_node))
      end

      def evaluate_unary(op, expr_node)
        if op == :not || op == :!
          return !PythonCall.pytruth(evaluate(expr_node))
        end

        helper = UNARY_OPS.fetch(op) { raise SyntaxError, "unsupported pyexpr unary operator #{op.inspect}" }
        PythonCall.public_send(helper, evaluate(expr_node))
      end

      def build_slice(start_node, stop_node, exclusive:, index_context:)
        raise SyntaxError, "ranges are only supported in pyexpr index expressions" unless index_context

        start_value = start_node.nil? ? nil : evaluate(start_node)
        stop_value = stop_node.nil? ? nil : evaluate(stop_node)
        stop_value = exclusive ? stop_value : inclusive_stop(stop_value)
        PythonCall.pyslice(start_value, stop_value)
      end

      def inclusive_stop(stop_value)
        return nil if stop_value.nil?
        return stop_value + 1 if stop_value.is_a?(Integer)

        PythonCall.pyadd(stop_value, 1)
      end

      def evaluate_string_literal(node)
        content = node.fetch(1)
        return "" if content.nil?
        raise SyntaxError, "unsupported string literal in pyexpr" unless content.fetch(0) == :string_content

        content.drop(1).map { |part| evaluate_string_part(part) }.join
      end

      def evaluate_string_part(node)
        type = node.fetch(0)
        case type
        when :@tstring_content
          node.fetch(1)
        when :string_embexpr
          value = evaluate_program(node.fetch(1))
          if PythonCall.ispy(value)
            PythonCall.pyconvert(String, PythonCall.pystr(value))
          else
            value.to_s
          end
        else
          raise SyntaxError, "unsupported pyexpr string part #{type.inspect}"
        end
      end

      def evaluate_symbol_literal(node)
        symbol = node.fetch(1)
        type = symbol.fetch(0)
        case type
        when :symbol
          token = symbol.fetch(1)
          token_text(token).to_sym
        else
          raise SyntaxError, "unsupported pyexpr symbol literal #{type.inspect}"
        end
      end

      def token_text(token)
        token.fetch(1)
      end

      def helper_call_token(node)
        return nil unless %i[fcall vcall].include?(node.fetch(0))

        token = node.fetch(1)
        name = token_text(token)
        HELPER_COMMANDS.include?(name) ? token : nil
      end

      def evaluate_helper(name, args_node, helper_token = nil)
        case name
        when "import"
          args, kwargs = extract_control_args(args_node)
          raise ArgumentError, "import does not accept keyword arguments in pyexpr" unless kwargs.empty?

          PythonCall.import(*args)
        when "from"
          args, kwargs = extract_control_args(args_node)
          raise ArgumentError, "from does not accept keyword arguments in pyexpr" unless kwargs.empty?

          PythonCall.from(*args)
        when "del"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "del does not accept keyword arguments in pyexpr" unless kwargs.empty?

          delete_targets(args_node)
          py_none
        when "rb"
          evaluate_host_splice(args_node)
        when "rbbool"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pytruth(value) }
        when "rblen"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pylen(value) }
        when "rbhash"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pyhash(value) }
        when "rbstr"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pyconvert(String, PythonCall.pystr(value)) }
        when "rbrepr"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pyconvert(String, PythonCall.pyrepr(value)) }
        when "rbascii"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pyconvert(String, PythonCall.pyascii(value)) }
        when "rbbytes"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pyconvert(String, PythonCall.pybytes(value)).b }
        when "all"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pyall(value) }
        when "any"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pyany(value) }
        when "callable"
          evaluate_ruby_conversion_helper(args_node, name) { |value| PythonCall.pycallable(value) }
        when "hasattr"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "hasattr does not accept keyword arguments in pyexpr" unless kwargs.empty?
          raise ArgumentError, "hasattr expects exactly two arguments" unless args.length == 2

          PythonCall.pyhasattr(args[0], args[1])
        when "isinstance"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "isinstance does not accept keyword arguments in pyexpr" unless kwargs.empty?
          raise ArgumentError, "isinstance expects exactly two arguments" unless args.length == 2

          PythonCall.pyisinstance(args[0], args[1])
        when "issubclass"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "issubclass does not accept keyword arguments in pyexpr" unless kwargs.empty?
          raise ArgumentError, "issubclass expects exactly two arguments" unless args.length == 2

          PythonCall.pyissubclass(args[0], args[1])
        when "setattr"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "setattr does not accept keyword arguments in pyexpr" unless kwargs.empty?
          raise ArgumentError, "setattr expects exactly three arguments" unless args.length == 3

          PythonCall.pysetattr(args[0], args[1], args[2])
          nil
        when "delattr"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "delattr does not accept keyword arguments in pyexpr" unless kwargs.empty?
          raise ArgumentError, "delattr expects exactly two arguments" unless args.length == 2

          PythonCall.pydelattr(args[0], args[1])
          nil
        when "print"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "print does not accept keyword arguments in pyexpr" unless kwargs.empty?

          PythonCall.pyprint(*args)
        when "help"
          args, kwargs = extract_call_args(args_node)
          raise ArgumentError, "help does not accept keyword arguments in pyexpr" unless kwargs.empty?
          raise ArgumentError, "help expects at most one argument" unless args.length <= 1

          args.empty? ? PythonCall.pyhelp : PythonCall.pyhelp(args[0])
        when "pycompile"
          evaluate_pycompile_helper(args_node, helper_token)
        when "pyeval"
          evaluate_pyeval_helper(args_node, helper_token)
        when "pyexec"
          evaluate_pyexec_helper(args_node, helper_token)
        else
          raise ArgumentError, "unsupported helper #{name.inspect}"
        end
      end

      def evaluate_method_add_block(node)
        call_node = node.fetch(1)
        block_node = node.fetch(2)
        helper_name = block_helper_name(call_node)
        return evaluate_with_block(call_node, block_node) if %w[with pywith].include?(helper_name)
        return evaluate_host_splice_block(call_node, block_node) if helper_name == "rb"
        return evaluate_comprehension_block(call_node, block_node, COMPREHENSION_HELPERS.fetch(helper_name)) if COMPREHENSION_HELPERS.key?(helper_name)

        raise SyntaxError, "blocks are only supported for with(...), rb, and comprehension helpers in pyexpr"
      end

      def block_helper_name(call_node)
        type = call_node.fetch(0)
        case type
        when :method_add_arg
          helper_node = call_node.fetch(1)
          return nil unless %i[fcall vcall].include?(helper_node.fetch(0))

          token_text(helper_node.fetch(1))
        when :command
          token_text(call_node.fetch(1))
        else
          nil
        end
      end

      def evaluate_with_block(call_node, block_node)
        args_node = block_call_args_node(call_node, "with(...)")
        args, kwargs = extract_call_args(args_node)
        raise ArgumentError, "with does not accept keyword arguments in pyexpr" unless kwargs.empty?
        raise ArgumentError, "with expects a manager and optional default" unless (1..2).cover?(args.length)

        block = build_py_block(block_node)
        args.length == 1 ? PythonCall.pywith(args[0], &block) : PythonCall.pywith(args[0], args[1], &block)
      end

      def evaluate_comprehension_block(call_node, block_node, kind)
        args_node = block_call_args_node(call_node, "#{kind} comprehension")
        args, kwargs = extract_call_args(args_node)
        raise ArgumentError, "#{kind} comprehension does not accept keyword arguments in pyexpr" unless kwargs.empty?
        raise ArgumentError, "#{kind} comprehension expects exactly one iterable" unless args.length == 1

        block = build_py_block(block_node)
        return build_iterator_comprehension(args[0], block) if kind == :iter

        iterator = PythonCall.pyiter(args[0])
        values = []
        dict_values = {}
        begin
          loop do
            value = PythonCall.unsafe_pynext(iterator)
            break if PythonCall.pyisnull(value)
            yielded = PythonCall.py(value)

            result = block.call(yielded)
            next if comprehension_skip?(result)

            if kind == :dict
              key, mapped = normalize_dict_comprehension_entry(result)
              dict_values[key] = mapped
            else
              values << result
            end
          ensure
            PythonCall.pydel!(value) if defined?(value) && value.is_a?(PythonCall::Py) && !PythonCall.pyisnull(value)
          end
        end

        case kind
        when :list
          PythonCall.pylist(values)
        when :tuple
          PythonCall.pytuple(values)
        when :set
          PythonCall.pyset(values)
        when :dict
          PythonCall.pydict(dict_values)
        end
      ensure
        PythonCall.pydel!(iterator) if defined?(iterator) && iterator.is_a?(PythonCall::Py)
      end

      def build_iterator_comprehension(iterable, block)
        iterator = PythonCall.pyiter(iterable)
        enumerator =
          Enumerator.new do |out|
            begin
              loop do
                value = PythonCall.unsafe_pynext(iterator)
                break if PythonCall.pyisnull(value)

                begin
                  yielded = PythonCall.py(value)
                  result = block.call(yielded)
                  next if comprehension_skip?(result)

                  out << result
                ensure
                  PythonCall.pydel!(value)
                end
              end
            ensure
              PythonCall.pydel!(iterator)
            end
          end

        PythonCall.pyrb(enumerator)
      end

      def block_call_args_node(call_node, helper_name)
        case call_node.fetch(0)
        when :method_add_arg
          call_node.fetch(2)
        when :command
          call_node.fetch(2)
        else
          raise SyntaxError, "#{helper_name} block uses an unsupported call form"
        end
      end

      def comprehension_skip?(value)
        value.nil? || (PythonCall.ispy(value) && PythonCall.pyis(value, PythonCall.pybuiltins.None))
      end

      def normalize_dict_comprehension_entry(entry)
        case entry
        when PythonCall::Pair
          [entry.key, entry.value]
        when PythonCall::NamedTuple
          raise TypeError, "dict comprehension block must return a 2-item entry" unless entry.values.length == 2

          entry.values
        when Array
          raise TypeError, "dict comprehension block must return a 2-item entry" unless entry.length == 2

          entry
        else
          if PythonCall.ispy(entry)
            pair = PythonCall.pyconvert(PythonCall.pypairof(Object, Object), entry)
            return [pair.key, pair.value]
          end

          raise TypeError, "dict comprehension block must return a 2-item entry"
        end
      rescue TypeError
        raise TypeError, "dict comprehension block must return a 2-item entry"
      end

      def evaluate_host_splice_block(call_node, block_node)
        raise ArgumentError, "rb block form does not accept arguments" unless rb_block_args_empty?(call_node)

        block = build_host_block(block_node)
        block.call
      end

      def evaluate_pycompile_helper(args_node, helper_token)
        args, kwargs = extract_call_args(args_node)
        compile_kwargs = extract_compile_kwargs(kwargs, fixed_mode: nil)
        compile_args = build_compile_args(args, compile_kwargs, default_mode: "eval", helper_token: helper_token)

        maybe_cached_compile(build_positional_nodes(args_node).first, compile_args, helper_token, cache_kind: :pycompile, cached: compile_kwargs.fetch(:cached))
      end

      def evaluate_pyeval_helper(args_node, helper_token)
        positional_nodes = build_positional_nodes(args_node)
        args, kwargs = extract_call_args(args_node)
        compile_kwargs = extract_compile_kwargs(kwargs, fixed_mode: "eval")
        type, code, globals, locals = PythonCall.send(:resolve_pyeval_args, args)

        code_index = pyeval_code_index(args)
        code = maybe_compile_runtime_code(positional_nodes[code_index], code, compile_kwargs, helper_token, cache_kind: :pyeval)

        PythonCall.pyeval(type, code, globals, locals)
      end

      def evaluate_pyexec_helper(args_node, helper_token)
        positional_nodes = build_positional_nodes(args_node)
        args, kwargs = extract_call_args(args_node)
        compile_kwargs = extract_compile_kwargs(kwargs, fixed_mode: "exec")
        schema, code, globals, locals = PythonCall.send(:resolve_pyexec_args, args)

        code_index = pyexec_code_index(args)
        code = maybe_compile_runtime_code(positional_nodes[code_index], code, compile_kwargs, helper_token, cache_kind: :pyexec)

        PythonCall.pyexec(schema, code, globals, locals)
      end

      def maybe_compile_runtime_code(code_node, code, compile_kwargs, helper_token, cache_kind:)
        return code unless code.is_a?(String)

        compile_args = build_compile_args([code], compile_kwargs, default_mode: compile_kwargs.fetch(:mode), helper_token: helper_token)
        maybe_cached_compile(code_node, compile_args, helper_token, cache_kind: cache_kind, cached: compile_kwargs.fetch(:cached))
      end

      def extract_compile_kwargs(kwargs, fixed_mode:)
        compile_kwargs = {
          mode: fixed_mode,
          filename: nil,
          flags: nil,
          dont_inherit: nil,
          optimize: nil,
          cached: true
        }

        kwargs.each do |key, value|
          unless COMPILE_KEYWORDS.include?(key)
            raise ArgumentError, "unsupported helper keyword #{key.inspect}"
          end

          compile_kwargs[key] = normalize_compile_helper_value(key, value)
        end

        if fixed_mode.nil?
          compile_kwargs[:mode] ||= "eval"
        elsif !compile_kwargs[:mode].nil? && compile_kwargs[:mode] != fixed_mode
          raise ArgumentError, "helper mode must be #{fixed_mode.inspect}"
        end

        compile_kwargs[:mode] = fixed_mode || compile_kwargs[:mode]
        compile_kwargs[:cached] = !!compile_kwargs[:cached]
        compile_kwargs
      end

      def build_compile_args(args, compile_kwargs, default_mode:, helper_token:)
        raise ArgumentError, "pycompile requires source code" if args.empty?
        raise ArgumentError, "pycompile accepts at most six positional arguments" if args.length > 6

        code = args.fetch(0)
        filename = args.length >= 2 ? args[1] : compile_kwargs[:filename]
        mode = args.length >= 3 ? args[2] : compile_kwargs[:mode]
        flags = args.length >= 4 ? args[3] : compile_kwargs[:flags]
        dont_inherit = args.length >= 5 ? args[4] : compile_kwargs[:dont_inherit]
        optimize = args.length >= 6 ? args[5] : compile_kwargs[:optimize]

        filename = default_compile_filename(helper_token) if filename.nil?
        mode = default_mode if mode.nil?
        flags = 0 if flags.nil?
        dont_inherit = false if dont_inherit.nil?
        optimize = -1 if optimize.nil?

        [code, filename, mode, flags, dont_inherit, optimize]
      end

      def normalize_compile_helper_value(key, value)
        case key
        when :mode, :filename
          PythonCall.ispy(value) ? PythonCall.pyconvert(String, value) : value&.to_s
        when :flags, :optimize
          PythonCall.ispy(value) ? PythonCall.pyconvert(Integer, value) : value
        when :dont_inherit, :cached
          PythonCall.ispy(value) ? PythonCall.pytruth(value) : !!value
        else
          value
        end
      end

      def maybe_cached_compile(code_node, compile_args, helper_token, cache_kind:, cached:)
        unless cached && !helper_token.nil? && literal_string_node?(code_node)
          return PythonCall.pycompile(*compile_args)
        end

        cache_key = [
          cache_kind,
          default_compile_filename(helper_token),
          token_column(helper_token),
          literal_string_source(code_node),
          *compile_args.drop(1)
        ].freeze

        PyExpr.fetch_compile_cache(cache_key) do
          PythonCall.pycompile(*compile_args)
        end
      end

      def literal_string_node?(node)
        !node.nil? && node.fetch(0) == :string_literal
      end

      def literal_string_source(node)
        evaluate_string_literal(node)
      end

      def default_compile_filename(helper_token)
        return "<string>" if helper_token.nil? || @location.nil?

        path = @location.absolute_path || @location.path
        line = absolute_token_line(helper_token)
        "#{path}:#{line}"
      end

      def absolute_token_line(token)
        return @location.lineno if token.nil? || token.fetch(2).nil? || @location.nil?

        @location.lineno + token.fetch(2).first - 1
      end

      def token_column(token)
        return 0 if token.nil? || token.fetch(2).nil?

        token.fetch(2).last
      end

      def pyeval_code_index(args)
        args.length >= 2 && PythonCall.send(:conversion_target?, args[0]) ? 1 : 0
      end

      def pyexec_code_index(args)
        args.length >= 2 && PythonCall.send(:pyexec_output_schema?, args[0]) ? 1 : 0
      end

      def evaluate_host_splice(args_node)
        args, kwargs = extract_host_call_args(args_node)
        raise ArgumentError, "rb does not accept keyword arguments in pyexpr" unless kwargs.empty?
        raise ArgumentError, "rb expects exactly one expression" unless args.length == 1

        args.first
      end

      def evaluate_ruby_conversion_helper(args_node, name)
        args, kwargs = extract_call_args(args_node)
        raise ArgumentError, "#{name} does not accept keyword arguments in pyexpr" unless kwargs.empty?
        raise ArgumentError, "#{name} expects exactly one argument" unless args.length == 1

        yield(args.first)
      end

      def build_py_block(node)
        type = node.fetch(0)
        case type
        when :brace_block
          params_node = node.fetch(1)
          body_nodes = node.fetch(2, [])
          proc do |*values|
            with_py_local_scope(bind_py_block_params(params_node, values)) do
              evaluate_statements(body_nodes)
            end
          end
        when :do_block
          params_node = node.fetch(1)
          body_node = node.fetch(2)
          proc do |*values|
            with_py_local_scope(bind_py_block_params(params_node, values)) do
              evaluate_body_stmt(body_node)
            end
          end
        else
          raise SyntaxError, "unsupported pyexpr block node #{type.inspect}"
        end
      end

      def bind_py_block_params(block_var_node, values)
        return {} if block_var_node == false || block_var_node.nil?
        raise SyntaxError, "unsupported pyexpr block params" unless block_var_node.fetch(0) == :block_var
        raise SyntaxError, "pyexpr block locals are not supported" unless block_var_node.fetch(2) == false

        params_node = block_var_node.fetch(1)
        names = extract_py_block_param_names(params_node)
        raise ArgumentError, "pyexpr block expected #{names.length} argument(s), got #{values.length}" unless values.length == names.length

        names.zip(values).to_h
      end

      def extract_py_block_param_names(params_node)
        return [] if params_node == false || params_node.nil?
        raise SyntaxError, "unsupported pyexpr block params" unless params_node.fetch(0) == :params
        raise SyntaxError, "optional/rest/block params are not supported in pyexpr blocks" unless params_node.drop(2).all?(&:nil?)

        params_node.fetch(1, []).map { |token| token_text(token) }
      end

      def with_py_local_scope(bindings)
        @py_local_scopes << bindings.transform_keys(&:to_s)
        yield
      ensure
        @py_local_scopes.pop
      end

      def host_evaluate(node)
        raise SyntaxError, "unsupported empty pyexpr host node" if node.nil?

        type = node.fetch(0)
        case type
        when :@int
          Integer(node.fetch(1))
        when :@float
          Float(node.fetch(1))
        when :string_literal
          evaluate_host_string_literal(node)
        when :symbol_literal
          evaluate_symbol_literal(node)
        when :array
          evaluate_host_array_entries(node.fetch(1))
        when :hash
          evaluate_host_hash(node)
        when :vcall
          resolve_host_identifier(node.fetch(1))
        when :var_ref
          evaluate_host_var_ref(node.fetch(1))
        when :defined
          host_evaluate_defined(node.fetch(1))
        when :fcall
          resolve_host_identifier(node.fetch(1))
        when :const_path_ref
          resolve_host_const_path(node)
        when :top_const_ref
          Object.const_get(token_text(node.fetch(1)))
        when :call
          receiver = host_evaluate(node.fetch(1))
          return nil if safe_navigation_call?(node) && receiver.nil?

          receiver.public_send(token_text(node.fetch(3)))
        when :assign
          return nil if safe_navigation_field_target_nil?(node.fetch(1))

          value = host_evaluate(node.fetch(2))
          host_assign_target(node.fetch(1), value)
          value
        when :massign
          value = host_evaluate(node.fetch(2))
          host_assign_for_target(node.fetch(1), value)
          value
        when :opassign
          host_evaluate_opassign(node)
        when :method_add_arg
          callee = host_callable_from_node(node.fetch(1))
          args, kwargs, block = extract_host_call_parts(node.fetch(2))
          host_call_with_optional_block(callee, block, *args, **kwargs)
        when :method_add_block
          host_evaluate_method_add_block(node)
        when :aref
          receiver = host_evaluate(node.fetch(1))
          keys = expand_argument_values(unwrap_args_node(node.fetch(2)).fetch(1), evaluator: :host_evaluate, context: "rb")
          raise SyntaxError, "pyexpr host index requires at least one key" if keys.empty?

          keys.length == 1 ? receiver[keys.first] : receiver[*keys]
        when :command
          name = token_text(node.fetch(1))
          args, kwargs, block = extract_host_call_parts(node.fetch(2))
          host_call_with_optional_block(resolve_host_callable_identifier(node.fetch(1)), block, *args, **kwargs)
        when :command_call
          receiver = host_evaluate(node.fetch(1))
          args, kwargs, block = extract_host_call_parts(node.fetch(4))
          host_call_with_optional_block(receiver.method(token_text(node.fetch(3))), block, *args, **kwargs)
        when :binary
          evaluate_host_binary(node.fetch(1), node.fetch(2), node.fetch(3))
        when :unary
          evaluate_host_unary(node.fetch(1), node.fetch(2))
        when :paren
          host_evaluate_program(node.fetch(1))
        when :lambda
          build_host_lambda(node)
        when :begin
          host_evaluate_body_stmt(node.fetch(1))
        when :if
          host_evaluate_conditional(node.fetch(1), node.fetch(2), node.fetch(3))
        when :unless
          condition = host_evaluate(node.fetch(1))
          condition ? host_evaluate_else_clause(node.fetch(3)) : host_evaluate_statements(node.fetch(2, []))
        when :if_mod
          host_evaluate(node.fetch(1)) ? host_evaluate(node.fetch(2)) : nil
        when :unless_mod
          host_evaluate(node.fetch(1)) ? nil : host_evaluate(node.fetch(2))
        when :rescue_mod
          begin
            host_evaluate(node.fetch(1))
          rescue StandardError
            host_evaluate(node.fetch(2))
          end
        when :redo
          raise HostRedo
        when :next
          raise HostNext, host_flow_value(node.fetch(1))
        when :break
          raise HostBreak, host_flow_value(node.fetch(1))
        when :while
          host_evaluate_while(node.fetch(1), node.fetch(2))
        when :until
          host_evaluate_until(node.fetch(1), node.fetch(2))
        when :while_mod
          host_evaluate_while_mod(node.fetch(1), node.fetch(2))
        when :until_mod
          host_evaluate_until_mod(node.fetch(1), node.fetch(2))
        when :for
          host_evaluate_for(node.fetch(1), node.fetch(2), node.fetch(3))
        when :case
          host_evaluate_case(node)
        when :ifop
          host_evaluate(node.fetch(1)) ? host_evaluate(node.fetch(2)) : host_evaluate(node.fetch(3))
        when :dot2
          build_host_range(node.fetch(1), node.fetch(2), exclusive: false)
        when :dot3
          build_host_range(node.fetch(1), node.fetch(2), exclusive: true)
        else
          raise SyntaxError, "unsupported pyexpr host node #{type.inspect}"
        end
      end

      def host_evaluate_program(nodes)
        raise SyntaxError, "rb expects a single host expression" unless nodes.is_a?(Array) && nodes.length == 1

        host_evaluate(nodes.first)
      end

      def host_evaluate_statements(nodes)
        return nil if nodes.nil? || nodes.empty?

        result = nil
        nodes.each do |node|
          next if node.nil? || node.fetch(0) == :void_stmt

          result = host_evaluate(node)
        end
        result
      end

      def host_evaluate_body_stmt(node)
        raise SyntaxError, "unsupported rb begin body" unless node.fetch(0) == :bodystmt

        body_nodes = node.fetch(1, [])
        rescue_node = node.fetch(2)
        else_nodes = node.fetch(3)
        ensure_node = node.fetch(4)

        begin
          result = host_evaluate_statements(body_nodes)
          result = host_evaluate_statements(else_nodes) unless else_nodes.nil?
          result
        rescue HostNext, HostBreak, HostRedo
          raise
        rescue Exception => error
          raise error if rescue_node.nil?

          host_evaluate_rescue_clause(rescue_node, error)
        ensure
          host_evaluate_ensure_clause(ensure_node) unless ensure_node.nil?
        end
      end

      def host_evaluate_conditional(condition_node, then_nodes, else_node)
        if host_evaluate(condition_node)
          host_evaluate_statements(then_nodes)
        else
          host_evaluate_else_clause(else_node)
        end
      end

      def host_evaluate_else_clause(node)
        return nil if node.nil?

        type = node.fetch(0)
        case type
        when :else
          host_evaluate_statements(node.fetch(1, []))
        when :elsif
          host_evaluate_conditional(node.fetch(1), node.fetch(2), node.fetch(3))
        else
          raise SyntaxError, "unsupported rb else clause #{type.inspect}"
        end
      end

      def host_evaluate_case(node)
        subject_node = node.fetch(1)
        subject = subject_node.nil? ? nil : host_evaluate(subject_node)
        host_evaluate_when_clause(node.fetch(2), subject, has_subject: !subject_node.nil?)
      end

      def host_evaluate_rescue_clause(node, error)
        raise SyntaxError, "unsupported rb rescue clause" unless node.fetch(0) == :rescue

        rescue_classes = host_rescue_classes(node.fetch(1))
        if rescue_classes.any? { |klass| error.is_a?(klass) }
          bindings = host_rescue_bindings(node.fetch(2), error)
          return host_with_local_scope(bindings) { host_evaluate_statements(node.fetch(3, [])) }
        end

        next_clause = node.fetch(4)
        return host_evaluate_rescue_clause(next_clause, error) unless next_clause.nil?

        raise error
      end

      def host_rescue_classes(node)
        return [StandardError] if node.nil?

        host_rescue_class_nodes(node).map { |klass_node| host_evaluate(klass_node) }
      end

      def host_rescue_class_nodes(node)
        if node.is_a?(Array) && !node.empty? && node.fetch(0) == :mrhs_new_from_args
          nodes = Array(node.fetch(1, []))
          tail = node.fetch(2)
          nodes << tail unless tail.nil?
          return nodes
        end

        return node if node.is_a?(Array) && !node.empty? && node.first.is_a?(Array)

        [node]
      end

      def host_rescue_bindings(var_node, error)
        return {} if var_node.nil?
        raise SyntaxError, "unsupported rb rescue variable" unless var_node.fetch(0) == :var_field

        {token_text(var_node.fetch(1)) => error}
      end

      def host_evaluate_ensure_clause(node)
        raise SyntaxError, "unsupported rb ensure clause" unless node.fetch(0) == :ensure

        host_evaluate_statements(node.fetch(1, []))
      end

      def host_evaluate_while(condition_node, body_nodes)
        while host_evaluate(condition_node)
          loop do
            begin
              host_evaluate_statements(body_nodes)
              break
            rescue HostRedo
              next
            rescue HostNext
              break
            rescue HostBreak => error
              return error.value
            end
          end
        end
        nil
      end

      def host_evaluate_until(condition_node, body_nodes)
        until host_evaluate(condition_node)
          loop do
            begin
              host_evaluate_statements(body_nodes)
              break
            rescue HostRedo
              next
            rescue HostNext
              break
            rescue HostBreak => error
              return error.value
            end
          end
        end
        nil
      end

      def host_evaluate_while_mod(condition_node, statement_node)
        while host_evaluate(condition_node)
          begin
            host_evaluate(statement_node)
          rescue HostNext
            next
          rescue HostBreak => error
            return error.value
          end
        end
        nil
      end

      def host_evaluate_until_mod(condition_node, statement_node)
        until host_evaluate(condition_node)
          begin
            host_evaluate(statement_node)
          rescue HostNext
            next
          rescue HostBreak => error
            return error.value
          end
        end
        nil
      end

      def host_evaluate_for(target_node, iterable_node, body_nodes)
        iterable = host_evaluate(iterable_node)
        raise TypeError, "rb for-loop target is not iterable" unless iterable.respond_to?(:each)

        iterable.each do |value|
          host_assign_for_target(target_node, value)
          loop do
            begin
              host_evaluate_statements(body_nodes)
              break
            rescue HostRedo
              next
            rescue HostNext
              break
            rescue HostBreak => error
              return error.value
            end
          end
        end

        iterable
      end

      def host_evaluate_when_clause(node, subject, has_subject:)
        return nil if node.nil?

        type = node.fetch(0)
        case type
        when :when
          matches =
            node.fetch(1, []).any? do |condition_node|
              condition = host_evaluate(condition_node)
              has_subject ? condition === subject : !!condition
            end
          matches ? host_evaluate_statements(node.fetch(2, [])) : host_evaluate_when_clause(node.fetch(3), subject, has_subject: has_subject)
        when :else
          host_evaluate_statements(node.fetch(1, []))
        else
          raise SyntaxError, "unsupported rb when clause #{type.inspect}"
        end
      end

      def evaluate_host_hash(node)
        assoclist = node.fetch(1)
        return {} if assoclist.nil?

        assoclist.fetch(1, []).each_with_object({}) do |entry, hash|
          if entry.fetch(0) == :assoc_splat
            coerce_keyword_splat_hash(host_evaluate(entry.fetch(1)), evaluator: :host_evaluate).each do |key, value|
              hash[key] = value
            end
            next
          end

          key_node = entry.fetch(1)
          value_node = entry.fetch(2)
          key =
            if key_node.fetch(0) == :@label
              key_node.fetch(1).delete_suffix(":").to_sym
            else
              host_evaluate(key_node)
            end
          hash[key] = host_evaluate(value_node)
        end
      end

      def evaluate_host_string_literal(node)
        content = node.fetch(1)
        return "" if content.nil?
        raise SyntaxError, "unsupported string literal in rb" unless content.fetch(0) == :string_content

        content.drop(1).map { |part| evaluate_host_string_part(part) }.join
      end

      def evaluate_host_string_part(node)
        type = node.fetch(0)
        case type
        when :@tstring_content
          node.fetch(1)
        when :string_embexpr
          value = host_evaluate_program(node.fetch(1))
          value.to_s
        else
          raise SyntaxError, "unsupported rb string part #{type.inspect}"
        end
      end

      def evaluate_host_var_ref(token)
        token_type = token.fetch(0)
        case token_type
        when :@kw
          keyword = token.fetch(1)
          return nil if keyword == "nil"
          return true if keyword == "true"
          return false if keyword == "false"
          return TOPLEVEL_BINDING.receiver if keyword == "self"
          return @location.path if keyword == "__FILE__" && !@location.nil?
          return @location.lineno if keyword == "__LINE__" && !@location.nil?

          raise NameError, "unsupported rb keyword #{keyword}"
        when :@const, :@ident
          resolve_host_identifier(token)
        else
          raise SyntaxError, "unsupported rb variable reference #{token_type.inspect}"
        end
      end

      def resolve_host_identifier(token)
        name = token_text(token)
        @host_local_scopes.reverse_each do |scope|
          return scope.fetch(name) if scope.key?(name)
        end
        @py_local_scopes.reverse_each do |scope|
          return hostify_value_for_rb(scope.fetch(name)) if scope.key?(name)
        end
        return hostify_value_for_rb(@env.fetch(name)) if @env.key?(name)
        return Object.const_get(name) if token.fetch(0) == :@const && Object.const_defined?(name)

        top_level = TOPLEVEL_BINDING.receiver
        return top_level.method(name.to_sym) if token.fetch(0) == :@ident && top_level.respond_to?(name.to_sym, true)

        raise NameError, "unknown rb identifier #{name.inspect}"
      end

      def hostify_value_for_rb(value)
        return value unless PythonCall.ispy(value)

        PythonCall.pyconvert(Object, value)
      rescue StandardError
        value
      end

      def resolve_host_const_path(node)
        parent = host_evaluate(node.fetch(1))
        name = token_text(node.fetch(2))
        parent.const_get(name)
      end

      def host_evaluate_defined(node)
        type = node.fetch(0)
        case type
        when :vcall, :fcall
          host_defined_identifier(node.fetch(1))
        when :var_ref
          host_defined_from_token(node.fetch(1))
        when :top_const_ref
          resolve_host_const(node.fetch(1))
          "constant"
        when :const_path_ref
          resolve_host_const_path(node)
          "constant"
        when :call
          host_defined_call(node)
        when :method_add_arg
          host_defined_callable(node.fetch(1))
        when :command, :command_call
          host_defined_callable(node)
        else
          "expression"
        end
      rescue NameError, NoMethodError
        nil
      end

      def host_defined_identifier(token)
        name = token_text(token)
        return "local-variable" if host_identifier_bound?(name)
        return "constant" if token.fetch(0) == :@const && Object.const_defined?(name)

        top_level = TOPLEVEL_BINDING.receiver
        return "method" if token.fetch(0) == :@ident && top_level.respond_to?(name.to_sym, true)

        nil
      end

      def host_defined_from_token(token)
        token_type = token.fetch(0)
        case token_type
        when :@kw
          keyword = token.fetch(1)
          return "nil" if keyword == "nil"
          return "true" if keyword == "true"
          return "false" if keyword == "false"
          return "self" if keyword == "self"
          return "expression" if %w[__FILE__ __LINE__].include?(keyword)

          nil
        when :@ident, :@const
          host_defined_identifier(token)
        else
          nil
        end
      end

      def host_defined_call(node)
        receiver = host_evaluate(node.fetch(1))
        return nil if safe_navigation_call?(node) && receiver.nil?
        return "method" if receiver.respond_to?(token_text(node.fetch(3)), true)

        nil
      end

      def host_defined_callable(node)
        if node.fetch(0) == :command
          return host_defined_callable_identifier(node.fetch(1))
        end

        if node.fetch(0) == :command_call
          receiver = host_evaluate(node.fetch(1))
          return nil if receiver.nil?
          return "method" if receiver.respond_to?(token_text(node.fetch(3)), true)
        end

        if node.fetch(0) == :call
          return host_defined_call(node)
        end

        if %i[vcall fcall].include?(node.fetch(0))
          return host_defined_callable_identifier(node.fetch(1))
        end

        nil
      end

      def host_defined_callable_identifier(token)
        name = token_text(token)
        top_level = TOPLEVEL_BINDING.receiver
        return "method" if top_level.respond_to?(name.to_sym, true)

        host_defined_identifier(token)
      end

      def host_identifier_bound?(name)
        @host_local_scopes.reverse_each do |scope|
          return true if scope.key?(name)
        end
        @py_local_scopes.reverse_each do |scope|
          return true if scope.key?(name)
        end
        return true if @env.key?(name)

        backing_env_has_key?(name)
      end

      def resolve_host_const(token)
        Object.const_get(token_text(token))
      end

      def safe_navigation_call?(node)
        node.fetch(2).fetch(1) == "&."
      end

      def safe_navigation_field_target_nil?(target_node)
        return false unless target_node.fetch(0) == :field
        return false unless target_node.fetch(2).fetch(1) == "&."

        host_evaluate(target_node.fetch(1)).nil?
      end

      def host_assign_target(target_node, value)
        type = target_node.fetch(0)
        case type
        when :var_field
          host_assign_identifier(token_text(target_node.fetch(1)), value)
        when :field
          receiver = host_evaluate(target_node.fetch(1))
          return nil if target_node.fetch(2).fetch(1) == "&." && receiver.nil?

          receiver.public_send("#{token_text(target_node.fetch(3))}=", value)
        when :aref_field
          receiver = host_evaluate(target_node.fetch(1))
          keys = unwrap_args_node(target_node.fetch(2)).fetch(1, []).map { |entry| host_evaluate(entry) }
          raise SyntaxError, "rb assignment index requires at least one key" if keys.empty?

          if keys.length == 1
            receiver[keys.first] = value
          else
            receiver[*keys] = value
          end
        else
          raise SyntaxError, "unsupported rb assignment target #{type.inspect}"
        end
      end

      def host_assign_for_target(target_node, value)
        if target_node.is_a?(Array) && !target_node.empty? && target_node.first.is_a?(Array)
          values = host_destructure_values(value)
          target_node.each_with_index do |entry, index|
            host_assign_for_target(entry, index < values.length ? values[index] : nil)
          end
          return value
        end

        if target_node.is_a?(Array) && target_node.fetch(0) == :mlhs
          values = host_destructure_values(value)
          target_node.drop(1).each_with_index do |entry, index|
            host_assign_for_target(entry, index < values.length ? values[index] : nil)
          end
          return value
        end

        host_assign_target(target_node, value)
      end

      def host_assign_identifier(name, value)
        @host_local_scopes.reverse_each do |scope|
          if scope.key?(name)
            scope[name] = value
            return value
          end
        end

        if @env.key?(name) || backing_env_has_key?(name) || @host_local_scopes.empty?
          store_identifier(name, value, wrap: false)
        else
          @host_local_scopes.last[name] = value
          value
        end
      end

      def backing_env_has_key?(name)
        return false if @backing_env.nil?

        @backing_env.key?(name) || @backing_env.key?(name.to_sym)
      end

      def host_evaluate_opassign(node)
        target_node = node.fetch(1)
        op_token = node.fetch(2)
        rhs_node = node.fetch(3)
        operator = token_text(op_token)

        current = host_read_target(target_node)
        return nil if current.equal?(HOST_SAFE_NAV_NIL)

        value =
          case operator
          when "||="
            current || host_evaluate(rhs_node)
          when "&&="
            current && host_evaluate(rhs_node)
          else
            method_name = HOST_OPASSIGN_METHODS.fetch(operator) { raise SyntaxError, "unsupported rb opassign #{operator.inspect}" }
            current.public_send(method_name, host_evaluate(rhs_node))
          end

        host_assign_target(target_node, value)
        value
      end

      def host_read_target(target_node)
        type = target_node.fetch(0)
        case type
        when :var_field
          resolve_host_identifier(target_node.fetch(1))
        when :field
          receiver = host_evaluate(target_node.fetch(1))
          return HOST_SAFE_NAV_NIL if target_node.fetch(2).fetch(1) == "&." && receiver.nil?

          receiver.public_send(token_text(target_node.fetch(3)))
        when :aref_field
          receiver = host_evaluate(target_node.fetch(1))
          keys = unwrap_args_node(target_node.fetch(2)).fetch(1, []).map { |entry| host_evaluate(entry) }
          raise SyntaxError, "rb assignment index requires at least one key" if keys.empty?

          keys.length == 1 ? receiver[keys.first] : receiver[*keys]
        else
          raise SyntaxError, "unsupported rb assignment target #{type.inspect}"
        end
      end

      def host_call_value(callee, *args, **kwargs)
        unless callee.respond_to?(:call)
          raise TypeError, "rb target is not callable"
        end

        kwargs.empty? ? callee.call(*args) : callee.call(*args, **kwargs)
      end

      def host_callable_from_node(node)
        if %i[vcall fcall].include?(node.fetch(0))
          return resolve_host_callable_identifier(node.fetch(1))
        end

        if node.fetch(0) == :call
          receiver = host_evaluate(node.fetch(1))
          return HOST_SAFE_NAV_NIL if safe_navigation_call?(node) && receiver.nil?

          return receiver.method(token_text(node.fetch(3)))
        end

        host_evaluate(node)
      end

      def resolve_host_callable_identifier(token)
        name = token_text(token)
        top_level = TOPLEVEL_BINDING.receiver
        return top_level.method(name.to_sym) if top_level.respond_to?(name.to_sym, true)

        resolve_host_identifier(token)
      end

      def host_evaluate_method_add_block(node)
        call_node = node.fetch(1)
        callable_constructor = host_callable_constructor_name(call_node)
        return build_host_callable_from_block(node.fetch(2), lambda_style: callable_constructor == "lambda") unless callable_constructor.nil?

        block = build_host_block(node.fetch(2))

        if call_node.fetch(0) == :method_add_arg
          callee = host_callable_from_node(call_node.fetch(1))
          args, kwargs = extract_host_call_args(call_node.fetch(2))
          return host_call_with_block(callee, block, *args, **kwargs)
        end

        callee = host_callable_from_node(call_node)
        host_call_with_block(callee, block)
      end

      def host_callable_constructor_name(call_node)
        if call_node.fetch(0) == :method_add_arg
          return nil unless rb_block_args_empty?(call_node)

          return host_callable_constructor_callee_name(call_node.fetch(1))
        end

        host_callable_constructor_callee_name(call_node)
      end

      def host_callable_constructor_callee_name(callee_node)
        if %i[fcall vcall].include?(callee_node.fetch(0))
          name = token_text(callee_node.fetch(1))
          return name if %w[lambda proc].include?(name)
        end

        return "proc" if proc_new_constructor_call?(callee_node)

        nil
      end

      def proc_new_constructor_call?(callee_node)
        return false unless callee_node.fetch(0) == :call
        return false unless token_text(callee_node.fetch(3)) == "new"

        receiver = callee_node.fetch(1)
        case receiver.fetch(0)
        when :var_ref
          token = receiver.fetch(1)
          token.fetch(0) == :@const && token_text(token) == "Proc"
        when :top_const_ref
          token_text(receiver.fetch(1)) == "Proc"
        else
          false
        end
      end

      def host_call_with_block(callee, block, *args, **kwargs)
        return nil if callee.equal?(HOST_SAFE_NAV_NIL)

        kwargs.empty? ? callee.call(*args, &block) : callee.call(*args, **kwargs, &block)
      rescue HostBreak => error
        error.value
      end

      def host_call_with_optional_block(callee, block, *args, **kwargs)
        return host_call_value(callee, *args, **kwargs) if block.nil?

        host_call_with_block(callee, block, *args, **kwargs)
      end

      def build_host_lambda(node)
        raise SyntaxError, "unsupported rb lambda node" unless node.fetch(0) == :lambda

        params_node = node.fetch(1)
        params_node = params_node.fetch(1) if params_node.is_a?(Array) && params_node.fetch(0) == :paren
        body_node = node.fetch(2)

        build_host_callable(params_node, body_node, lambda_style: true)
      end

      def build_host_callable_from_block(node, lambda_style:)
        type = node.fetch(0)
        case type
        when :brace_block
          build_host_callable(node.fetch(1), node.fetch(2, []), lambda_style: lambda_style)
        when :do_block
          build_host_callable(node.fetch(1), node.fetch(2), lambda_style: lambda_style)
        else
          raise SyntaxError, "unsupported rb callable block node #{type.inspect}"
        end
      end

      def build_host_callable(params_node, body_node, lambda_style:)
        normalized_params = callable_params_node(params_node)
        binder =
          if lambda_style
            ->(values, kwargs, block) { bind_host_lambda_params(normalized_params, values, kwargs, block) }
          else
            ->(values, kwargs, block) { bind_host_params(normalized_params, values, kwargs, block: block) }
          end

        callable = lambda_style ? method(:host_lambda_flow_result) : method(:host_proc_flow_result)

        proc do |*values, **kwargs, &block_arg|
          loop do
            begin
              break host_with_local_scope(binder.call(values, kwargs, block_arg)) do
                evaluate_host_lambda_body(body_node)
              end
            rescue HostRedo
              next
            end
          end
        rescue HostNext, HostBreak => error
          callable.call(error)
        end
      end

      def callable_params_node(node)
        return nil if node == false || node.nil?
        return node unless node.is_a?(Array) && !node.empty? && node.fetch(0) == :block_var

        raise SyntaxError, "rb block locals are not supported" unless node.fetch(2) == false

        node.fetch(1)
      end

      def host_lambda_flow_result(error)
        error.value
      end

      def host_proc_flow_result(error)
        raise LocalJumpError, "break from proc-closure" if error.is_a?(HostBreak)

        error.value
      end

      def build_host_block(node)
        type = node.fetch(0)
        case type
        when :brace_block
          params_node = node.fetch(1)
          body_nodes = node.fetch(2, [])
          proc do |*values|
            loop do
              begin
                break host_with_local_scope(bind_host_block_params(params_node, values)) do
                  host_evaluate_statements(body_nodes)
                end
              rescue HostRedo
                next
              end
            end
          rescue HostNext => error
            error.value
          end
        when :do_block
          params_node = node.fetch(1)
          body_node = node.fetch(2)
          proc do |*values|
            loop do
              begin
                break host_with_local_scope(bind_host_block_params(params_node, values)) do
                  host_evaluate_body_stmt(body_node)
                end
              rescue HostRedo
                next
              end
            end
          rescue HostNext => error
            error.value
          end
        else
          raise SyntaxError, "unsupported rb block node #{type.inspect}"
        end
      end

      def host_flow_value(args_node)
        return nil if args_node.nil? || args_node == []
        raise SyntaxError, "unsupported rb flow-control args" unless args_node.fetch(0) == :args_add_block
        raise SyntaxError, "blocks are not supported in rb flow-control args" unless args_node.fetch(2) == false

        values = expand_argument_values(args_node.fetch(1), evaluator: :host_evaluate, context: "rb")
        return nil if values.empty?

        values.length == 1 ? values.first : values
      end

      def bind_host_block_params(block_var_node, values, kwargs = {})
        return implicit_host_block_params(values) if block_var_node == false || block_var_node.nil?
        raise SyntaxError, "unsupported rb block params" unless block_var_node.fetch(0) == :block_var
        raise SyntaxError, "rb block locals are not supported" unless block_var_node.fetch(2) == false

        params_node = block_var_node.fetch(1)
        bind_host_params(params_node, values, kwargs)
      end

      def implicit_host_block_params(values)
        (1..9).each_with_object({}) do |index, bindings|
          bindings["_#{index}"] = host_param_value_at(values, index - 1)
        end
      end

      def bind_host_lambda_params(params_node, values, kwargs = {}, block = nil)
        bind_host_params(params_node, values, kwargs, lambda_style: true, block: block)
      end

      def bind_host_params(params_node, values, kwargs = {}, lambda_style: false, block: nil)
        if params_node == false || params_node.nil?
          if lambda_style && (!values.empty? || !kwargs.empty?)
            raise ArgumentError, "wrong number of arguments (given #{values.length + (kwargs.empty? ? 0 : 1)}, expected 0)"
          end
          return {}
        end
        raise SyntaxError, "unsupported rb block params" unless params_node.fetch(0) == :params

        required = params_node.fetch(1, []) || []
        optional = params_node.fetch(2, []) || []
        rest = params_node.fetch(3)
        post = params_node.fetch(4, []) || []
        keywords = params_node.fetch(5, []) || []
        kwrest = params_node.fetch(6)
        blockarg = params_node.fetch(7)
        values = values.dup
        kwargs = kwargs.dup
        fixed_param_count = required.length + optional.length + post.length + (rest.nil? ? 0 : 1)
        values = host_destructure_values(values.first) if !lambda_style && values.length == 1 && fixed_param_count > 1
        validate_host_param_arity!(required, optional, rest, post, kwrest, values, kwargs) if lambda_style
        bindings = {}
        positional = bind_host_positional_params(required, optional, rest, post, values, bindings)
        bind_host_keyword_params(keywords, kwrest, kwargs, bindings)
        bind_host_blockarg_param(blockarg, block, bindings)

        bindings
      end

      def validate_host_param_arity!(required, optional, rest, post, kwrest, values, kwargs)
        minimum = required.length + post.length
        maximum = rest.nil? ? required.length + optional.length + post.length : nil
        given = values.length
        return if given >= minimum && (maximum.nil? || given <= maximum)

        expected =
          if maximum.nil?
            "#{minimum}+"
          elsif minimum == maximum
            minimum.to_s
          else
            "#{minimum}..#{maximum}"
          end
        raise ArgumentError, "wrong number of arguments (given #{given}, expected #{expected})"
      end

      def bind_host_positional_params(required, optional, rest, post, values, bindings)
        value_index = 0
        required.each do |param_node|
          bind_host_param_node(param_node, host_param_value_at(values, value_index), bindings)
          value_index += 1
        end

        remaining = value_index < values.length ? values[value_index..] : []
        remaining ||= []
        post_count = [post.length, remaining.length].min
        post_values = post_count.zero? ? [] : remaining.last(post_count)
        optional_values = remaining[0, remaining.length - post_count] || []

        optional.each_with_index do |entry, index|
          param_node, default_node = entry
          value =
            if index < optional_values.length
              optional_values[index]
            else
              evaluate_host_param_default(default_node, bindings)
            end
          bind_host_param_node(param_node, value, bindings)
        end

        rest_values = []
        if rest.nil?
          # Proc-style host blocks ignore extra positional args; lambdas are validated earlier.
        else
          rest_start = optional.length
          rest_values = optional_values[rest_start..] || []
          bind_host_rest_param(rest, rest_values, bindings)
        end

        post.each_with_index do |param_node, index|
          bind_host_param_node(param_node, host_param_value_at(post_values, index), bindings)
        end
      end

      def bind_host_keyword_params(keyword_nodes, kwrest_node, kwargs, bindings)
        keyword_nodes.each do |entry|
          token, default_node = entry
          name = token_text(token).delete_suffix(":")
          key = name.to_sym
          value =
            if kwargs.key?(key)
              kwargs.delete(key)
            elsif default_node == false
              raise ArgumentError, "missing keyword: :#{name}"
            else
              evaluate_host_param_default(default_node, bindings)
            end
          bindings[name] = value
        end

        if kwrest_node.nil?
          raise ArgumentError, unknown_host_keyword_message(kwargs.keys) unless kwargs.empty?
          return
        end

        bind_host_kwrest_param(kwrest_node, kwargs, bindings)
      end

      def evaluate_host_param_default(node, bindings)
        host_with_local_scope(bindings.dup) { host_evaluate(node) }
      end

      def unknown_host_keyword_message(keys)
        formatted = keys.map { |key| ":#{key}" }.join(", ")
        "unknown keyword#{keys.length == 1 ? '' : 's'}: #{formatted}"
      end

      def bind_host_param_node(param_node, value, bindings)
        type = param_node.fetch(0)
        case type
        when :@ident
          bindings[token_text(param_node)] = value
        when :mlhs
          assign_host_multiple(param_node.drop(1), value, bindings)
        else
          raise SyntaxError, "unsupported rb block param #{type.inspect}"
        end
      end

      def bind_host_rest_param(rest_node, values, bindings)
        raise SyntaxError, "unsupported rb rest param" unless rest_node.fetch(0) == :rest_param

        token = rest_node.fetch(1)
        return if token.nil?

        bindings[token_text(token)] = values
      end

      def bind_host_kwrest_param(kwrest_node, values, bindings)
        raise SyntaxError, "unsupported rb keyword rest param" unless kwrest_node.fetch(0) == :kwrest_param

        token = kwrest_node.fetch(1)
        return if token.nil?

        bindings[token_text(token)] = values
      end

      def bind_host_blockarg_param(blockarg_node, value, bindings)
        return if blockarg_node.nil?
        raise SyntaxError, "unsupported rb block capture param" unless blockarg_node.fetch(0) == :blockarg

        token = blockarg_node.fetch(1)
        return if token.nil?

        bindings[token_text(token)] = value
      end

      def assign_host_multiple(param_nodes, value, bindings)
        values = host_destructure_values(value)
        param_nodes.each_with_index do |param_node, index|
          bind_host_param_node(param_node, values[index], bindings)
        end
      end

      def host_destructure_values(value)
        return value if value.is_a?(Array)
        return [] if value.nil?

        if value.respond_to?(:to_ary)
          ary = value.to_ary
          return ary unless ary.nil?
        end

        [value]
      end

      def host_param_value_at(values, index)
        index < values.length ? values[index] : nil
      end

      def host_with_local_scope(bindings)
        @host_local_scopes << bindings.transform_keys(&:to_s)
        yield
      ensure
        @host_local_scopes.pop
      end

      def evaluate_host_lambda_body(body_node)
        return nil if body_node.nil?
        return host_evaluate_body_stmt(body_node) if body_node.is_a?(Array) && !body_node.empty? && body_node.fetch(0) == :bodystmt
        return host_evaluate_statements(body_node) if body_node.is_a?(Array) && body_node.first.is_a?(Array)

        raise SyntaxError, "unsupported rb lambda body"
      end

      def evaluate_host_binary(lhs_node, op, rhs_node)
        if op == :"&&"
          lhs = host_evaluate(lhs_node)
          return lhs unless lhs

          return host_evaluate(rhs_node)
        end

        if op == :"||"
          lhs = host_evaluate(lhs_node)
          return lhs if lhs

          return host_evaluate(rhs_node)
        end

        if op == :and
          lhs = host_evaluate(lhs_node)
          return lhs unless lhs

          return host_evaluate(rhs_node)
        end

        if op == :or
          lhs = host_evaluate(lhs_node)
          return lhs if lhs

          return host_evaluate(rhs_node)
        end

        host_evaluate(lhs_node).public_send(op, host_evaluate(rhs_node))
      end

      def evaluate_host_unary(op, expr_node)
        value = host_evaluate(expr_node)
        case op
        when :not, :!
          !value
        else
          value.public_send(op)
        end
      end

      def build_host_range(start_node, stop_node, exclusive:)
        start_value = start_node.nil? ? nil : host_evaluate(start_node)
        stop_value = stop_node.nil? ? nil : host_evaluate(stop_node)
        exclusive ? (start_value...stop_value) : (start_value..stop_value)
      end

      def unwrap_args_node(args_node)
        type = args_node.fetch(0)
        if type == :arg_paren
          inner = args_node.fetch(1)
          return [:args_add_block, [], false] if inner.nil?

          return unwrap_args_node(inner)
        end

        raise SyntaxError, "unsupported call argument node #{type.inspect}" unless type == :args_add_block
        raise SyntaxError, "blocks are not supported in pyexpr calls" unless args_node.fetch(2) == false

        args_node
      end

      def unwrap_host_call_args_node(args_node)
        return [:args_add_block, [], false] if args_node.nil?

        type = args_node.fetch(0)
        if type == :arg_paren
          inner = args_node.fetch(1)
          return [:args_add_block, [], false] if inner.nil?

          return unwrap_host_call_args_node(inner)
        end

        raise SyntaxError, "unsupported rb call argument node #{type.inspect}" unless type == :args_add_block

        args_node
      end

      def normalize_module_name(value)
        value.to_s
      end

      def import_alias_pair?(value)
        value.is_a?(Array) && value.length == 2
      end

      def default_import_binding(module_name)
        module_name.split(".").first
      end

      def normalize_attr_name(value)
        value.to_s
      end

      def default_attr_binding(attr_name)
        attr_name.split(".").last
      end

      def resolve_nested_pyattr(receiver, attr_name)
        attr_name.to_s.split(".").reduce(receiver) { |value, name| PythonCall.pygetattr(value, name) }
      end

      def normalize_binding_name(value)
        case value
        when Symbol, String
          value.to_s
        else
          raise TypeError, "import alias must be a Symbol or String"
        end
      end

      def py_none
        @py_none ||= Core.pygetattr(PythonCall.pybuiltins, "None")
      end

      def rb_block_args_empty?(call_node)
        return false unless call_node.fetch(0) == :method_add_arg

        args_node = call_node.fetch(2)
        return true if args_node == []

        args_node.fetch(0) == :arg_paren && args_node.fetch(1).nil?
      end

      def build_host_block_pass(node)
        return nil if node == false || node.nil?

        value = host_evaluate(node)
        return value.to_proc if value.respond_to?(:to_proc)

        raise TypeError, "rb block pass target is not convertible to Proc"
      end
    end

    private

    def normalize_env(env, kwargs)
      raise TypeError, "pyexpr env must be a Hash" unless env.nil? || env.is_a?(Hash)

      base = env.nil? ? {} : env.dup
      base.merge!(kwargs) unless kwargs.empty?
      base
    end
  end
end
