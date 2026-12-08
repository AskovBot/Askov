$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
$LOAD_PATH.unshift File.expand_path("..", __dir__)

require_relative "test_helper"

Dir[File.expand_path("*_test.rb", __dir__)].sort.each do |file|
  require file
end
