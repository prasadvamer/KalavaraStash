require_relative "test_helper"
require "tempfile"
require_relative "../lib/kalavara_stash/features"

module KalavaraStash
  class FeaturesTest < Minitest::Test
    def load(text, env: {})
      Tempfile.create("features") do |file|
        file.write(text)
        file.close
        Features.load(file.path, env: env)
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

    def test_when_to_search
      features = load("web_search_new_links: always\nweb_search_reclassify: when_needed")
      assert_equal({ new_links: "always", reclassify: "when_needed" }, features.web_search_modes)
      assert_empty features.warnings
      assert_equal({ new_links: "when_needed", reclassify: "never" }, load("").web_search_modes)
      assert_empty load("").warnings

      features = load("web_search_reclassify: sometimes")
      assert_equal "never", features.web_search_modes[:reclassify]
      assert_equal ["web_search_reclassify in features.yml must be one of: never, when_needed, always. Using never."], features.warnings
    end

    def test_the_environment_wins_over_the_file
      file = "web_search_new_links: never\nweb_search_reclassify: when_needed"
      modes = ->(env) { load(file, env: env).web_search_modes.values }
      assert_equal %w[never always], modes.call("WEB_SEARCH_RECLASSIFY" => " Always ")
      assert_equal %w[when_needed when_needed], modes.call("WEB_SEARCH_NEW_LINKS" => "when_needed")
      assert_equal %w[never when_needed], modes.call("WEB_SEARCH_NEW_LINKS" => "", "WEB_SEARCH_RECLASSIFY" => " ")
      assert_equal "always", load("", env: { "WEB_SEARCH_RECLASSIFY" => "always" }).web_search_modes[:reclassify]

      features = load(file, env: { "WEB_SEARCH_RECLASSIFY" => "yes" })
      assert_equal %w[never when_needed], features.web_search_modes.values
      assert_equal ["WEB_SEARCH_RECLASSIFY must be one of: never, when_needed, always. Using when_needed."], features.warnings
    end

    def test_every_setting_can_come_from_the_environment
      file = Features::SETTINGS.keys.zip([false, 1, false, false, "never", "never", false, 5, 6, 7]).map { |name, value| "#{name}: #{value}" }.join("\n")
      env = { "TEST_REVISIT_BUTTON" => "true", "TEST_REVISIT_MINUTES" => "2", "TAILORED_MODE" => "TRUE", "WEB_SEARCH" => " true ",
              "WEB_SEARCH_NEW_LINKS" => "always", "WEB_SEARCH_RECLASSIFY" => "always", "AUTO_DELETE" => "true",
              "KEEP_ERROR_SECONDS" => "15", "KEEP_RESULT_SECONDS" => "16", "KEEP_LIST_SECONDS" => "17" }
      values = lambda do |features|
        [features.test_revisit_button?, features.test_revisit_minutes, features.tailored_mode?, features.web_search?,
         *features.web_search_modes.values, features.auto_delete?, *features.keep_seconds.values]
      end
      assert_equal Features::SETTINGS.keys.map(&:upcase), env.keys
      assert_equal [false, 1, false, false, "never", "never", false, 5, 6, 7], values.call(load(file, env: env.transform_values { "" }))
      assert_equal [true, 2, true, true, "always", "always", true, 15, 16, 17], values.call(load(file, env: env))
      assert_empty load(file, env: env).warnings
    end

    def test_the_environment_can_turn_a_feature_off
      refute load("auto_delete: true", env: { "AUTO_DELETE" => "false" }).auto_delete?
    end

    def test_a_wrong_variable_leaves_the_file_in_charge
      features = load("auto_delete: true\nkeep_list_seconds: 90", env: { "AUTO_DELETE" => "yes", "KEEP_LIST_SECONDS" => "0" })
      assert_equal [true, 90], [features.auto_delete?, features.keep_seconds[:list]]
      assert_equal ["AUTO_DELETE must be true or false. Using true.",
                    "KEEP_LIST_SECONDS must be a whole number from 1 to 169200. Using 90."], features.warnings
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
      assert_empty Features.load.warnings
    end
  end
end
