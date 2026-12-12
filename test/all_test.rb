# Runs every test: docker compose run --rm kalavarastash ruby test/all_test.rb
Dir[File.join(__dir__, "**", "*_test.rb")].sort.each { |file| require file unless file == __FILE__ }
