# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))

candidate_python = File.join(Dir.home, "miniforge3", "bin", "python")
if ENV["PYTHONCALL_EXE"].to_s.empty? && File.executable?(candidate_python)
  ENV["PYTHONCALL_EXE"] = candidate_python
end

require "python_call"

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.expect_with :rspec do |c|
    c.syntax = :expect
  end
end
