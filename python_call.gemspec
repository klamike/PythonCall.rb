# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "python_call"
  spec.version = File.read(File.expand_path("lib/python_call/version.rb", __dir__))[ /VERSION\s*=\s*"([^"]+)"/, 1 ]
  spec.authors = ["PythonCall.rb contributors"]
  spec.email = ["devnull@example.com"]

  spec.summary = "Call Python from Ruby with PythonCall.jl-inspired semantics"
  spec.description = "Experimental PythonCall.rb runtime with explicit conversion and wrapper-first mutable semantics."
  spec.homepage = "https://example.com/python_call"
  spec.license = "MIT"

  spec.required_ruby_version = ">= 2.6"

  spec.files = Dir.chdir(__dir__) do
    Dir.glob("{lib,spec}/**/*") + ["README.md", "python_call.gemspec", "Gemfile"]
  end

  spec.require_paths = ["lib"]
end
