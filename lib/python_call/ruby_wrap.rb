# frozen_string_literal: true

require "monitor"
require "set"

module PythonCall
  module RubyWrap
    extend self

    def init!
      return if @initialized

      PythonCall.init
      @lock ||= Monitor.new
      @values ||= {}
      @next_id ||= 0

      install_callbacks!
      install_python_helpers!
      @initialized = true
    end

    def pyisrb(obj)
      init!
      PythonCall.pyisinstance(obj, @base_type)
    end

    def pyrbisnull(obj)
      init!
      raise TypeError, "expected wrapped Ruby value" unless pyisrb(obj)

      id = PythonCall.pyconvert(Integer, Core.pygetattr(obj, "_rb_id"))
      missing_id?(id)
    end

    def pyrb(value)
      init!
      wrap_with_type(pyrbtype(value), value)
    end

    def pyrbraw(value)
      init!
      wrap_with_type(@raw_type, value)
    end

    def pyrbtype(value)
      init!
      return @binary_io_type if value.is_a?(IO)
      return @integer_type if value.is_a?(Integer)
      return @rational_type if value.is_a?(Rational)
      return @real_type if value.is_a?(Float)
      return @complex_type if value.is_a?(Complex)
      return @number_type if value.is_a?(Numeric)
      return @type_type if value.is_a?(PythonCall::Convert::TupleType)
      return @type_type if value.is_a?(PythonCall::Convert::NamedTupleType)
      return @type_type if value.is_a?(Class)
      return @module_type if value.is_a?(Module)
      return @vector_type if value.is_a?(Array)
      return @dict_type if value.is_a?(Hash)
      return @set_type if value.is_a?(Set)
      return @iterator_type if value.is_a?(Enumerator)

      @any_type
    end

    def pyrbvalue(obj)
      init!
      raise TypeError, "expected wrapped Ruby value" unless pyisrb(obj)

      id = PythonCall.pyconvert(Integer, Core.pygetattr(obj, "_rb_id"))
      fetch_public(id)
    end

    def pybinaryio(io)
      init!
      wrap_with_type(@binary_io_type, io)
    end

    def pytextio(io)
      init!
      wrap_with_type(@text_io_type, io)
    end

    def release(id)
      id = convert_id(id)
      @lock.synchronize do
        @values.delete(id)
      end
      nil
    end

    def repr_value(id)
      id = convert_id(id)
      "<rb #{fetch(id).inspect}>"
    end

    def str_value(id)
      id = convert_id(id)
      fetch(id).to_s
    end

    def bool_value(id)
      id = convert_id(id)
      !!fetch(id)
    end

    def name_value(id)
      value = fetch(convert_id(id))
      name =
        if value.is_a?(Method) || value.is_a?(UnboundMethod)
          value.name
        elsif value.respond_to?(:name)
          value.name
        end
      name = ruby_attr_name_to_python(name.to_s) unless name.nil?
      raise_builtin_error("AttributeError", "__name__") if name.nil? || name.empty?

      name
    rescue NameError, NoMethodError
      raise_builtin_error("AttributeError", "__name__")
    end

    def getattr_value(id, name)
      id = convert_id(id)
      name = convert_string(name)
      value = fetch(id)
      ruby_name = python_attr_name_to_ruby(name)
      if value.respond_to?(ruby_name)
        method = value.method(ruby_name.to_sym)
        return method.arity.zero? ? method.call : method
      end
      if ruby_name != name && value.respond_to?(name)
        method = value.method(name.to_sym)
        return method.arity.zero? ? method.call : method
      end
      if value.is_a?(Module) && value.const_defined?(name, false)
        return value.const_get(name, false)
      end

      raise_builtin_error("AttributeError", name)
    rescue NameError, NoMethodError
      raise_builtin_error("AttributeError", name)
    end

    def raw_getattr_value(id, name)
      wrap_raw_result(getattr_value(id, name))
    end

    def setattr_value(id, name, new_value)
      id = convert_id(id)
      name = convert_string(name)
      ruby_name = python_attr_name_to_ruby(name)
      value = fetch(id)
      new_value = convert_object(new_value)
      writer = "#{ruby_name}="
      original_writer = "#{name}="

      if value.respond_to?(writer)
        value.public_send(writer, new_value)
      elsif ruby_name != name && value.respond_to?(original_writer)
        value.public_send(original_writer, new_value)
      elsif value.is_a?(Module)
        value.const_set(name, new_value)
      else
        value.instance_variable_set("@#{name}", new_value)
      end

      nil
    end

    def dir_value(id)
      value_dir_names(fetch(convert_id(id)))
    end

    def len_value(id)
      value = fetch(convert_id(id))
      return value.length if value.respond_to?(:length)
      return value.size if value.respond_to?(:size)

      raise TypeError, "#{value.class} does not support length"
    end

    def contains_value(id, other)
      value = fetch(convert_id(id))
      other = convert_object(other)
      return value.include?(other) if value.respond_to?(:include?)
      return value.key?(other) if value.respond_to?(:key?)
      return value.member?(other) if value.respond_to?(:member?)

      raise TypeError, "#{value.class} does not support containment checks"
    end

    def iter_value(id)
      value = fetch(convert_id(id))
      enumerator =
        if value.is_a?(Enumerator)
          value
        elsif value.is_a?(Hash)
          value.each_pair
        elsif value.respond_to?(:each)
          value.each
        else
          raise TypeError, "#{value.class} does not support iteration"
        end

      wrap_with_type(@iterator_type, enumerator)
    end

    def reverse_value(id)
      value = fetch(convert_id(id))
      enumerator =
        if value.respond_to?(:reverse_each)
          value.reverse_each
        elsif value.respond_to?(:reverse)
          reversed = value.reverse
          if reversed.is_a?(Enumerator)
            reversed
          elsif reversed.respond_to?(:each)
            reversed.each
          else
            raise TypeError, "#{value.class} does not support reverse iteration"
          end
        else
          raise TypeError, "#{value.class} does not support reverse iteration"
        end

      wrap_with_type(@iterator_type, enumerator)
    end

    def next_value(id)
      fetch(convert_id(id)).next
    rescue StopIteration
      raise_builtin_error("StopIteration")
    end

    def call_value(id, args = [], kwargs = {})
      id = convert_id(id)
      value = fetch(id)
      args = convert_array(args)
      kwargs = convert_kwargs(kwargs)
      return value.call(*args) if kwargs.empty?

      value.call(*args, **kwargs)
    end

    def raw_call_value(id, args = [], kwargs = {})
      wrap_raw_result(call_value(id, args, kwargs))
    end

    def call_nogil_value(id, args = [], kwargs = {})
      id = convert_id(id)
      value = fetch(id)
      args = convert_array(args)
      kwargs = convert_kwargs(kwargs)
      result =
        PythonCall::GIL.without_gil do
          if kwargs.empty?
            value.call(*args)
          else
            value.call(*args, **kwargs)
          end
        end
      result.is_a?(Core::Py) ? result : wrap_with_type(pyrbtype(result), result)
    end

    def raw_call_nogil_value(id, args = [], kwargs = {})
      id = convert_id(id)
      value = fetch(id)
      args = convert_array(args)
      kwargs = convert_kwargs(kwargs)
      result =
        PythonCall::GIL.without_gil do
          if kwargs.empty?
            value.call(*args)
          else
            value.call(*args, **kwargs)
          end
        end
      wrap_raw_result(result)
    end

    def getitem_value(id, key)
      value = fetch(convert_id(id))
      if tuple_key?(key)
        return value[*tuple_key_components(key).map { |item| convert_object(item) }]
      end

      value[convert_object(key)]
    end

    def raw_getitem_value(id, key)
      value = fetch(convert_id(id))
      result =
        if tuple_key?(key)
          value[*tuple_key_components(key).map { |item| convert_object(item) }]
        else
          value[convert_object(key)]
        end
      wrap_raw_result(result)
    end

    def setitem_value(id, key, value)
      target = fetch(convert_id(id))
      value = convert_object(value)
      if tuple_key?(key)
        target[*tuple_key_components(key).map { |item| convert_object(item) }] = value
      else
        target[convert_object(key)] = value
      end
      nil
    end

    def raw_setitem_value(id, key, value)
      target = fetch(convert_id(id))
      value = convert_object(value)
      if tuple_key?(key)
        components = tuple_key_components(key).map { |item| convert_object(item) }
        target[*components] = value
      else
        target[convert_object(key)] = value
      end
      nil
    end

    def delitem_value(id, key)
      value = fetch(convert_id(id))
      if tuple_key?(key)
        components = tuple_key_components(key).map { |item| convert_object(item) }
        if value.respond_to?(:delete)
          value.delete(*components)
          return nil
        end

        raise TypeError, "#{value.class} does not support item deletion"
      end

      key = convert_object(key)
      if value.respond_to?(:delete_at) && key.is_a?(Integer)
        value.delete_at(key)
      elsif value.respond_to?(:delete)
        value.delete(key)
      else
        raise TypeError, "#{value.class} does not support item deletion"
      end
      nil
    end

    def raw_delitem_value(id, key)
      value = fetch(convert_id(id))
      if tuple_key?(key)
        components = tuple_key_components(key).map { |item| convert_object(item) }
        if value.respond_to?(:delete)
          value.delete(*components)
          return nil
        end

        raise TypeError, "#{value.class} does not support item deletion"
      end

      delitem_value(id, key)
    end

    def raw_any_value(id)
      wrap_with_type(@any_type, fetch(convert_id(id)))
    end

    def any_pos_value(id)
      apply_any_unary_op(id, :+@)
    end

    def any_neg_value(id)
      apply_any_unary_op(id, :-@)
    end

    def any_abs_value(id)
      apply_any_unary_op(id, :abs)
    end

    def any_invert_value(id)
      apply_any_unary_op(id, :~)
    end

    def any_add_value(id, other)
      apply_any_binary_op(id, other, :+)
    end

    def any_sub_value(id, other)
      apply_any_binary_op(id, other, :-)
    end

    def any_mul_value(id, other)
      apply_any_binary_op(id, other, :*)
    end

    def any_truediv_value(id, other)
      apply_any_binary_op(id, other, :/)
    end

    def any_floordiv_value(id, other)
      apply_any_binary_op(id, other, :div)
    end

    def any_mod_value(id, other)
      apply_any_binary_op(id, other, :%)
    end

    def any_pow_value(id, other, modulo = nil)
      lhs = fetch(convert_id(id))
      rhs = coerce_wrapped_operand(other)
      return not_implemented if rhs.equal?(UNWRAPPED_OPERAND)

      modulo = nil if modulo.is_a?(Core::Py) && PythonCall.pyis(modulo, PythonCall.pybuiltins.None)
      if modulo.nil?
        lhs.public_send(:**, rhs)
      else
        mod = coerce_wrapped_operand(modulo)
        return not_implemented if mod.equal?(UNWRAPPED_OPERAND)

        if lhs.respond_to?(:pow)
          lhs.pow(rhs, mod)
        elsif lhs.is_a?(Integer) && rhs.is_a?(Integer) && mod.is_a?(Integer)
          lhs.respond_to?(:pow) ? lhs.pow(rhs, mod) : (lhs**rhs) % mod
        else
          not_implemented
        end
      end
    rescue StandardError
      not_implemented
    end

    def any_lshift_value(id, other)
      apply_any_binary_op(id, other, :<<)
    end

    def any_rshift_value(id, other)
      apply_any_binary_op(id, other, :>>)
    end

    def any_and_value(id, other)
      apply_any_binary_op(id, other, :&)
    end

    def any_xor_value(id, other)
      apply_any_binary_op(id, other, :^)
    end

    def any_or_value(id, other)
      apply_any_binary_op(id, other, :|)
    end

    def any_radd_value(id, other)
      apply_any_reverse_binary_op(id, other, :+)
    end

    def any_rsub_value(id, other)
      apply_any_reverse_binary_op(id, other, :-)
    end

    def any_rmul_value(id, other)
      apply_any_reverse_binary_op(id, other, :*)
    end

    def any_rtruediv_value(id, other)
      apply_any_reverse_binary_op(id, other, :/)
    end

    def any_rfloordiv_value(id, other)
      apply_any_reverse_binary_op(id, other, :div)
    end

    def any_rmod_value(id, other)
      apply_any_reverse_binary_op(id, other, :%)
    end

    def any_rpow_value(id, other, modulo = nil)
      rhs = fetch(convert_id(id))
      lhs = coerce_wrapped_operand(other)
      return not_implemented if lhs.equal?(UNWRAPPED_OPERAND)

      modulo = nil if modulo.is_a?(Core::Py) && PythonCall.pyis(modulo, PythonCall.pybuiltins.None)
      if modulo.nil?
        lhs.public_send(:**, rhs)
      else
        mod = coerce_wrapped_operand(modulo)
        return not_implemented if mod.equal?(UNWRAPPED_OPERAND)

        if lhs.respond_to?(:pow)
          lhs.pow(rhs, mod)
        elsif lhs.is_a?(Integer) && rhs.is_a?(Integer) && mod.is_a?(Integer)
          lhs.respond_to?(:pow) ? lhs.pow(rhs, mod) : (lhs**rhs) % mod
        else
          not_implemented
        end
      end
    rescue StandardError
      not_implemented
    end

    def any_rlshift_value(id, other)
      apply_any_reverse_binary_op(id, other, :<<)
    end

    def any_rrshift_value(id, other)
      apply_any_reverse_binary_op(id, other, :>>)
    end

    def any_rand_value(id, other)
      apply_any_reverse_binary_op(id, other, :&)
    end

    def any_rxor_value(id, other)
      apply_any_reverse_binary_op(id, other, :^)
    end

    def any_ror_value(id, other)
      apply_any_reverse_binary_op(id, other, :|)
    end

    def any_eq_value(id, other)
      apply_any_compare_op(id, other, :==)
    end

    def any_ne_value(id, other)
      apply_any_compare_op(id, other, :!=)
    end

    def any_le_value(id, other)
      apply_any_compare_op(id, other, :<=)
    end

    def any_lt_value(id, other)
      apply_any_compare_op(id, other, :<)
    end

    def any_ge_value(id, other)
      apply_any_compare_op(id, other, :>=)
    end

    def any_gt_value(id, other)
      apply_any_compare_op(id, other, :>)
    end

    def any_hash_value(id)
      fetch(convert_id(id)).hash
    end

    def raw_value(id)
      wrap_with_type(@raw_type, fetch(convert_id(id)))
    end

    def display_value(id, mime = nil)
      value = fetch(convert_id(id))
      rendered = render_mime_payload(value, convert_optional_string(mime))
      $stdout.write(rendered)
      $stdout.write("\n") unless rendered.end_with?("\n")
      nil
    end

    def help_value(id, mime = nil)
      value = fetch(convert_id(id))
      rendered = render_help_payload(value, convert_optional_string(mime))
      $stdout.write(rendered)
      $stdout.write("\n") unless rendered.end_with?("\n")
      nil
    end

    def mimebundle_value(id, include = nil, exclude = nil)
      value = fetch(convert_id(id))
      include = convert_mime_filter(include)
      exclude = convert_mime_filter(exclude) || Set.new

      mime_representations(value).each_with_object({}) do |(mime, payload), out|
        next if !include.nil? && !include.include?(mime)
        next if exclude.include?(mime)

        out[mime] = payload
      end
    end

    def type_numpy_dtype_value(id)
      type = fetch(convert_id(id))
      spec = numpy_dtype_spec_for_type(type)
      raise_builtin_error("AttributeError", "__numpy_dtype__") if spec.nil?

      numpy = Core.pyimport("numpy")
      Core.pycall(Core.pygetattr(numpy, "dtype"), spec)
    end

    def type_getitem_value(id, key)
      type = fetch(convert_id(id))
      raise_builtin_error("TypeError", "not supported") unless type.respond_to?(:[])

      if tuple_key?(key)
        type[*tuple_key_components(key).map { |item| convert_object(item) }]
      else
        type[convert_object(key)]
      end
    rescue PythonCall::PyException
      raise
    rescue StandardError
      raise_builtin_error("TypeError", "not supported")
    end

    def raw_bool_value(id)
      value = fetch(convert_id(id))
      return value if value == true || value == false

      raise TypeError, "Only Ruby booleans can be tested for truthiness through pyrbraw"
    end

    def number_bool_value(id)
      !fetch(convert_id(id)).zero?
    end

    def number_pos_value(id)
      apply_number_unary_op(id, :+@)
    end

    def number_neg_value(id)
      apply_number_unary_op(id, :-@)
    end

    def number_abs_value(id)
      apply_number_unary_op(id, :abs)
    end

    def number_invert_value(id)
      apply_number_unary_op(id, :~)
    end

    def number_add_value(id, other)
      apply_number_binary_op(id, other, :+)
    end

    def number_sub_value(id, other)
      apply_number_binary_op(id, other, :-)
    end

    def number_mul_value(id, other)
      apply_number_binary_op(id, other, :*)
    end

    def number_truediv_value(id, other)
      apply_number_binary_op(id, other, :/)
    end

    def number_floordiv_value(id, other)
      apply_number_binary_op(id, other, :div)
    end

    def number_mod_value(id, other)
      apply_number_binary_op(id, other, :%)
    end

    def number_pow_value(id, other, modulo = nil)
      lhs = fetch(convert_id(id))
      rhs = coerce_numeric_operand(other)
      return not_implemented unless rhs

      modulo = nil if modulo.is_a?(Core::Py) && PythonCall.pyis(modulo, PythonCall.pybuiltins.None)
      if modulo.nil?
        lhs**rhs
      else
        mod = coerce_numeric_operand(modulo)
        return not_implemented unless mod

        if lhs.is_a?(Integer) && rhs.is_a?(Integer) && mod.is_a?(Integer)
          lhs.respond_to?(:pow) ? lhs.pow(rhs, mod) : (lhs**rhs) % mod
        else
          not_implemented
        end
      end
    rescue StandardError
      not_implemented
    end

    def number_lshift_value(id, other)
      apply_number_binary_op(id, other, :<<)
    end

    def number_rshift_value(id, other)
      apply_number_binary_op(id, other, :>>)
    end

    def number_and_value(id, other)
      apply_number_binary_op(id, other, :&)
    end

    def number_xor_value(id, other)
      apply_number_binary_op(id, other, :^)
    end

    def number_or_value(id, other)
      apply_number_binary_op(id, other, :|)
    end

    def number_radd_value(id, other)
      apply_number_reverse_binary_op(id, other, :+)
    end

    def number_rsub_value(id, other)
      apply_number_reverse_binary_op(id, other, :-)
    end

    def number_rmul_value(id, other)
      apply_number_reverse_binary_op(id, other, :*)
    end

    def number_rtruediv_value(id, other)
      apply_number_reverse_binary_op(id, other, :/)
    end

    def number_rfloordiv_value(id, other)
      apply_number_reverse_binary_op(id, other, :div)
    end

    def number_rmod_value(id, other)
      apply_number_reverse_binary_op(id, other, :%)
    end

    def number_rpow_value(id, other, modulo = nil)
      rhs = fetch(convert_id(id))
      lhs = coerce_numeric_operand(other)
      return not_implemented unless lhs

      modulo = nil if modulo.is_a?(Core::Py) && PythonCall.pyis(modulo, PythonCall.pybuiltins.None)
      if modulo.nil?
        lhs**rhs
      else
        mod = coerce_numeric_operand(modulo)
        return not_implemented unless mod

        if lhs.is_a?(Integer) && rhs.is_a?(Integer) && mod.is_a?(Integer)
          lhs.respond_to?(:pow) ? lhs.pow(rhs, mod) : (lhs**rhs) % mod
        else
          not_implemented
        end
      end
    rescue StandardError
      not_implemented
    end

    def number_rlshift_value(id, other)
      apply_number_reverse_binary_op(id, other, :<<)
    end

    def number_rrshift_value(id, other)
      apply_number_reverse_binary_op(id, other, :>>)
    end

    def number_rand_value(id, other)
      apply_number_reverse_binary_op(id, other, :&)
    end

    def number_rxor_value(id, other)
      apply_number_reverse_binary_op(id, other, :^)
    end

    def number_ror_value(id, other)
      apply_number_reverse_binary_op(id, other, :|)
    end

    def number_eq_value(id, other)
      apply_number_compare_op(id, other, :==)
    end

    def number_ne_value(id, other)
      apply_number_compare_op(id, other, :!=)
    end

    def number_le_value(id, other)
      apply_number_compare_op(id, other, :<=)
    end

    def number_lt_value(id, other)
      apply_number_compare_op(id, other, :<)
    end

    def number_ge_value(id, other)
      apply_number_compare_op(id, other, :>=)
    end

    def number_gt_value(id, other)
      apply_number_compare_op(id, other, :>)
    end

    def complex_builtin_value(id)
      value = fetch(convert_id(id))
      PythonCall.pycomplex(value.real, value.imag)
    end

    def number_real_value(id)
      value = fetch(convert_id(id))
      value.respond_to?(:real) ? value.real : value
    end

    def number_imag_value(id)
      value = fetch(convert_id(id))
      value.respond_to?(:imag) ? value.imag : 0
    end

    def number_conjugate_value(id)
      value = fetch(convert_id(id))
      value.respond_to?(:conj) ? value.conj : value
    end

    def real_float_value(id)
      PythonCall.pyfloat(fetch(convert_id(id)))
    end

    def real_trunc_value(id)
      PythonCall.pyint(fetch(convert_id(id)).truncate)
    end

    def real_floor_value(id)
      PythonCall.pyint(fetch(convert_id(id)).floor)
    end

    def real_ceil_value(id)
      PythonCall.pyint(fetch(convert_id(id)).ceil)
    end

    def real_round_value(id, ndigits = nil)
      value = fetch(convert_id(id))
      ndigits = convert_optional_integer(ndigits)
      rounded = ndigits.nil? ? value.round : value.round(ndigits)
      rounded.is_a?(Integer) ? PythonCall.pyint(rounded) : rounded
    end

    def integer_int_value(id)
      PythonCall.pyint(fetch(convert_id(id)))
    end

    def number_numerator_value(id)
      value = fetch(convert_id(id))
      value.respond_to?(:numerator) ? value.numerator : value
    end

    def number_denominator_value(id)
      value = fetch(convert_id(id))
      value.respond_to?(:denominator) ? value.denominator : 1
    end

    def vector_getitem_value(id, key)
      vector = fetch(convert_id(id))
      return nested_array_getitem(vector, tuple_key_components(key)) if tuple_key?(key)
      return vector[normalize_vector_index(vector.length, key)] unless slice_key?(key)

      indices = slice_indices(key, vector.length)
      indices.map { |index| vector[index] }
    end

    def vector_setitem_value(id, key, value)
      vector = fetch(convert_id(id))
      value = convert_object(value)
      if tuple_key?(key)
        nested_array_setitem(vector, tuple_key_components(key), value)
      elsif slice_key?(key)
        positions = slice_indices(key, vector.length)
        replacement = value.is_a?(Array) ? deep_array_copy(value) : convert_array(value)
        step = slice_step(key, vector.length)
        if step == 1
          vector[positions.first || vector.length, positions.length] = replacement
        else
          if replacement.length != positions.length
            raise_builtin_error("ValueError", "attempt to assign sequence of size #{replacement.length} to extended slice of size #{positions.length}")
          end
          positions.zip(replacement) { |index, item| vector[index] = item }
        end
      else
        vector[normalize_vector_index(vector.length, key)] = value
      end
      nil
    end

    def vector_delitem_value(id, key)
      vector = fetch(convert_id(id))
      if tuple_key?(key)
        components = tuple_key_components(key)
        raise_builtin_error("TypeError", "can only delete from 1D arrays") unless components.length == 1

        key = components.first
      end
      if slice_key?(key)
        positions = slice_indices(key, vector.length)
        positions.reverse_each { |index| vector.delete_at(index) }
      else
        vector.delete_at(normalize_vector_index(vector.length, key))
      end
      nil
    end

    def vector_resize_value(id, size)
      vector = fetch(convert_id(id))
      size = convert_integer(size)
      raise_builtin_error("ValueError", "size must be non-negative") if size.negative?

      if size < vector.length
        vector.slice!(size, vector.length - size)
      elsif size > vector.length
        vector.fill(nil, vector.length...size)
      end
      nil
    end

    def vector_sort_value(id, reverse = false, key = nil)
      vector = fetch(convert_id(id))
      reverse = convert_bool(reverse)
      key = convert_object(key)
      key = nil if key.is_a?(Core::Py) && PythonCall.pyis(key, PythonCall.pybuiltins.None)

      if key.nil?
        vector.sort!
      else
        vector.sort_by! do |item|
          sort_key = key.respond_to?(:call) ? key.call(item) : key[item]
          sort_key.is_a?(Core::Py) ? PythonCall.pyconvert(Object, sort_key) : sort_key
        end
      end
      vector.reverse! if reverse
      nil
    end

    def vector_reverse_value(id)
      fetch(convert_id(id)).reverse!
      nil
    end

    def vector_clear_value(id)
      fetch(convert_id(id)).clear
      nil
    end

    def vector_reversed_value(id)
      wrap_with_type(@iterator_type, fetch(convert_id(id)).reverse_each)
    end

    def vector_insert_value(id, index, value)
      vector = fetch(convert_id(id))
      index = normalize_vector_insert_index(vector.length, index)
      vector.insert(index, convert_object(value))
      nil
    end

    def vector_append_value(id, value)
      fetch(convert_id(id)) << convert_object(value)
      nil
    end

    def vector_extend_value(id, values)
      vector = fetch(convert_id(id))
      convert_array(values).each { |item| vector << item }
      nil
    end

    def vector_pop_value(id, index = -1)
      vector = fetch(convert_id(id))
      raise_builtin_error("IndexError", "pop from empty array") if vector.empty?

      index = normalize_vector_index(vector.length, index)
      vector.delete_at(index)
    end

    def vector_remove_value(id, value)
      vector = fetch(convert_id(id))
      value = convert_object(value)
      index = vector.index(value)
      raise_builtin_error("ValueError", "value not in array") if index.nil?

      vector.delete_at(index)
      nil
    end

    def vector_index_value(id, value)
      vector = fetch(convert_id(id))
      value = convert_object(value)
      index = vector.index(value)
      raise_builtin_error("ValueError", "value not in array") if index.nil?

      index
    end

    def vector_count_value(id, value)
      fetch(convert_id(id)).count(convert_object(value))
    end

    def vector_shape_value(id)
      infer_array_shape(fetch(convert_id(id)))
    end

    def vector_copy_value(id)
      wrap_with_type(@vector_type, deep_array_copy(fetch(convert_id(id))))
    end

    def vector_reshape_value(id, shape)
      dims = normalize_reshape_shape(shape)
      raise_builtin_error("ValueError", "cannot reshape Ruby arrays to zero dimensions") if dims.empty?

      vector = fetch(convert_id(id))
      flat = flatten_array_values(vector)
      expected = shape_product(dims)
      unless flat.length == expected
        raise_builtin_error("ValueError", "cannot reshape array of size #{flat.length} into shape #{dims.inspect}")
      end

      wrap_with_type(@vector_type, build_reshaped_array(flat, dims))
    end

    def vector_nested_list_value(id)
      deep_array_copy(fetch(convert_id(id)))
    end

    def dict_iter_value(id)
      wrap_with_type(@iterator_type, fetch(convert_id(id)).each_key)
    end

    def dict_keys_value(id)
      fetch(convert_id(id)).keys
    end

    def dict_values_value(id)
      fetch(convert_id(id)).values
    end

    def dict_items_value(id)
      fetch(convert_id(id)).map { |key, value| PythonCall.pytuple(key, value) }
    end

    def dict_clear_value(id)
      fetch(convert_id(id)).clear
      nil
    end

    def dict_copy_value(id)
      fetch(convert_id(id)).dup
    end

    def dict_popitem_value(id)
      dict = fetch(convert_id(id))
      raise_builtin_error("KeyError") if dict.empty?

      key, value = dict.first
      dict.delete(key)
      PythonCall.pytuple(key, value)
    end

    def dict_update_value(id, other)
      dict = fetch(convert_id(id))
      each_mapping_pair(other) { |key, value| dict[key] = value }
      nil
    end

    def set_add_value(id, value)
      fetch(convert_id(id)).add(convert_object(value))
      nil
    end

    def set_discard_value(id, value)
      fetch(convert_id(id)).delete(convert_object(value))
      nil
    end

    def set_clear_value(id)
      fetch(convert_id(id)).clear
      nil
    end

    def set_pop_value(id)
      set = fetch(convert_id(id))
      raise_builtin_error("KeyError", "pop from an empty set") if set.empty?

      value = set.first
      set.delete(value)
      value
    end

    def set_remove_value(id, value)
      set = fetch(convert_id(id))
      value = convert_object(value)
      raise_builtin_error("KeyError", value) unless set.include?(value)

      set.delete(value)
      nil
    end

    def set_update_value(id, values)
      set = fetch(convert_id(id))
      convert_array(values).each { |item| set.add(item) }
      nil
    end

    def set_difference_update_value(id, values)
      set = fetch(convert_id(id))
      convert_array(values).each { |item| set.delete(item) }
      nil
    end

    def set_intersection_update_value(id, values)
      set = fetch(convert_id(id))
      keep = convert_array(values).to_set
      set.keep_if { |item| keep.include?(item) }
      nil
    end

    def set_symmetric_difference_update_value(id, values)
      set = fetch(convert_id(id))
      convert_array(values).each do |item|
        if set.include?(item)
          set.delete(item)
        else
          set.add(item)
        end
      end
      nil
    end

    def module_seval_value(id, expr)
      mod = fetch(convert_id(id))
      expr = convert_string(expr)
      mod.module_eval(expr, "(pythoncall-rb)", 1)
    end

    def io_readable(id)
      fetch(convert_id(id)).respond_to?(:read)
    end

    def io_writable(id)
      fetch(convert_id(id)).respond_to?(:write)
    end

    def io_seekable(id)
      fetch(convert_id(id))
      true
    end

    def io_fileno(id)
      fetch(convert_id(id)).fileno
    end

    def io_isatty(id)
      io = fetch(convert_id(id))
      return io.tty? if io.respond_to?(:tty?)
      return io.isatty if io.respond_to?(:isatty)

      false
    end

    def io_flush(id)
      io = fetch(convert_id(id))
      io.flush if io.respond_to?(:flush)
      nil
    end

    def io_close(id)
      io = fetch(convert_id(id))
      io.close if io.respond_to?(:close)
      nil
    end

    def io_closed(id)
      io = fetch(convert_id(id))
      io.respond_to?(:closed?) ? io.closed? : false
    end

    def io_tell(id)
      io = fetch(convert_id(id))
      return io.pos if io.respond_to?(:pos)
      return io.tell if io.respond_to?(:tell)

      raise IOError, "#{io.class} does not support tell/pos"
    end

    def io_seek(id, offset, whence = 0)
      id = convert_id(id)
      io = fetch(id)
      offset = convert_integer(offset)
      whence = convert_integer(whence)

      position =
        case whence
        when IO::SEEK_SET
          offset
        when IO::SEEK_CUR
          io_tell(id) + offset
        when IO::SEEK_END
          io.seek(0, IO::SEEK_END)
          io_tell(id) + offset
        else
          raise_builtin_error("ValueError", "Argument 'whence' must be 0, 1 or 2")
        end

      io.seek(position, IO::SEEK_SET)
      io_tell(id)
    end

    def io_truncate(id, size = nil)
      io = fetch(convert_id(id))
      size = convert_optional_integer(size)
      size = io_tell(id) if size.nil?
      raise IOError, "#{io.class} does not support truncate" unless io.respond_to?(:truncate)

      io.truncate(size)
      size
    end

    def io_read(id, size = -1, text = false)
      io = fetch(convert_id(id))
      size = convert_optional_integer(size)
      text = convert_bool(text)
      return io_read_text(io, size) if text

      data =
        if size.nil? || size < 0
          io.read
        else
          io.read(size)
        end
      PythonCall.pybytes((data || "".b).b.bytes)
    end

    def io_write(id, data, text = false)
      io = fetch(convert_id(id))
      text = convert_bool(text)
      payload, count = text ? normalize_text_write_payload(data) : normalize_binary_write_payload(data)

      io.write(payload)
      count
    end

    def io_readline(id, size = -1, text = false)
      io = fetch(convert_id(id))
      size = convert_optional_integer(size)
      text = convert_bool(text)
      size = -1 if size.nil?

      if text
        out = +""
        while size.negative? || out.length < size
          chunk = read_text_unit(io)
          break if chunk.nil? || chunk.empty?

          if chunk == "\r"
            next_chunk = read_text_unit(io)
            unread_text_unit(io, next_chunk) unless next_chunk.nil? || next_chunk == "\n"
            out << "\n"
            break
          end

          out << chunk
          break if chunk == "\n"
        end
        out
      else
        out = +"".b
        while size.negative? || out.bytesize < size
          byte = read_binary_unit(io)
          break if byte.nil?

          out << byte.chr(Encoding::BINARY)
          break if byte == 0x0A
        end
        PythonCall.pybytes(out.bytes)
      end
    end

    def io_readinto(id, buffer)
      view = python_memoryview(buffer)
      byte_view = nil
      begin
        contiguous = PythonCall.pyconvert(Object, Core.pygetattr(view, "c_contiguous"))
        raise_builtin_error("ValueError", "input buffer is not contiguous") unless contiguous

        readonly = PythonCall.pyconvert(Object, Core.pygetattr(view, "readonly"))
        raise_builtin_error("ValueError", "output buffer is read-only") if readonly

        byte_view = Core.pycall(Core.pygetattr(view, "cast"), "B")
        begin
          count = PythonCall.pyconvert(Integer, Core.pygetattr(byte_view, "nbytes"))
          data = io_read(id, count, false)
          bytes = PythonCall.pyconvert(String, data).b
          Core.pysetitem(byte_view, PythonCall.pyslice(0, bytes.bytesize), PythonCall.pybytes(bytes.bytes))
        ensure
          Core.pydel!(byte_view) if byte_view.is_a?(Core::Py) && !byte_view.null?
        end
      ensure
        Core.pydel!(view) unless view.null?
      end
      bytes.bytesize
    end

    private

    def normalize_kwargs(kwargs)
      kwargs.each_with_object({}) do |(key, value), out|
        out[key.is_a?(Symbol) ? key : key.to_s.to_sym] = value
      end
    end

    def convert_id(obj)
      convert_integer(obj)
    end

    def convert_integer(obj)
      obj.is_a?(Core::Py) ? PythonCall.pyconvert(Integer, obj) : Integer(obj)
    end

    def convert_string(obj)
      obj.is_a?(Core::Py) ? PythonCall.pyconvert(String, obj) : obj.to_s
    end

    def convert_bool(obj)
      obj.is_a?(Core::Py) ? PythonCall.pyconvert(Object, obj) : !!obj
    end

    def convert_optional_integer(obj)
      return nil if obj.nil?
      return nil if obj.is_a?(Core::Py) && PythonCall.pyis(obj, PythonCall.pybuiltins.None)

      convert_integer(obj)
    end

    def convert_optional_string(obj)
      return nil if obj.nil?
      return nil if obj.is_a?(Core::Py) && PythonCall.pyis(obj, PythonCall.pybuiltins.None)

      convert_string(obj)
    end

    def convert_object(obj)
      return obj unless obj.is_a?(Core::Py)

      converted = PythonCall.pyconvert(Object, obj)
      case converted
      when Wrap::PyList
        converted.each.map { |item| convert_object(item) }
      when Wrap::PyDict
        converted.each_with_object({}) do |(key, value), out|
          out[convert_object(key)] = convert_object(value)
        end
      when Wrap::PySet
        converted.each_with_object(Set.new) { |item, out| out << convert_object(item) }
      else
        converted
      end
    end

    def convert_array(obj)
      return [] if obj.nil?
      return obj.map { |item| convert_object(item) } if obj.is_a?(Array)

      if obj.is_a?(Core::Py)
        out = []
        Core.py_each(obj) { |item| out << convert_object(item) }
        out
      else
        Array(obj).map { |item| convert_object(item) }
      end
    end

    def convert_kwargs(obj)
      return {} if obj.nil?
      return normalize_kwargs(obj.transform_values { |value| convert_object(value) }) if obj.is_a?(Hash)
      return {} unless obj.is_a?(Core::Py)

      out = {}
      items = Core.pycall(Core.pygetattr(obj, "items"))
      Core.py_each(items) do |pair|
        key = PythonCall.pyconvert(String, Core.pygetitem(pair, 0)).to_sym
        out[key] = convert_object(Core.pygetitem(pair, 1))
      end
      out
    end

    def slice_key?(key)
      key.is_a?(Core::Py) && PythonCall.pyisinstance(key, slice_type)
    end

    def tuple_key?(key)
      key.is_a?(Core::Py) && PythonCall.pyisinstance(key, tuple_type)
    end

    def slice_type
      @slice_type ||= Core.pygetattr(Core.builtins, "slice")
    end

    def tuple_type
      @tuple_type ||= Core.pygetattr(Core.builtins, "tuple")
    end

    def tuple_key_components(key)
      out = []
      Core.py_tuple_each(key) { |item| out << item }
      out
    end

    def convert_mime_filter(obj)
      return nil if obj.nil?
      return nil if obj.is_a?(Core::Py) && PythonCall.pyis(obj, PythonCall.pybuiltins.None)

      convert_array(obj).each_with_object(Set.new) { |item, out| out << item.to_s }
    end

    def mime_representations(value)
      out = {"text/plain" => value.inspect}
      out["text/html"] = value.to_html.to_s if value.respond_to?(:to_html)
      out["application/json"] = value.to_json if value.respond_to?(:to_json)
      out
    end

    def render_mime_payload(value, mime)
      return mime_representations(value).fetch(mime, value.inspect) unless mime.nil? || mime.empty?

      value.inspect
    end

    def render_help_payload(value, mime)
      return render_mime_payload(value, mime) unless mime.nil? || mime.empty? || mime == "text/plain"

      header =
        if value.respond_to?(:name) && !value.name.to_s.empty?
          "#{value.name} (#{value.class})"
        else
          "#{value.class}: #{value.inspect}"
        end
      names = value_dir_names(value).reject { |name| name.start_with?("__") }
      return header if names.empty?

      "#{header}\npublic methods: #{names.join(', ')}"
    end

    def numpy_dtype_spec_for_type(type)
      return "bool" if type == TrueClass || type == FalseClass
      return "int64" if type == Integer
      return "float64" if type == Float
      return "complex128" if type == Complex
      return numpy_tuple_dtype_spec(type) if type.is_a?(PythonCall::Convert::TupleType)
      return numpy_named_tuple_dtype_spec(type) if type.is_a?(PythonCall::Convert::NamedTupleType)

      if type.is_a?(Class) && type <= PythonCall::NumpyDates::InlineDateTime64
        return numpy_temporal_dtype_spec("datetime64", type)
      end
      if type.is_a?(Class) && type <= PythonCall::NumpyDates::InlineTimeDelta64
        return numpy_temporal_dtype_spec("timedelta64", type)
      end

      nil
    end

    def numpy_tuple_dtype_spec(type)
      return nil unless type.rest_type.nil?

      names = []
      formats = []
      type.types.each_with_index do |member_type, index|
        member_spec = numpy_dtype_spec_for_type(member_type)
        return nil if member_spec.nil?

        names << "f#{index}"
        formats << member_spec
      end
      {names: names, formats: formats}
    end

    def numpy_named_tuple_dtype_spec(type)
      names = []
      formats = []
      type.names.zip(type.types).each do |name, member_type|
        member_spec = numpy_dtype_spec_for_type(member_type)
        return nil if member_spec.nil?

        names << name.to_s
        formats << member_spec
      end
      {names: names, formats: formats}
    end

    def numpy_temporal_dtype_spec(prefix, type)
      if type.respond_to?(:inline_pair)
        pair = type.inline_pair
        return prefix if pair.nil?

        unit, step = pair
      else
        unit, step = PythonCall::NumpyDates.type_unitpair(type)
      end
      descriptor = PythonCall::NumpyDates.descriptor(unit, step)
      descriptor == "generic" ? prefix : "#{prefix}[#{descriptor}]"
    end

    def slice_indices(slice, length)
      start, stop, step = PythonCall.pyconvert(Array, Core.pycall(Core.pygetattr(slice, "indices"), length))
      positions = []
      index = start
      if step.positive?
        while index < stop
          positions << index
          index += step
        end
      else
        while index > stop
          positions << index
          index += step
        end
      end
      positions
    end

    def slice_step(slice, length)
      _start, _stop, step = PythonCall.pyconvert(Array, Core.pycall(Core.pygetattr(slice, "indices"), length))
      step
    end

    def normalize_vector_index(length, index)
      index = convert_integer(index)
      index += length if index.negative?
      raise_builtin_error("IndexError", "array index out of bounds") if index.negative? || index >= length

      index
    end

    def normalize_vector_insert_index(length, index)
      index = convert_integer(index)
      index += length if index.negative?
      raise_builtin_error("IndexError", "array index out of bounds") if index.negative? || index > length

      index
    end

    def nested_array_getitem(array, components)
      return array if components.empty?

      component = components.first
      rest = components.drop(1)

      if slice_key?(component)
        slice_indices(component, array.length).map do |index|
          value = array.fetch(index)
          rest.empty? ? value : nested_array_getitem(nested_indexable_array(value), rest)
        end
      else
        value = array.fetch(normalize_vector_index(array.length, component))
        rest.empty? ? value : nested_array_getitem(nested_indexable_array(value), rest)
      end
    end

    def nested_array_setitem(array, components, value)
      raise_builtin_error("TypeError", "at least one index is required") if components.empty?

      component = components.first
      rest = components.drop(1)
      return assign_vector_entry(array, component, value) if rest.empty?

      if slice_key?(component)
        positions = slice_indices(component, array.length)
        if value.is_a?(Array)
          if value.length != positions.length
            raise_builtin_error("ValueError", "attempt to assign sequence of size #{value.length} to slice of size #{positions.length}")
          end
          positions.zip(value) do |index, item|
            nested_array_setitem(nested_indexable_array(array.fetch(index)), rest, item)
          end
        else
          positions.each do |index|
            nested_array_setitem(nested_indexable_array(array.fetch(index)), rest, value)
          end
        end
      else
        index = normalize_vector_index(array.length, component)
        nested_array_setitem(nested_indexable_array(array.fetch(index)), rest, value)
      end
    end

    def assign_vector_entry(array, key, value)
      if slice_key?(key)
        positions = slice_indices(key, array.length)
        replacement = value.is_a?(Array) ? deep_array_copy(value) : nil
        step = slice_step(key, array.length)

        if replacement.nil?
          positions.each { |index| array[index] = value }
        elsif step == 1
          array[positions.first || array.length, positions.length] = replacement
        else
          if replacement.length != positions.length
            raise_builtin_error("ValueError", "attempt to assign sequence of size #{replacement.length} to extended slice of size #{positions.length}")
          end
          positions.zip(replacement) { |index, item| array[index] = item }
        end
      else
        array[normalize_vector_index(array.length, key)] = value
      end
    end

    def nested_indexable_array(value)
      return value if value.is_a?(Array)

      raise_builtin_error("TypeError", "nested Ruby array indexing requires Arrays at each remaining dimension")
    end

    def infer_array_shape(value)
      return [] unless value.is_a?(Array)
      return [0] if value.empty?

      child_shapes = value.map { |item| item.is_a?(Array) ? infer_array_shape(item) : nil }
      return [value.length] if child_shapes.all?(&:nil?)
      return [value.length] if child_shapes.any?(&:nil?)
      return [value.length] + child_shapes.first if child_shapes.uniq.length == 1

      [value.length]
    end

    def deep_array_copy(value)
      return value unless value.is_a?(Array)

      value.map { |item| deep_array_copy(item) }
    end

    def flatten_array_values(value)
      return [value] unless value.is_a?(Array)

      value.each_with_object([]) do |item, out|
        out.concat(flatten_array_values(item))
      end
    end

    def normalize_reshape_shape(shape)
      raw = shape.is_a?(Core::Py) ? convert_object(shape) : shape
      dims = raw.is_a?(Array) ? raw : [raw]
      dims = dims.map { |dim| dim.is_a?(Core::Py) ? convert_integer(dim) : Integer(dim) }
      raise_builtin_error("ValueError", "shape dimensions must be non-negative") if dims.any?(&:negative?)

      dims
    end

    def shape_product(shape)
      shape.reduce(1) { |product, dimension| product * dimension }
    end

    def build_reshaped_array(flat, shape)
      return flat.first if shape.empty?

      linear_index =
        lambda do |coords|
          stride = 1
          index = 0
          coords.each_with_index do |coord, axis|
            index += coord * stride
            stride *= shape[axis]
          end
          index
        end

      builder =
        lambda do |axis, coords|
          dimension = shape[axis]
          if axis == shape.length - 1
            Array.new(dimension) do |offset|
              flat.fetch(linear_index.call(coords + [offset]))
            end
          else
            Array.new(dimension) do |offset|
              builder.call(axis + 1, coords + [offset])
            end
          end
        end

      builder.call(0, [])
    end

    def raise_builtin_error(name, message = nil)
      exc_type = Core.pygetattr(Core.builtins, name)
      exc = message.nil? ? Core.pycall(exc_type) : Core.pycall(exc_type, message)
      raise PythonCall.pyconvert(PythonCall::PyException, exc)
    end

    def not_implemented
      @not_implemented ||= Core.pygetattr(Core.builtins, "NotImplemented")
    end

    MISSING_VALUE = Object.new.freeze
    UNWRAPPED_OPERAND = Object.new.freeze

    def coerce_wrapped_operand(obj)
      return UNWRAPPED_OPERAND unless obj.is_a?(Core::Py) && pyisrb(obj)
      raise_builtin_error("TypeError", "Ruby object is NULL") if pyrbisnull(obj)

      pyrbvalue(obj)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      UNWRAPPED_OPERAND
    end

    def apply_any_unary_op(id, op)
      fetch(convert_id(id)).public_send(op)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def apply_any_binary_op(id, other, op)
      lhs = fetch(convert_id(id))
      rhs = coerce_wrapped_operand(other)
      return not_implemented if rhs.equal?(UNWRAPPED_OPERAND)

      lhs.public_send(op, rhs)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def apply_any_reverse_binary_op(id, other, op)
      rhs = fetch(convert_id(id))
      lhs = coerce_wrapped_operand(other)
      return not_implemented if lhs.equal?(UNWRAPPED_OPERAND)

      lhs.public_send(op, rhs)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def apply_any_compare_op(id, other, op)
      lhs = fetch(convert_id(id))
      rhs = coerce_wrapped_operand(other)
      return not_implemented if rhs.equal?(UNWRAPPED_OPERAND)

      lhs.public_send(op, rhs)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def coerce_numeric_operand(obj)
      if obj.is_a?(Core::Py) && pyisrb(obj) && pyrbisnull(obj)
        raise_builtin_error("TypeError", "Ruby object is NULL")
      end

      value = convert_object(obj)
      value if value.is_a?(Numeric)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      nil
    end

    def apply_number_unary_op(id, op)
      fetch(convert_id(id)).public_send(op)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def apply_number_binary_op(id, other, op)
      lhs = fetch(convert_id(id))
      rhs = coerce_numeric_operand(other)
      return not_implemented unless rhs

      lhs.public_send(op, rhs)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def apply_number_reverse_binary_op(id, other, op)
      rhs = fetch(convert_id(id))
      lhs = coerce_numeric_operand(other)
      return not_implemented unless lhs

      lhs.public_send(op, rhs)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def apply_number_compare_op(id, other, op)
      lhs = fetch(convert_id(id))
      rhs = coerce_numeric_operand(other)
      return not_implemented unless rhs

      lhs.public_send(op, rhs)
    rescue PythonCall::PyException
      raise
    rescue StandardError
      not_implemented
    end

    def each_mapping_pair(obj)
      obj = convert_object(obj)

      if obj.is_a?(Hash)
        obj.each { |key, value| yield key, value }
      elsif obj.respond_to?(:each_pair)
        obj.each_pair { |key, value| yield key, value }
      elsif obj.is_a?(Core::Py) && PythonCall.pyhasattr(obj, "keys")
        Core.py_each(Core.pycall(Core.pygetattr(obj, "keys"))) do |key|
          yield convert_object(key), convert_object(Core.pygetitem(obj, key))
        end
      else
        convert_array(obj).each do |item|
          key, value = item.is_a?(Array) ? item : PythonCall.pyconvert(Array, item)
          yield key, value
        end
      end
    end

    def fetch(id)
      value = lookup_value(id)
      raise_builtin_error("TypeError", "Ruby object is NULL") if value.equal?(MISSING_VALUE)

      value
    end

    def fetch_public(id)
      value = lookup_value(id)
      raise "Ruby value is NULL" if value.equal?(MISSING_VALUE)

      value
    end

    def missing_id?(id)
      lookup_value(id).equal?(MISSING_VALUE)
    end

    def register(value)
      @lock.synchronize do
        @next_id += 1
        @values[@next_id] = value
        @next_id
      end
    end

    def wrap_with_type(py_type, value)
      id = register(value)
      begin
        Core.pycall(py_type, id)
      rescue StandardError
        release(id)
        raise
      end
    end

    def wrap_raw_result(value)
      return value if value.is_a?(Core::Py)

      PythonCall.pyrbraw(value)
    end

    def lookup_value(id)
      @lock.synchronize do
        @values.fetch(Integer(id), MISSING_VALUE)
      end
    end

    def value_dir_names(value)
      names = []
      names.concat(value.public_methods(false).map { |name| ruby_attr_name_to_python(name.to_s) })
      names.concat(value.singleton_methods.map { |name| ruby_attr_name_to_python(name.to_s) })
      names.concat(value.instance_variables.map { |ivar| ivar.to_s.delete_prefix("@") })
      names.concat(value.constants(false).map(&:to_s)) if value.is_a?(Module)
      names.uniq.sort
    end

    def python_attr_name_to_ruby(name)
      name.gsub(/_[b]+$/) { "!" * (Regexp.last_match(0).length - 1) }
    end

    def ruby_attr_name_to_python(name)
      name.gsub(/!+$/) { "_" + ("b" * Regexp.last_match(0).length) }
    end

    def read_text_unit(io)
      return io.getc&.to_s if io.respond_to?(:getc)

      io.read(1)
    end

    def unread_text_unit(io, chunk)
      return if chunk.nil? || chunk.empty?
      if io.respond_to?(:pos) && io.respond_to?(:pos=)
        io.pos -= chunk.bytesize
        return
      end
      if io.respond_to?(:tell) && io.respond_to?(:seek)
        io.seek(io.tell - chunk.bytesize, IO::SEEK_SET)
        return
      end
      if io.respond_to?(:ungetc)
        io.ungetc(chunk)
        return
      end

      raise IOError, "#{io.class} does not support text pushback"
    end

    def read_binary_unit(io)
      return io.getbyte if io.respond_to?(:getbyte)

      chunk = io.read(1)
      return nil if chunk.nil? || chunk.empty?

      chunk.bytes.first
    end

    def io_read_text(io, size)
      size = -1 if size.nil?
      out = +""
      total = 0

      while size.negative? || total < size
        chunk = read_text_unit(io)
        break if chunk.nil? || chunk.empty?

        if chunk == "\r"
          next_chunk = read_text_unit(io)
          unread_text_unit(io, next_chunk) unless next_chunk.nil? || next_chunk == "\n"
          out << "\n"
        else
          out << chunk
        end
        total += 1
      end

      out
    end

    def normalize_text_write_payload(data)
      source =
        if data.is_a?(Core::Py)
          unless PythonCall.pyisinstance(data, python_str_type)
            raise_builtin_error("TypeError", "Argument 's' must be a 'str', got a '#{Core.pytype_name(data)}'")
          end
          PythonCall.pyconvert(String, data)
        else
          data.to_s
        end

      [source.gsub("\n", python_os_linesep), source.length]
    end

    def normalize_binary_write_payload(data)
      if data.is_a?(Core::Py)
        view = python_memoryview(data)
        bytes_obj = nil
        begin
          contiguous = PythonCall.pyconvert(Object, Core.pygetattr(view, "c_contiguous"))
          raise_builtin_error("ValueError", "input buffer is not contiguous") unless contiguous

          bytes_obj = Core.pycall(python_bytes_type, view)
          begin
            payload = PythonCall.pyconvert(String, bytes_obj).b
            return [payload, payload.bytesize]
          ensure
            Core.pydel!(bytes_obj) if bytes_obj.is_a?(Core::Py) && !bytes_obj.null?
          end
        ensure
          Core.pydel!(view) unless view.null?
        end
      end

      payload =
        if data.is_a?(String)
          data.b
        elsif data.respond_to?(:pack)
          data.pack("C*").b
        else
          data.to_s.b
        end
      [payload, payload.bytesize]
    end

    def python_memoryview(obj)
      Core.pycall(python_memoryview_type, obj)
    end

    def python_memoryview_type
      @python_memoryview_type ||= Core.pygetattr(Core.builtins, "memoryview")
    end

    def python_bytes_type
      @python_bytes_type ||= Core.pygetattr(Core.builtins, "bytes")
    end

    def python_str_type
      @python_str_type ||= Core.pygetattr(Core.builtins, "str")
    end

    def python_os_linesep
      @python_os_linesep ||= begin
        os_module = Core.pyimport("os")
        PythonCall.pyconvert(String, Core.pygetattr(os_module, "linesep"))
      end
    end

    def install_callbacks!
      @release_cb ||= PythonCall.pyfunc(method(:release), wrap: false)
      @isnull_cb ||= PythonCall.pyfunc(method(:missing_id?), wrap: false)
      @repr_cb ||= PythonCall.pyfunc(method(:repr_value), wrap: false)
      @str_cb ||= PythonCall.pyfunc(method(:str_value), wrap: false)
      @bool_cb ||= PythonCall.pyfunc(method(:bool_value), wrap: false)
      @any_pos_cb ||= PythonCall.pyfunc(method(:any_pos_value), wrap: false)
      @any_neg_cb ||= PythonCall.pyfunc(method(:any_neg_value), wrap: false)
      @any_abs_cb ||= PythonCall.pyfunc(method(:any_abs_value), wrap: false)
      @any_invert_cb ||= PythonCall.pyfunc(method(:any_invert_value), wrap: false)
      @any_add_cb ||= PythonCall.pyfunc(method(:any_add_value), wrap: false)
      @any_sub_cb ||= PythonCall.pyfunc(method(:any_sub_value), wrap: false)
      @any_mul_cb ||= PythonCall.pyfunc(method(:any_mul_value), wrap: false)
      @any_truediv_cb ||= PythonCall.pyfunc(method(:any_truediv_value), wrap: false)
      @any_floordiv_cb ||= PythonCall.pyfunc(method(:any_floordiv_value), wrap: false)
      @any_mod_cb ||= PythonCall.pyfunc(method(:any_mod_value), wrap: false)
      @any_pow_cb ||= PythonCall.pyfunc(method(:any_pow_value), wrap: false)
      @any_lshift_cb ||= PythonCall.pyfunc(method(:any_lshift_value), wrap: false)
      @any_rshift_cb ||= PythonCall.pyfunc(method(:any_rshift_value), wrap: false)
      @any_and_cb ||= PythonCall.pyfunc(method(:any_and_value), wrap: false)
      @any_xor_cb ||= PythonCall.pyfunc(method(:any_xor_value), wrap: false)
      @any_or_cb ||= PythonCall.pyfunc(method(:any_or_value), wrap: false)
      @any_radd_cb ||= PythonCall.pyfunc(method(:any_radd_value), wrap: false)
      @any_rsub_cb ||= PythonCall.pyfunc(method(:any_rsub_value), wrap: false)
      @any_rmul_cb ||= PythonCall.pyfunc(method(:any_rmul_value), wrap: false)
      @any_rtruediv_cb ||= PythonCall.pyfunc(method(:any_rtruediv_value), wrap: false)
      @any_rfloordiv_cb ||= PythonCall.pyfunc(method(:any_rfloordiv_value), wrap: false)
      @any_rmod_cb ||= PythonCall.pyfunc(method(:any_rmod_value), wrap: false)
      @any_rpow_cb ||= PythonCall.pyfunc(method(:any_rpow_value), wrap: false)
      @any_rlshift_cb ||= PythonCall.pyfunc(method(:any_rlshift_value), wrap: false)
      @any_rrshift_cb ||= PythonCall.pyfunc(method(:any_rrshift_value), wrap: false)
      @any_rand_cb ||= PythonCall.pyfunc(method(:any_rand_value), wrap: false)
      @any_rxor_cb ||= PythonCall.pyfunc(method(:any_rxor_value), wrap: false)
      @any_ror_cb ||= PythonCall.pyfunc(method(:any_ror_value), wrap: false)
      @any_eq_cb ||= PythonCall.pyfunc(method(:any_eq_value), wrap: false)
      @any_ne_cb ||= PythonCall.pyfunc(method(:any_ne_value), wrap: false)
      @any_le_cb ||= PythonCall.pyfunc(method(:any_le_value), wrap: false)
      @any_lt_cb ||= PythonCall.pyfunc(method(:any_lt_value), wrap: false)
      @any_ge_cb ||= PythonCall.pyfunc(method(:any_ge_value), wrap: false)
      @any_gt_cb ||= PythonCall.pyfunc(method(:any_gt_value), wrap: false)
      @any_hash_cb ||= PythonCall.pyfunc(method(:any_hash_value), wrap: false)
      @name_cb ||= PythonCall.pyfunc(method(:name_value), wrap: false)
      @getattr_cb ||= PythonCall.pyfunc(method(:getattr_value), wrap: false)
      @raw_getattr_cb ||= PythonCall.pyfunc(method(:raw_getattr_value), wrap: false)
      @setattr_cb ||= PythonCall.pyfunc(method(:setattr_value), wrap: false)
      @dir_cb ||= PythonCall.pyfunc(method(:dir_value), wrap: false)
      @len_cb ||= PythonCall.pyfunc(method(:len_value), wrap: false)
      @contains_cb ||= PythonCall.pyfunc(method(:contains_value), wrap: false)
      @iter_cb ||= PythonCall.pyfunc(method(:iter_value), wrap: false)
      @reverse_cb ||= PythonCall.pyfunc(method(:reverse_value), wrap: false)
      @next_cb ||= PythonCall.pyfunc(method(:next_value), wrap: false)
      @call_cb ||= PythonCall.pyfunc(method(:call_value), wrap: false)
      @raw_call_cb ||= PythonCall.pyfunc(method(:raw_call_value), wrap: false)
      @call_nogil_cb ||= PythonCall.pyfunc(method(:call_nogil_value), wrap: false)
      @raw_call_nogil_cb ||= PythonCall.pyfunc(method(:raw_call_nogil_value), wrap: false)
      @getitem_cb ||= PythonCall.pyfunc(method(:getitem_value), wrap: false)
      @raw_getitem_cb ||= PythonCall.pyfunc(method(:raw_getitem_value), wrap: false)
      @setitem_cb ||= PythonCall.pyfunc(method(:setitem_value), wrap: false)
      @raw_setitem_cb ||= PythonCall.pyfunc(method(:raw_setitem_value), wrap: false)
      @delitem_cb ||= PythonCall.pyfunc(method(:delitem_value), wrap: false)
      @raw_delitem_cb ||= PythonCall.pyfunc(method(:raw_delitem_value), wrap: false)
      @raw_any_cb ||= PythonCall.pyfunc(method(:raw_any_value), wrap: false)
      @raw_cb ||= PythonCall.pyfunc(method(:raw_value), wrap: false)
      @display_cb ||= PythonCall.pyfunc(method(:display_value), wrap: false)
      @help_cb ||= PythonCall.pyfunc(method(:help_value), wrap: false)
      @mimebundle_cb ||= PythonCall.pyfunc(method(:mimebundle_value), wrap: false)
      @type_getitem_cb ||= PythonCall.pyfunc(method(:type_getitem_value), wrap: false)
      @type_numpy_dtype_cb ||= PythonCall.pyfunc(method(:type_numpy_dtype_value), wrap: false)
      @raw_bool_cb ||= PythonCall.pyfunc(method(:raw_bool_value), wrap: false)
      @number_bool_cb ||= PythonCall.pyfunc(method(:number_bool_value), wrap: false)
      @number_pos_cb ||= PythonCall.pyfunc(method(:number_pos_value), wrap: false)
      @number_neg_cb ||= PythonCall.pyfunc(method(:number_neg_value), wrap: false)
      @number_abs_cb ||= PythonCall.pyfunc(method(:number_abs_value), wrap: false)
      @number_invert_cb ||= PythonCall.pyfunc(method(:number_invert_value), wrap: false)
      @number_add_cb ||= PythonCall.pyfunc(method(:number_add_value), wrap: false)
      @number_sub_cb ||= PythonCall.pyfunc(method(:number_sub_value), wrap: false)
      @number_mul_cb ||= PythonCall.pyfunc(method(:number_mul_value), wrap: false)
      @number_truediv_cb ||= PythonCall.pyfunc(method(:number_truediv_value), wrap: false)
      @number_floordiv_cb ||= PythonCall.pyfunc(method(:number_floordiv_value), wrap: false)
      @number_mod_cb ||= PythonCall.pyfunc(method(:number_mod_value), wrap: false)
      @number_pow_cb ||= PythonCall.pyfunc(method(:number_pow_value), wrap: false)
      @number_lshift_cb ||= PythonCall.pyfunc(method(:number_lshift_value), wrap: false)
      @number_rshift_cb ||= PythonCall.pyfunc(method(:number_rshift_value), wrap: false)
      @number_and_cb ||= PythonCall.pyfunc(method(:number_and_value), wrap: false)
      @number_xor_cb ||= PythonCall.pyfunc(method(:number_xor_value), wrap: false)
      @number_or_cb ||= PythonCall.pyfunc(method(:number_or_value), wrap: false)
      @number_radd_cb ||= PythonCall.pyfunc(method(:number_radd_value), wrap: false)
      @number_rsub_cb ||= PythonCall.pyfunc(method(:number_rsub_value), wrap: false)
      @number_rmul_cb ||= PythonCall.pyfunc(method(:number_rmul_value), wrap: false)
      @number_rtruediv_cb ||= PythonCall.pyfunc(method(:number_rtruediv_value), wrap: false)
      @number_rfloordiv_cb ||= PythonCall.pyfunc(method(:number_rfloordiv_value), wrap: false)
      @number_rmod_cb ||= PythonCall.pyfunc(method(:number_rmod_value), wrap: false)
      @number_rpow_cb ||= PythonCall.pyfunc(method(:number_rpow_value), wrap: false)
      @number_rlshift_cb ||= PythonCall.pyfunc(method(:number_rlshift_value), wrap: false)
      @number_rrshift_cb ||= PythonCall.pyfunc(method(:number_rrshift_value), wrap: false)
      @number_rand_cb ||= PythonCall.pyfunc(method(:number_rand_value), wrap: false)
      @number_rxor_cb ||= PythonCall.pyfunc(method(:number_rxor_value), wrap: false)
      @number_ror_cb ||= PythonCall.pyfunc(method(:number_ror_value), wrap: false)
      @number_eq_cb ||= PythonCall.pyfunc(method(:number_eq_value), wrap: false)
      @number_ne_cb ||= PythonCall.pyfunc(method(:number_ne_value), wrap: false)
      @number_le_cb ||= PythonCall.pyfunc(method(:number_le_value), wrap: false)
      @number_lt_cb ||= PythonCall.pyfunc(method(:number_lt_value), wrap: false)
      @number_ge_cb ||= PythonCall.pyfunc(method(:number_ge_value), wrap: false)
      @number_gt_cb ||= PythonCall.pyfunc(method(:number_gt_value), wrap: false)
      @complex_builtin_cb ||= PythonCall.pyfunc(method(:complex_builtin_value), wrap: false)
      @number_real_cb ||= PythonCall.pyfunc(method(:number_real_value), wrap: false)
      @number_imag_cb ||= PythonCall.pyfunc(method(:number_imag_value), wrap: false)
      @number_conjugate_cb ||= PythonCall.pyfunc(method(:number_conjugate_value), wrap: false)
      @real_float_cb ||= PythonCall.pyfunc(method(:real_float_value), wrap: false)
      @real_trunc_cb ||= PythonCall.pyfunc(method(:real_trunc_value), wrap: false)
      @real_floor_cb ||= PythonCall.pyfunc(method(:real_floor_value), wrap: false)
      @real_ceil_cb ||= PythonCall.pyfunc(method(:real_ceil_value), wrap: false)
      @real_round_cb ||= PythonCall.pyfunc(method(:real_round_value), wrap: false)
      @integer_int_cb ||= PythonCall.pyfunc(method(:integer_int_value), wrap: false)
      @number_numerator_cb ||= PythonCall.pyfunc(method(:number_numerator_value), wrap: false)
      @number_denominator_cb ||= PythonCall.pyfunc(method(:number_denominator_value), wrap: false)
      @vector_getitem_cb ||= PythonCall.pyfunc(method(:vector_getitem_value), wrap: false)
      @vector_setitem_cb ||= PythonCall.pyfunc(method(:vector_setitem_value), wrap: false)
      @vector_delitem_cb ||= PythonCall.pyfunc(method(:vector_delitem_value), wrap: false)
      @vector_resize_cb ||= PythonCall.pyfunc(method(:vector_resize_value), wrap: false)
      @vector_sort_cb ||= PythonCall.pyfunc(method(:vector_sort_value), wrap: false)
      @vector_reverse_cb ||= PythonCall.pyfunc(method(:vector_reverse_value), wrap: false)
      @vector_clear_cb ||= PythonCall.pyfunc(method(:vector_clear_value), wrap: false)
      @vector_reversed_cb ||= PythonCall.pyfunc(method(:vector_reversed_value), wrap: false)
      @vector_insert_cb ||= PythonCall.pyfunc(method(:vector_insert_value), wrap: false)
      @vector_append_cb ||= PythonCall.pyfunc(method(:vector_append_value), wrap: false)
      @vector_extend_cb ||= PythonCall.pyfunc(method(:vector_extend_value), wrap: false)
      @vector_pop_cb ||= PythonCall.pyfunc(method(:vector_pop_value), wrap: false)
      @vector_remove_cb ||= PythonCall.pyfunc(method(:vector_remove_value), wrap: false)
      @vector_index_cb ||= PythonCall.pyfunc(method(:vector_index_value), wrap: false)
      @vector_count_cb ||= PythonCall.pyfunc(method(:vector_count_value), wrap: false)
      @vector_shape_cb ||= PythonCall.pyfunc(method(:vector_shape_value), wrap: false)
      @vector_copy_cb ||= PythonCall.pyfunc(method(:vector_copy_value), wrap: false)
      @vector_reshape_cb ||= PythonCall.pyfunc(method(:vector_reshape_value), wrap: false)
      @vector_nested_list_cb ||= PythonCall.pyfunc(method(:vector_nested_list_value), wrap: false)
      @dict_iter_cb ||= PythonCall.pyfunc(method(:dict_iter_value), wrap: false)
      @dict_keys_cb ||= PythonCall.pyfunc(method(:dict_keys_value), wrap: false)
      @dict_values_cb ||= PythonCall.pyfunc(method(:dict_values_value), wrap: false)
      @dict_items_cb ||= PythonCall.pyfunc(method(:dict_items_value), wrap: false)
      @dict_clear_cb ||= PythonCall.pyfunc(method(:dict_clear_value), wrap: false)
      @dict_copy_cb ||= PythonCall.pyfunc(method(:dict_copy_value), wrap: false)
      @dict_popitem_cb ||= PythonCall.pyfunc(method(:dict_popitem_value), wrap: false)
      @dict_update_cb ||= PythonCall.pyfunc(method(:dict_update_value), wrap: false)
      @set_add_cb ||= PythonCall.pyfunc(method(:set_add_value), wrap: false)
      @set_discard_cb ||= PythonCall.pyfunc(method(:set_discard_value), wrap: false)
      @set_clear_cb ||= PythonCall.pyfunc(method(:set_clear_value), wrap: false)
      @set_pop_cb ||= PythonCall.pyfunc(method(:set_pop_value), wrap: false)
      @set_remove_cb ||= PythonCall.pyfunc(method(:set_remove_value), wrap: false)
      @set_update_cb ||= PythonCall.pyfunc(method(:set_update_value), wrap: false)
      @set_difference_update_cb ||= PythonCall.pyfunc(method(:set_difference_update_value), wrap: false)
      @set_intersection_update_cb ||= PythonCall.pyfunc(method(:set_intersection_update_value), wrap: false)
      @set_symmetric_difference_update_cb ||= PythonCall.pyfunc(method(:set_symmetric_difference_update_value), wrap: false)
      @module_seval_cb ||= PythonCall.pyfunc(method(:module_seval_value), wrap: false)
      @io_readable_cb ||= PythonCall.pyfunc(method(:io_readable), wrap: false)
      @io_writable_cb ||= PythonCall.pyfunc(method(:io_writable), wrap: false)
      @io_seekable_cb ||= PythonCall.pyfunc(method(:io_seekable), wrap: false)
      @io_fileno_cb ||= PythonCall.pyfunc(method(:io_fileno), wrap: false)
      @io_isatty_cb ||= PythonCall.pyfunc(method(:io_isatty), wrap: false)
      @io_flush_cb ||= PythonCall.pyfunc(method(:io_flush), wrap: false)
      @io_close_cb ||= PythonCall.pyfunc(method(:io_close), wrap: false)
      @io_closed_cb ||= PythonCall.pyfunc(method(:io_closed), wrap: false)
      @io_tell_cb ||= PythonCall.pyfunc(method(:io_tell), wrap: false)
      @io_seek_cb ||= PythonCall.pyfunc(method(:io_seek), wrap: false)
      @io_truncate_cb ||= PythonCall.pyfunc(method(:io_truncate), wrap: false)
      @io_read_cb ||= PythonCall.pyfunc(method(:io_read), wrap: false)
      @io_readline_cb ||= PythonCall.pyfunc(method(:io_readline), wrap: false)
      @io_readinto_cb ||= PythonCall.pyfunc(method(:io_readinto), wrap: false)
      @io_write_cb ||= PythonCall.pyfunc(method(:io_write), wrap: false)

      main = Core.pyimport("__main__")
      main_dict = Core.pygetattr(main, "__dict__")
      {
        "_pythoncall_rb_release" => @release_cb,
        "_pythoncall_rb_isnull" => @isnull_cb,
        "_pythoncall_rb_repr" => @repr_cb,
        "_pythoncall_rb_str" => @str_cb,
        "_pythoncall_rb_bool" => @bool_cb,
        "_pythoncall_rb_any_pos" => @any_pos_cb,
        "_pythoncall_rb_any_neg" => @any_neg_cb,
        "_pythoncall_rb_any_abs" => @any_abs_cb,
        "_pythoncall_rb_any_invert" => @any_invert_cb,
        "_pythoncall_rb_any_add" => @any_add_cb,
        "_pythoncall_rb_any_sub" => @any_sub_cb,
        "_pythoncall_rb_any_mul" => @any_mul_cb,
        "_pythoncall_rb_any_truediv" => @any_truediv_cb,
        "_pythoncall_rb_any_floordiv" => @any_floordiv_cb,
        "_pythoncall_rb_any_mod" => @any_mod_cb,
        "_pythoncall_rb_any_pow" => @any_pow_cb,
        "_pythoncall_rb_any_lshift" => @any_lshift_cb,
        "_pythoncall_rb_any_rshift" => @any_rshift_cb,
        "_pythoncall_rb_any_and" => @any_and_cb,
        "_pythoncall_rb_any_xor" => @any_xor_cb,
        "_pythoncall_rb_any_or" => @any_or_cb,
        "_pythoncall_rb_any_radd" => @any_radd_cb,
        "_pythoncall_rb_any_rsub" => @any_rsub_cb,
        "_pythoncall_rb_any_rmul" => @any_rmul_cb,
        "_pythoncall_rb_any_rtruediv" => @any_rtruediv_cb,
        "_pythoncall_rb_any_rfloordiv" => @any_rfloordiv_cb,
        "_pythoncall_rb_any_rmod" => @any_rmod_cb,
        "_pythoncall_rb_any_rpow" => @any_rpow_cb,
        "_pythoncall_rb_any_rlshift" => @any_rlshift_cb,
        "_pythoncall_rb_any_rrshift" => @any_rrshift_cb,
        "_pythoncall_rb_any_rand" => @any_rand_cb,
        "_pythoncall_rb_any_rxor" => @any_rxor_cb,
        "_pythoncall_rb_any_ror" => @any_ror_cb,
        "_pythoncall_rb_any_eq" => @any_eq_cb,
        "_pythoncall_rb_any_ne" => @any_ne_cb,
        "_pythoncall_rb_any_le" => @any_le_cb,
        "_pythoncall_rb_any_lt" => @any_lt_cb,
        "_pythoncall_rb_any_ge" => @any_ge_cb,
        "_pythoncall_rb_any_gt" => @any_gt_cb,
        "_pythoncall_rb_any_hash" => @any_hash_cb,
        "_pythoncall_rb_name" => @name_cb,
        "_pythoncall_rb_getattr" => @getattr_cb,
        "_pythoncall_rb_raw_getattr" => @raw_getattr_cb,
        "_pythoncall_rb_setattr" => @setattr_cb,
        "_pythoncall_rb_dir" => @dir_cb,
        "_pythoncall_rb_len" => @len_cb,
        "_pythoncall_rb_contains" => @contains_cb,
        "_pythoncall_rb_iter" => @iter_cb,
        "_pythoncall_rb_reverse" => @reverse_cb,
        "_pythoncall_rb_next" => @next_cb,
        "_pythoncall_rb_call" => @call_cb,
        "_pythoncall_rb_raw_call" => @raw_call_cb,
        "_pythoncall_rb_call_nogil" => @call_nogil_cb,
        "_pythoncall_rb_raw_call_nogil" => @raw_call_nogil_cb,
        "_pythoncall_rb_getitem" => @getitem_cb,
        "_pythoncall_rb_raw_getitem" => @raw_getitem_cb,
        "_pythoncall_rb_setitem" => @setitem_cb,
        "_pythoncall_rb_raw_setitem" => @raw_setitem_cb,
        "_pythoncall_rb_delitem" => @delitem_cb,
        "_pythoncall_rb_raw_delitem" => @raw_delitem_cb,
        "_pythoncall_rb_raw_any" => @raw_any_cb,
        "_pythoncall_rb_raw" => @raw_cb,
        "_pythoncall_rb_display" => @display_cb,
        "_pythoncall_rb_help" => @help_cb,
        "_pythoncall_rb_mimebundle" => @mimebundle_cb,
        "_pythoncall_rb_type_getitem" => @type_getitem_cb,
        "_pythoncall_rb_type_numpy_dtype" => @type_numpy_dtype_cb,
        "_pythoncall_rb_raw_bool" => @raw_bool_cb,
        "_pythoncall_rb_number_bool" => @number_bool_cb,
        "_pythoncall_rb_number_pos" => @number_pos_cb,
        "_pythoncall_rb_number_neg" => @number_neg_cb,
        "_pythoncall_rb_number_abs" => @number_abs_cb,
        "_pythoncall_rb_number_invert" => @number_invert_cb,
        "_pythoncall_rb_number_add" => @number_add_cb,
        "_pythoncall_rb_number_sub" => @number_sub_cb,
        "_pythoncall_rb_number_mul" => @number_mul_cb,
        "_pythoncall_rb_number_truediv" => @number_truediv_cb,
        "_pythoncall_rb_number_floordiv" => @number_floordiv_cb,
        "_pythoncall_rb_number_mod" => @number_mod_cb,
        "_pythoncall_rb_number_pow" => @number_pow_cb,
        "_pythoncall_rb_number_lshift" => @number_lshift_cb,
        "_pythoncall_rb_number_rshift" => @number_rshift_cb,
        "_pythoncall_rb_number_and" => @number_and_cb,
        "_pythoncall_rb_number_xor" => @number_xor_cb,
        "_pythoncall_rb_number_or" => @number_or_cb,
        "_pythoncall_rb_number_radd" => @number_radd_cb,
        "_pythoncall_rb_number_rsub" => @number_rsub_cb,
        "_pythoncall_rb_number_rmul" => @number_rmul_cb,
        "_pythoncall_rb_number_rtruediv" => @number_rtruediv_cb,
        "_pythoncall_rb_number_rfloordiv" => @number_rfloordiv_cb,
        "_pythoncall_rb_number_rmod" => @number_rmod_cb,
        "_pythoncall_rb_number_rpow" => @number_rpow_cb,
        "_pythoncall_rb_number_rlshift" => @number_rlshift_cb,
        "_pythoncall_rb_number_rrshift" => @number_rrshift_cb,
        "_pythoncall_rb_number_rand" => @number_rand_cb,
        "_pythoncall_rb_number_rxor" => @number_rxor_cb,
        "_pythoncall_rb_number_ror" => @number_ror_cb,
        "_pythoncall_rb_number_eq" => @number_eq_cb,
        "_pythoncall_rb_number_ne" => @number_ne_cb,
        "_pythoncall_rb_number_le" => @number_le_cb,
        "_pythoncall_rb_number_lt" => @number_lt_cb,
        "_pythoncall_rb_number_ge" => @number_ge_cb,
        "_pythoncall_rb_number_gt" => @number_gt_cb,
        "_pythoncall_rb_complex_builtin" => @complex_builtin_cb,
        "_pythoncall_rb_number_real" => @number_real_cb,
        "_pythoncall_rb_number_imag" => @number_imag_cb,
        "_pythoncall_rb_number_conjugate" => @number_conjugate_cb,
        "_pythoncall_rb_real_float" => @real_float_cb,
        "_pythoncall_rb_real_trunc" => @real_trunc_cb,
        "_pythoncall_rb_real_floor" => @real_floor_cb,
        "_pythoncall_rb_real_ceil" => @real_ceil_cb,
        "_pythoncall_rb_real_round" => @real_round_cb,
        "_pythoncall_rb_integer_int" => @integer_int_cb,
        "_pythoncall_rb_number_numerator" => @number_numerator_cb,
        "_pythoncall_rb_number_denominator" => @number_denominator_cb,
        "_pythoncall_rb_vector_getitem" => @vector_getitem_cb,
        "_pythoncall_rb_vector_setitem" => @vector_setitem_cb,
        "_pythoncall_rb_vector_delitem" => @vector_delitem_cb,
        "_pythoncall_rb_vector_resize" => @vector_resize_cb,
        "_pythoncall_rb_vector_sort" => @vector_sort_cb,
        "_pythoncall_rb_vector_reverse" => @vector_reverse_cb,
        "_pythoncall_rb_vector_clear" => @vector_clear_cb,
        "_pythoncall_rb_vector_reversed" => @vector_reversed_cb,
        "_pythoncall_rb_vector_insert" => @vector_insert_cb,
        "_pythoncall_rb_vector_append" => @vector_append_cb,
        "_pythoncall_rb_vector_extend" => @vector_extend_cb,
        "_pythoncall_rb_vector_pop" => @vector_pop_cb,
        "_pythoncall_rb_vector_remove" => @vector_remove_cb,
        "_pythoncall_rb_vector_index" => @vector_index_cb,
        "_pythoncall_rb_vector_count" => @vector_count_cb,
        "_pythoncall_rb_vector_shape" => @vector_shape_cb,
        "_pythoncall_rb_vector_copy" => @vector_copy_cb,
        "_pythoncall_rb_vector_reshape" => @vector_reshape_cb,
        "_pythoncall_rb_vector_nested_list" => @vector_nested_list_cb,
        "_pythoncall_rb_dict_iter" => @dict_iter_cb,
        "_pythoncall_rb_dict_keys" => @dict_keys_cb,
        "_pythoncall_rb_dict_values" => @dict_values_cb,
        "_pythoncall_rb_dict_items" => @dict_items_cb,
        "_pythoncall_rb_dict_clear" => @dict_clear_cb,
        "_pythoncall_rb_dict_copy" => @dict_copy_cb,
        "_pythoncall_rb_dict_popitem" => @dict_popitem_cb,
        "_pythoncall_rb_dict_update" => @dict_update_cb,
        "_pythoncall_rb_set_add" => @set_add_cb,
        "_pythoncall_rb_set_discard" => @set_discard_cb,
        "_pythoncall_rb_set_clear" => @set_clear_cb,
        "_pythoncall_rb_set_pop" => @set_pop_cb,
        "_pythoncall_rb_set_remove" => @set_remove_cb,
        "_pythoncall_rb_set_update" => @set_update_cb,
        "_pythoncall_rb_set_difference_update" => @set_difference_update_cb,
        "_pythoncall_rb_set_intersection_update" => @set_intersection_update_cb,
        "_pythoncall_rb_set_symmetric_difference_update" => @set_symmetric_difference_update_cb,
        "_pythoncall_rb_module_seval" => @module_seval_cb,
        "_pythoncall_rb_io_readable" => @io_readable_cb,
        "_pythoncall_rb_io_writable" => @io_writable_cb,
        "_pythoncall_rb_io_seekable" => @io_seekable_cb,
        "_pythoncall_rb_io_fileno" => @io_fileno_cb,
        "_pythoncall_rb_io_isatty" => @io_isatty_cb,
        "_pythoncall_rb_io_flush" => @io_flush_cb,
        "_pythoncall_rb_io_close" => @io_close_cb,
        "_pythoncall_rb_io_closed" => @io_closed_cb,
        "_pythoncall_rb_io_tell" => @io_tell_cb,
        "_pythoncall_rb_io_seek" => @io_seek_cb,
        "_pythoncall_rb_io_truncate" => @io_truncate_cb,
        "_pythoncall_rb_io_read" => @io_read_cb,
        "_pythoncall_rb_io_readline" => @io_readline_cb,
        "_pythoncall_rb_io_readinto" => @io_readinto_cb,
        "_pythoncall_rb_io_write" => @io_write_cb
      }.each do |name, callback|
        Core.pysetitem(main_dict, name, callback)
      end
    end

    def install_python_helpers!
      return if @base_type

      main = Core.pyimport("__main__")
      main_dict = Core.pygetattr(main, "__dict__")
      Core.pycall(
        Core.pygetattr(Core.builtins, "exec"),
        <<~PY,
          import io as _pythoncall_rb_io

          class RubyValueBase:
              def __init__(self, rb_id):
                  object.__setattr__(self, "_rb_id", rb_id)

              def _rb_isnull(self):
                  return _pythoncall_rb_isnull(self._rb_id)

              def __del__(self):
                  try:
                      _pythoncall_rb_release(self._rb_id)
                  except Exception:
                      pass

              def __repr__(self):
                  if self._rb_isnull():
                      return "<rb NULL>"
                  return _pythoncall_rb_repr(self._rb_id)

              def __str__(self):
                  if self._rb_isnull():
                      return "NULL"
                  return _pythoncall_rb_str(self._rb_id)

              def __bool__(self):
                  return _pythoncall_rb_bool(self._rb_id)

              def __len__(self):
                  return _pythoncall_rb_len(self._rb_id)

              def __contains__(self, value):
                  return _pythoncall_rb_contains(self._rb_id, value)

              def __call__(self, *args, **kwargs):
                  return _pythoncall_rb_call(self._rb_id, args, kwargs)

              def __getitem__(self, key):
                  return _pythoncall_rb_getitem(self._rb_id, key)

              def __setitem__(self, key, value):
                  _pythoncall_rb_setitem(self._rb_id, key, value)

              def __delitem__(self, key):
                  _pythoncall_rb_delitem(self._rb_id, key)

              def __dir__(self):
                  return list(dict.fromkeys(object.__dir__(self) + _pythoncall_rb_dir(self._rb_id)))

          class RubyAnyValue(RubyValueBase):
              def __getattr__(self, name):
                  if name.startswith("__") and name.endswith("__"):
                      raise AttributeError(name)
                  return _pythoncall_rb_getattr(self._rb_id, name)

              def __setattr__(self, name, value):
                  if name == "_rb_id" or (name.startswith("__") and name.endswith("__")):
                      object.__setattr__(self, name, value)
                      return
                  _pythoncall_rb_setattr(self._rb_id, name, value)

              def __bool__(self):
                  return True

              def __iter__(self):
                  return _pythoncall_rb_iter(self._rb_id)

              def __reversed__(self):
                  return _pythoncall_rb_reverse(self._rb_id)

              def __pos__(self):
                  return _pythoncall_rb_any_pos(self._rb_id)

              def __neg__(self):
                  return _pythoncall_rb_any_neg(self._rb_id)

              def __abs__(self):
                  return _pythoncall_rb_any_abs(self._rb_id)

              def __invert__(self):
                  return _pythoncall_rb_any_invert(self._rb_id)

              def __add__(self, other):
                  return _pythoncall_rb_any_add(self._rb_id, other)

              def __sub__(self, other):
                  return _pythoncall_rb_any_sub(self._rb_id, other)

              def __mul__(self, other):
                  return _pythoncall_rb_any_mul(self._rb_id, other)

              def __truediv__(self, other):
                  return _pythoncall_rb_any_truediv(self._rb_id, other)

              def __floordiv__(self, other):
                  return _pythoncall_rb_any_floordiv(self._rb_id, other)

              def __mod__(self, other):
                  return _pythoncall_rb_any_mod(self._rb_id, other)

              def __pow__(self, other, modulo=None):
                  return _pythoncall_rb_any_pow(self._rb_id, other, modulo)

              def __lshift__(self, other):
                  return _pythoncall_rb_any_lshift(self._rb_id, other)

              def __rshift__(self, other):
                  return _pythoncall_rb_any_rshift(self._rb_id, other)

              def __and__(self, other):
                  return _pythoncall_rb_any_and(self._rb_id, other)

              def __xor__(self, other):
                  return _pythoncall_rb_any_xor(self._rb_id, other)

              def __or__(self, other):
                  return _pythoncall_rb_any_or(self._rb_id, other)

              def __radd__(self, other):
                  return _pythoncall_rb_any_radd(self._rb_id, other)

              def __rsub__(self, other):
                  return _pythoncall_rb_any_rsub(self._rb_id, other)

              def __rmul__(self, other):
                  return _pythoncall_rb_any_rmul(self._rb_id, other)

              def __rtruediv__(self, other):
                  return _pythoncall_rb_any_rtruediv(self._rb_id, other)

              def __rfloordiv__(self, other):
                  return _pythoncall_rb_any_rfloordiv(self._rb_id, other)

              def __rmod__(self, other):
                  return _pythoncall_rb_any_rmod(self._rb_id, other)

              def __rpow__(self, other, modulo=None):
                  return _pythoncall_rb_any_rpow(self._rb_id, other, modulo)

              def __rlshift__(self, other):
                  return _pythoncall_rb_any_rlshift(self._rb_id, other)

              def __rrshift__(self, other):
                  return _pythoncall_rb_any_rrshift(self._rb_id, other)

              def __rand__(self, other):
                  return _pythoncall_rb_any_rand(self._rb_id, other)

              def __rxor__(self, other):
                  return _pythoncall_rb_any_rxor(self._rb_id, other)

              def __ror__(self, other):
                  return _pythoncall_rb_any_ror(self._rb_id, other)

              def __eq__(self, other):
                  return _pythoncall_rb_any_eq(self._rb_id, other)

              def __ne__(self, other):
                  return _pythoncall_rb_any_ne(self._rb_id, other)

              def __le__(self, other):
                  return _pythoncall_rb_any_le(self._rb_id, other)

              def __lt__(self, other):
                  return _pythoncall_rb_any_lt(self._rb_id, other)

              def __ge__(self, other):
                  return _pythoncall_rb_any_ge(self._rb_id, other)

              def __gt__(self, other):
                  return _pythoncall_rb_any_gt(self._rb_id, other)

              def __hash__(self):
                  return _pythoncall_rb_any_hash(self._rb_id)

              @property
              def __name__(self):
                  return _pythoncall_rb_name(self._rb_id)

              def _rb_raw(self):
                  return _pythoncall_rb_raw(self._rb_id)

              def _rb_display(self, mime=None):
                  return _pythoncall_rb_display(self._rb_id, mime)

              def _rb_help(self, mime=None):
                  return _pythoncall_rb_help(self._rb_id, mime)

              def _rb_call_nogil(self, *args, **kwargs):
                  return _pythoncall_rb_call_nogil(self._rb_id, args, kwargs)

              def _repr_mimebundle_(self, include=None, exclude=None):
                  return _pythoncall_rb_mimebundle(self._rb_id, include, exclude)

          class RubyRawValue(RubyValueBase):
              def __getattr__(self, name):
                  if name.startswith("__") and name.endswith("__"):
                      raise AttributeError(name)
                  return _pythoncall_rb_raw_getattr(self._rb_id, name)

              def __setattr__(self, name, value):
                  if name == "_rb_id" or (name.startswith("__") and name.endswith("__")):
                      object.__setattr__(self, name, value)
                      return
                  _pythoncall_rb_setattr(self._rb_id, name, value)

              def __call__(self, *args, **kwargs):
                  return _pythoncall_rb_raw_call(self._rb_id, args, kwargs)

              def __getitem__(self, key):
                  return _pythoncall_rb_raw_getitem(self._rb_id, key)

              def __setitem__(self, key, value):
                  _pythoncall_rb_raw_setitem(self._rb_id, key, value)

              def __delitem__(self, key):
                  _pythoncall_rb_raw_delitem(self._rb_id, key)

              def __bool__(self):
                  return _pythoncall_rb_raw_bool(self._rb_id)

              def __iter__(self):
                  return _pythoncall_rb_iter(self._rb_id)

              @property
              def _rb_any(self):
                  return _pythoncall_rb_raw_any(self._rb_id)

              def _rb_call_nogil(self, *args, **kwargs):
                  return _pythoncall_rb_raw_call_nogil(self._rb_id, args, kwargs)

          class RubyIteratorValue(RubyAnyValue):
              def __iter__(self):
                  return self

              def __next__(self):
                  return _pythoncall_rb_next(self._rb_id)

          class RubyVectorValue(RubyAnyValue):
              def __bool__(self):
                  return all(dimension != 0 for dimension in self.shape)

              def __getitem__(self, key):
                  return _pythoncall_rb_vector_getitem(self._rb_id, key)

              def __setitem__(self, key, value):
                  _pythoncall_rb_vector_setitem(self._rb_id, key, value)

              def __delitem__(self, key):
                  _pythoncall_rb_vector_delitem(self._rb_id, key)

              def resize(self, size):
                  return _pythoncall_rb_vector_resize(self._rb_id, size)

              def sort(self, reverse=False, key=None):
                  return _pythoncall_rb_vector_sort(self._rb_id, reverse, key)

              def reverse(self):
                  return _pythoncall_rb_vector_reverse(self._rb_id)

              def clear(self):
                  return _pythoncall_rb_vector_clear(self._rb_id)

              def __reversed__(self):
                  return _pythoncall_rb_vector_reversed(self._rb_id)

              def insert(self, index, value):
                  return _pythoncall_rb_vector_insert(self._rb_id, index, value)

              def append(self, value):
                  return _pythoncall_rb_vector_append(self._rb_id, value)

              def extend(self, values):
                  return _pythoncall_rb_vector_extend(self._rb_id, values)

              def pop(self, index=-1):
                  return _pythoncall_rb_vector_pop(self._rb_id, index)

              def remove(self, value):
                  return _pythoncall_rb_vector_remove(self._rb_id, value)

              def index(self, value):
                  return _pythoncall_rb_vector_index(self._rb_id, value)

              def count(self, value):
                  return _pythoncall_rb_vector_count(self._rb_id, value)

              @property
              def shape(self):
                  return tuple(_pythoncall_rb_vector_shape(self._rb_id))

              @property
              def ndim(self):
                  return len(self.shape)

              def copy(self):
                  return _pythoncall_rb_vector_copy(self._rb_id)

              def reshape(self, *shape):
                  shape = list(shape) if len(shape) != 1 else shape[0]
                  return _pythoncall_rb_vector_reshape(self._rb_id, shape)

              def __array__(self, dtype=None, copy=None):
                  import numpy
                  if copy is False:
                      raise ValueError("copy=False is not supported for RubyVectorValue data")
                  values = _pythoncall_rb_vector_nested_list(self._rb_id)
                  return numpy.array(values, dtype=dtype, copy=copy)

              def to_numpy(self, dtype=None, copy=True, order="K"):
                  import numpy
                  if copy is False:
                      raise ValueError("copy=False is not supported for RubyVectorValue data")
                  values = _pythoncall_rb_vector_nested_list(self._rb_id)
                  return numpy.array(values, dtype=dtype, copy=copy, order=order)

          class RubyDictValue(RubyAnyValue):
              _rb_undefined = object()

              def __bool__(self):
                  return bool(len(self))

              def __iter__(self):
                  return _pythoncall_rb_dict_iter(self._rb_id)

              def keys(self):
                  return _pythoncall_rb_dict_keys(self._rb_id)

              def values(self):
                  return _pythoncall_rb_dict_values(self._rb_id)

              def items(self):
                  return _pythoncall_rb_dict_items(self._rb_id)

              def get(self, key, default=None):
                  if key in self:
                      return self[key]
                  return default

              def setdefault(self, key, default=None):
                  if key not in self:
                      self[key] = default
                  return self[key]

              def clear(self):
                  return _pythoncall_rb_dict_clear(self._rb_id)

              def copy(self):
                  return _pythoncall_rb_dict_copy(self._rb_id)

              def pop(self, key, default=_rb_undefined):
                  if key in self:
                      value = self[key]
                      del self[key]
                      return value
                  if default is self._rb_undefined:
                      raise KeyError(key)
                  return default

              def popitem(self):
                  return _pythoncall_rb_dict_popitem(self._rb_id)

              def update(self, other=_rb_undefined, **kwargs):
                  if other is not self._rb_undefined:
                      _pythoncall_rb_dict_update(self._rb_id, other)
                  if kwargs:
                      _pythoncall_rb_dict_update(self._rb_id, kwargs)

          class RubySetValue(RubyAnyValue):
              def __bool__(self):
                  return bool(len(self))

              def add(self, value):
                  return _pythoncall_rb_set_add(self._rb_id, value)

              def discard(self, value):
                  return _pythoncall_rb_set_discard(self._rb_id, value)

              def clear(self):
                  return _pythoncall_rb_set_clear(self._rb_id)

              def copy(self):
                  return set(self)

              def pop(self):
                  return _pythoncall_rb_set_pop(self._rb_id)

              def remove(self, value):
                  return _pythoncall_rb_set_remove(self._rb_id, value)

              def difference(self, other):
                  return set(self).difference(other)

              def intersection(self, other):
                  return set(self).intersection(other)

              def symmetric_difference(self, other):
                  return set(self).symmetric_difference(other)

              def union(self, other):
                  return set(self).union(other)

              def isdisjoint(self, other):
                  return set(self).isdisjoint(other)

              def issubset(self, other):
                  return set(self).issubset(other)

              def issuperset(self, other):
                  return set(self).issuperset(other)

              def difference_update(self, other):
                  return _pythoncall_rb_set_difference_update(self._rb_id, other)

              def intersection_update(self, other):
                  return _pythoncall_rb_set_intersection_update(self._rb_id, other)

              def symmetric_difference_update(self, other):
                  return _pythoncall_rb_set_symmetric_difference_update(self._rb_id, other)

              def update(self, other):
                  return _pythoncall_rb_set_update(self._rb_id, other)

          class RubyModuleValue(RubyAnyValue):
              def seval(self, expr):
                  return _pythoncall_rb_module_seval(self._rb_id, expr)

          class RubyTypeValue(RubyAnyValue):
              def __getitem__(self, key):
                  return _pythoncall_rb_type_getitem(self._rb_id, key)

              def __setitem__(self, key, value):
                  raise TypeError("not supported")

              def __delitem__(self, key):
                  raise TypeError("not supported")

              @property
              def __numpy_dtype__(self):
                  return _pythoncall_rb_type_numpy_dtype(self._rb_id)

          class RubyNumberValue(RubyAnyValue):
              def __bool__(self):
                  return _pythoncall_rb_number_bool(self._rb_id)

              def __pos__(self):
                  return _pythoncall_rb_number_pos(self._rb_id)

              def __neg__(self):
                  return _pythoncall_rb_number_neg(self._rb_id)

              def __abs__(self):
                  return _pythoncall_rb_number_abs(self._rb_id)

              def __invert__(self):
                  return _pythoncall_rb_number_invert(self._rb_id)

              def __add__(self, other):
                  return _pythoncall_rb_number_add(self._rb_id, other)

              def __sub__(self, other):
                  return _pythoncall_rb_number_sub(self._rb_id, other)

              def __mul__(self, other):
                  return _pythoncall_rb_number_mul(self._rb_id, other)

              def __truediv__(self, other):
                  return _pythoncall_rb_number_truediv(self._rb_id, other)

              def __floordiv__(self, other):
                  return _pythoncall_rb_number_floordiv(self._rb_id, other)

              def __mod__(self, other):
                  return _pythoncall_rb_number_mod(self._rb_id, other)

              def __pow__(self, other, modulo=None):
                  return _pythoncall_rb_number_pow(self._rb_id, other, modulo)

              def __lshift__(self, other):
                  return _pythoncall_rb_number_lshift(self._rb_id, other)

              def __rshift__(self, other):
                  return _pythoncall_rb_number_rshift(self._rb_id, other)

              def __and__(self, other):
                  return _pythoncall_rb_number_and(self._rb_id, other)

              def __xor__(self, other):
                  return _pythoncall_rb_number_xor(self._rb_id, other)

              def __or__(self, other):
                  return _pythoncall_rb_number_or(self._rb_id, other)

              def __radd__(self, other):
                  return _pythoncall_rb_number_radd(self._rb_id, other)

              def __rsub__(self, other):
                  return _pythoncall_rb_number_rsub(self._rb_id, other)

              def __rmul__(self, other):
                  return _pythoncall_rb_number_rmul(self._rb_id, other)

              def __rtruediv__(self, other):
                  return _pythoncall_rb_number_rtruediv(self._rb_id, other)

              def __rfloordiv__(self, other):
                  return _pythoncall_rb_number_rfloordiv(self._rb_id, other)

              def __rmod__(self, other):
                  return _pythoncall_rb_number_rmod(self._rb_id, other)

              def __rpow__(self, other, modulo=None):
                  return _pythoncall_rb_number_rpow(self._rb_id, other, modulo)

              def __rlshift__(self, other):
                  return _pythoncall_rb_number_rlshift(self._rb_id, other)

              def __rrshift__(self, other):
                  return _pythoncall_rb_number_rrshift(self._rb_id, other)

              def __rand__(self, other):
                  return _pythoncall_rb_number_rand(self._rb_id, other)

              def __rxor__(self, other):
                  return _pythoncall_rb_number_rxor(self._rb_id, other)

              def __ror__(self, other):
                  return _pythoncall_rb_number_ror(self._rb_id, other)

              def __eq__(self, other):
                  return _pythoncall_rb_number_eq(self._rb_id, other)

              def __ne__(self, other):
                  return _pythoncall_rb_number_ne(self._rb_id, other)

              def __le__(self, other):
                  return _pythoncall_rb_number_le(self._rb_id, other)

              def __lt__(self, other):
                  return _pythoncall_rb_number_lt(self._rb_id, other)

              def __ge__(self, other):
                  return _pythoncall_rb_number_ge(self._rb_id, other)

              def __gt__(self, other):
                  return _pythoncall_rb_number_gt(self._rb_id, other)

          class RubyComplexValue(RubyNumberValue):
              def __complex__(self):
                  return _pythoncall_rb_complex_builtin(self._rb_id)

              @property
              def real(self):
                  return _pythoncall_rb_number_real(self._rb_id)

              @property
              def imag(self):
                  return _pythoncall_rb_number_imag(self._rb_id)

              def conjugate(self):
                  return _pythoncall_rb_number_conjugate(self._rb_id)

          class RubyRealValue(RubyComplexValue):
              def __float__(self):
                  return _pythoncall_rb_real_float(self._rb_id)

              @property
              def real(self):
                  return self

              @property
              def imag(self):
                  return 0

              def conjugate(self):
                  return self

              def __complex__(self):
                  return complex(float(self))

              def __trunc__(self):
                  return _pythoncall_rb_real_trunc(self._rb_id)

              def __floor__(self):
                  return _pythoncall_rb_real_floor(self._rb_id)

              def __ceil__(self):
                  return _pythoncall_rb_real_ceil(self._rb_id)

              def __round__(self, ndigits=None):
                  return _pythoncall_rb_real_round(self._rb_id, ndigits)

          class RubyRationalValue(RubyRealValue):
              @property
              def numerator(self):
                  return _pythoncall_rb_number_numerator(self._rb_id)

              @property
              def denominator(self):
                  return _pythoncall_rb_number_denominator(self._rb_id)

          class RubyIntegerValue(RubyRationalValue):
              def __int__(self):
                  return _pythoncall_rb_integer_int(self._rb_id)

              def __index__(self):
                  return self.__int__()

              @property
              def numerator(self):
                  return self

              @property
              def denominator(self):
                  return 1

          class RubyIOValueBase(RubyAnyValue):
              def close(self):
                  _pythoncall_rb_io_close(self._rb_id)

              @property
              def closed(self):
                  return _pythoncall_rb_io_closed(self._rb_id)

              def fileno(self):
                  return _pythoncall_rb_io_fileno(self._rb_id)

              def flush(self):
                  _pythoncall_rb_io_flush(self._rb_id)

              def isatty(self):
                  return _pythoncall_rb_io_isatty(self._rb_id)

              def readable(self):
                  return _pythoncall_rb_io_readable(self._rb_id)

              def readlines(self, hint=-1):
                  lines = []
                  total = 0
                  while hint < 0 or total < hint:
                      line = self.readline()
                      if line:
                          lines.append(line)
                          total += len(line)
                      else:
                          break
                  return lines

              def seek(self, offset, whence=0):
                  return _pythoncall_rb_io_seek(self._rb_id, offset, whence)

              def seekable(self):
                  return _pythoncall_rb_io_seekable(self._rb_id)

              def tell(self):
                  return _pythoncall_rb_io_tell(self._rb_id)

              def truncate(self, size=None):
                  return _pythoncall_rb_io_truncate(self._rb_id, size)

              def writable(self):
                  return _pythoncall_rb_io_writable(self._rb_id)

              def writelines(self, lines):
                  for line in lines:
                      self.write(line)

              def __enter__(self):
                  return self

              def __exit__(self, t, v, b):
                  self.close()

              def __iter__(self):
                  return self

              def __next__(self):
                  line = self.readline()
                  if line:
                      return line
                  raise StopIteration

          class RubyBinaryIOValue(RubyIOValueBase, _pythoncall_rb_io.RawIOBase):
              def read(self, size=-1):
                  return _pythoncall_rb_io_read(self._rb_id, size, False)

              def readline(self, size=-1):
                  return _pythoncall_rb_io_readline(self._rb_id, size, False)

              def readinto(self, b):
                  return _pythoncall_rb_io_readinto(self._rb_id, b)

              def readinto1(self, b):
                  return self.readinto(b)

              def write(self, b):
                  return _pythoncall_rb_io_write(self._rb_id, b, False)

          class RubyTextIOValue(RubyIOValueBase, _pythoncall_rb_io.TextIOBase):
              def read(self, size=-1):
                  return _pythoncall_rb_io_read(self._rb_id, size, True)

              def readline(self, size=-1):
                  return _pythoncall_rb_io_readline(self._rb_id, size, True)

              def write(self, s):
                  return _pythoncall_rb_io_write(self._rb_id, s, True)

          import collections.abc as _pythoncall_rb_abc
          import numbers as _pythoncall_rb_numbers
          _pythoncall_rb_abc.MutableSequence.register(RubyVectorValue)
          _pythoncall_rb_abc.MutableMapping.register(RubyDictValue)
          _pythoncall_rb_abc.MutableSet.register(RubySetValue)
          _pythoncall_rb_numbers.Number.register(RubyNumberValue)
          _pythoncall_rb_numbers.Complex.register(RubyComplexValue)
          _pythoncall_rb_numbers.Real.register(RubyRealValue)
          _pythoncall_rb_numbers.Rational.register(RubyRationalValue)
          _pythoncall_rb_numbers.Integral.register(RubyIntegerValue)
        PY
        main_dict,
        main_dict
      )

      @base_type = Core.pygetattr(main, "RubyValueBase")
      @any_type = Core.pygetattr(main, "RubyAnyValue")
      @raw_type = Core.pygetattr(main, "RubyRawValue")
      @iterator_type = Core.pygetattr(main, "RubyIteratorValue")
      @vector_type = Core.pygetattr(main, "RubyVectorValue")
      @dict_type = Core.pygetattr(main, "RubyDictValue")
      @set_type = Core.pygetattr(main, "RubySetValue")
      @module_type = Core.pygetattr(main, "RubyModuleValue")
      @type_type = Core.pygetattr(main, "RubyTypeValue")
      @number_type = Core.pygetattr(main, "RubyNumberValue")
      @complex_type = Core.pygetattr(main, "RubyComplexValue")
      @real_type = Core.pygetattr(main, "RubyRealValue")
      @rational_type = Core.pygetattr(main, "RubyRationalValue")
      @integer_type = Core.pygetattr(main, "RubyIntegerValue")
      @binary_io_type = Core.pygetattr(main, "RubyBinaryIOValue")
      @text_io_type = Core.pygetattr(main, "RubyTextIOValue")
    end
  end
end
