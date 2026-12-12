require_relative "test_helper"
require_relative "../lib/kalavara_stash/taxonomy"

module KalavaraStash
  class TaxonomyTest < Minitest::Test
    def setup
      @taxonomy = Taxonomy.new([["Web Development", "Ruby"], ["Web Development", "Ruby"], ["Recipes", "Soups"],
                                ["Unsorted", "To Review"]])
    end

    def test_counts
      assert_equal({ "Ruby" => 2 }, @taxonomy.to_h["Web Development"])
    end

    def test_finds_names_with_small_spelling_differences
      assert_equal "Web Development", @taxonomy.find_category("web-development")
      assert_nil @taxonomy.find_category("Travel")
    end

    def test_split_query
      assert_equal ["Web Development", "ruby"], @taxonomy.split_query("web development ruby")
      assert_equal ["Recipes", ""], @taxonomy.split_query("recipes")
      assert_equal [nil, "unknown"], @taxonomy.split_query("unknown")
    end

    def test_claude_does_not_see_unsorted
      assert_equal({ "Recipes" => ["Soups"], "Web Development" => ["Ruby"] }, @taxonomy.for_claude)
    end
  end
end
