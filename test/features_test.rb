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

    def test_a_broken_file_is_explained
      ["test_revisit_button: [", "just text"].each { |text| assert_raises(Features::Error, text) { load(text) } }
    end

    def test_the_real_file_can_be_read
      assert_path_exists Features::FILE
      assert_includes [true, false], Features.load.test_revisit_button?
    end
  end
end
