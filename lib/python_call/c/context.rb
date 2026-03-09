# frozen_string_literal: true

require "open3"
require "rubygems/version"

module PythonCall
  module C
    class Context
      include Singleton

      attr_reader :executable_path, :library_path, :version_string, :version, :handle

      def initialize
        @initialized = false
        @preinitialized = false
        @handle = nil
      end

      def initialized?
        @initialized
      end

      def init!(executable: nil, library_path: nil)
        return self if @initialized

        @executable_path = resolve_executable_path(executable)
        @library_path = resolve_library_path(library_path)
        @handle = Fiddle.dlopen(@library_path)

        API.load!(@handle)

        @preinitialized = API.call(:Py_IsInitialized) != 0
        unless @preinitialized
          API.call(:Py_InitializeEx, 0)
          at_exit { finalize! }
        end

        @version_string = API.pointer_to_string(API.call(:Py_GetVersion))
        @version = parse_version(@version_string)
        ensure_supported_python_version!

        @initialized = true
        self
      end

      def finalize!
        return unless @initialized
        return if @preinitialized

        begin
          PythonCall::PyGC.drain! if defined?(PythonCall::PyGC)
          API.call(:Py_FinalizeEx)
        rescue StandardError
          # Best-effort shutdown; interpreter may already be torn down.
        ensure
          @initialized = false
        end
      end

      private

      def resolve_executable_path(raw)
        # PythonCall.jl supports many selector tokens (`@CondaPkg`, `@PyCall`, `@venv`).
        # For the Ruby bootstrap we intentionally start with explicit executables only.
        candidate = normalize_executable_arg(raw)
        return candidate if candidate

        %w[python3 python].each do |name|
          path = which(name)
          return path if path
        end

        raise "Unable to find a Python executable (tried python3, python)"
      end

      def normalize_executable_arg(raw)
        return nil if raw.nil? || raw.empty?

        if File.executable?(raw)
          return File.expand_path(raw)
        end

        if raw.include?(File::SEPARATOR)
          expanded = File.expand_path(raw)
          return expanded if File.executable?(expanded)
          raise "Python executable #{expanded.inspect} is not executable"
        end

        which(raw)
      end

      def resolve_library_path(raw)
        return raw if raw && !raw.empty?

        script = File.expand_path("find_libpython.py", __dir__)
        cmd = [@executable_path, script, "--list-all"]
        stdout, stderr, status = Open3.capture3(*cmd)
        unless status.success?
          raise "find_libpython.py failed: #{stderr.strip}"
        end

        candidates = stdout.lines.map(&:strip).reject(&:empty?)
        raise "No libpython candidates reported by #{script}" if candidates.empty?

        candidates.each do |candidate|
          begin
            Fiddle.dlopen(candidate)
            return candidate
          rescue Fiddle::DLError
            next
          end
        end

        raise "Unable to dlopen any libpython candidate (#{candidates.join(", ")})"
      end

      def ensure_supported_python_version!
        version = @version_string.to_s[/\A\d+\.\d+\.\d+/]
        return unless version

        major, minor, _patch = version.split(".").map(&:to_i)
        # Match PythonCall.jl's current support floor.
        if major != 3 || minor < 10
          raise "PythonCall.rb currently supports Python 3.10+; found #{@version_string.inspect}"
        end
      end

      def which(name)
        ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
          next if dir.nil? || dir.empty?

          path = File.join(dir, name)
          return path if File.file?(path) && File.executable?(path)
        end
        nil
      end

      def parse_version(raw)
        version = raw.to_s[/\A\d+\.\d+\.\d+/]
        return nil if version.nil?

        Gem::Version.new(version)
      end
    end
  end
end
