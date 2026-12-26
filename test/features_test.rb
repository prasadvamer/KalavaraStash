require_relative "test_helper"
require "tempfile"
require_relative "../lib/kalavara_stash/features"

module KalavaraStash
  class FeaturesTest < Minitest::Test
    def load(text)
      Tempfile.create("features") do |file|
        file.write(text)
        file.close
        Features.load(file.path)
      end
    end

    def test_on_and_off
      assert load("test_revisit_button: true").test_revisit_button?
      refute load("test_revisit_button: false").test_revisit_button?
    end

    def test_missing_means_off
      refute Features.load("/does/not/exist.yml").test_revisit_button?
      ["", "# only a comment", "other: true", "test_revisit_button:", "test_revisit_button: maybe"].each do |text|
        refute load(text).test_revisit_button?, text
      end
    end

    def test_tailored_mode_is_off_unless_turned_on
      assert load("tailored_mode: true").tailored_mode?
      refute Features.load("/does/not/exist.yml").tailored_mode?
      ["", "tailored_mode:", "tailored_mode: false", "tailored_mode: maybe"].each { |text| refute load(text).tailored_mode?, text }
    end

    def test_web_search
      assert load("web_search: true").web_search?
      ["", "web_search: false", "web_search: maybe"].each { |text| refute load(text).web_search?, text }
    end

    def test_minutes
      assert_equal 3, load("test_revisit_minutes: 3").test_revisit_minutes
      assert_equal 1, Features.load("/does/not/exist.yml").test_revisit_minutes
      ["", "test_revisit_minutes:", "test_revisit_minutes: 0", "test_revisit_minutes: -2",
       "test_revisit_minutes: 1.5", "test_revisit_minutes: soon"].each do |text|
        assert_equal 1, load(text).test_revisit_minutes, text
      end
    end

    def test_auto_delete_is_off_unless_turned_on
      assert load("auto_delete: true").auto_delete?
      ["", "auto_delete:", "auto_delete: false", "auto_delete: maybe"].each { |text| refute load(text).auto_delete?, text }
    end

    def test_keep_seconds
      features = load("keep_error_seconds: 5\nkeep_result_seconds: 6\nkeep_list_seconds: 169200")
      assert_equal({ error: 5, result: 6, list: 169_200 }, features.keep_seconds)
      assert_empty features.warnings
    end

    def test_missing_keep_seconds_are_the_defaults
      ["", "keep_error_seconds:"].each do |text|
        assert_equal({ error: 20, result: 60, list: 120 }, load(text).keep_seconds, text)
        assert_empty load(text).warnings, text
      end
    end

    def test_wrong_keep_seconds_are_the_defaults_with_a_warning
      %w[0 -5 1.5 soon 169201].each do |value|
        features = load("keep_result_seconds: #{value}\nkeep_list_seconds: 9")
        assert_equal({ error: 20, result: 60, list: 9 }, features.keep_seconds, value)
        assert_equal ["keep_result_seconds in features.yml must be a whole number from 1 to 169200. Using 60."], features.warnings, value
      end
    end

    def test_a_broken_file_is_explained
      ["test_revisit_button: [", "just text"].each { |text| assert_raises(Features::Error, text) { load(text) } }
    end

    def test_the_real_file_can_be_read
      assert_path_exists Features::FILE
      assert_includes [true, false], Features.load.test_revisit_button?
    end
  end
end
