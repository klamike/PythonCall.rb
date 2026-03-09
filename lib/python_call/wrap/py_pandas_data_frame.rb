# frozen_string_literal: true

module PythonCall
  module Wrap
    class PyPandasDataFrame < PyTable
      def shape
        [row_count, column_count]
      end

      def row_count
        data_shape.fetch(0, 0)
      end

      def column_count
        column_names.length
      end

      def index_name
        index = Core.pygetattr(@py, "index")
        name = Core.pygetattr(index, "name")
        return nil if name.is_a?(Core::Py) && PythonCall.pyis(name, PythonCall.pybuiltins.None)

        PythonCall.pyconvert(String, name)
      ensure
        Core.pydel!(index) if defined?(index) && index.is_a?(Core::Py)
        Core.pydel!(name) if defined?(name) && name.is_a?(Core::Py)
      end

      def column_names(include_index: true)
        names = []
        idx_name = index_name
        names << idx_name if include_index && !idx_name.nil?
        names.concat(raw_column_names)
        dedupe_column_names(names)
      end
      alias columns column_names

      def to_columns(types: {}, include_index: true)
        requested_types = normalize_requested_types(types)
        names = []
        values = []

        idx_name = index_name
        if include_index && !idx_name.nil?
          index = Core.pygetattr(@py, "index")
          names << idx_name
          values << Core.pygetattr(index, "values")
        end

        iloc = Core.pygetattr(@py, "iloc")
        raw_column_names.each_with_index do |name, position|
          names << name
          column = Core.pygetitem(
            iloc,
            PythonCall.pytuple(PythonCall.pyslice(nil, nil, nil), position)
          )
          values << Core.pygetattr(column, "values")
        ensure
          Core.pydel!(column) if defined?(column) && column.is_a?(Core::Py)
        end

        deduped = dedupe_column_names(names)
        deduped.zip(values).each_with_object({}) do |(name, pyvalues), out|
          out[name] =
            if requested_types.key?(name)
              PythonCall.pyconvert(PythonCall.pyarrayof(requested_types.fetch(name)), pyvalues)
            else
              materialize_default_column(pyvalues)
            end
        end
      ensure
        Core.pydel!(index) if defined?(index) && index.is_a?(Core::Py)
        Core.pydel!(iloc) if defined?(iloc) && iloc.is_a?(Core::Py)
        values&.each do |value|
          Core.pydel!(value) if value.is_a?(Core::Py)
        end
      end
      alias to_h to_columns

      def to_a
        records = Core.pycall(Core.pygetattr(@py, "to_dict"), "records")
        PythonCall.pyconvert(
          PythonCall.pyarrayof(PythonCall.pyhashof(String, Object)),
          records
        )
      end

      def inspect
        "#{row_count}x#{column_count} PyPandasDataFrame(columns=#{column_names.inspect})"
      end

      private

      def raw_column_names
        cols = Core.pygetattr(@py, "columns")
        values = Core.pycall(Core.pygetattr(cols, "tolist"))
        PythonCall.pyconvert(PythonCall.pyarrayof(String), values)
      ensure
        Core.pydel!(cols) if defined?(cols) && cols.is_a?(Core::Py)
        Core.pydel!(values) if defined?(values) && values.is_a?(Core::Py)
      end

      def dedupe_column_names(names)
        counts = Hash.new(0)
        names.map do |name|
          counts[name] += 1
          counts[name] == 1 ? name : "#{name}_#{counts[name]}"
        end
      end

      def normalize_requested_types(types)
        types.each_with_object({}) do |(key, value), out|
          out[key.to_s] = value
        end
      end

      def data_shape
        raw = Core.pygetattr(@py, "shape")
        PythonCall.pyconvert(Array, raw).map { |value| Integer(value) }
      ensure
        Core.pydel!(raw) if defined?(raw) && raw.is_a?(Core::Py)
      end

      def materialize_default_column(pyvalues)
        column = PythonCall.pyconvert(Array, pyvalues)
        return column unless column.all? { |value| value.is_a?(Core::Py) }

        hostified = column.map { |value| PythonCall.pyconvert(Object, value) }
        return hostified unless heterogeneous_column?(hostified)

        hostified.map do |value|
          if value.nil?
            PythonCall::MISSING
          elsif value.is_a?(Float) && value.nan?
            PythonCall::MISSING
          else
            value
          end
        end
      end

      def heterogeneous_column?(column)
        classes = column.each_with_object([]) do |value, out|
          klass = value.nil? ? NilClass : value.class
          out << klass unless out.include?(klass)
        end
        classes.length > 1 || classes.include?(NilClass)
      end
    end
  end
end
