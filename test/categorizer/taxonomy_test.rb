require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/categorizer/taxonomy"

module KalavaraStash
  class TaxonomyTest < Minitest::Test
    def setup
      @taxonomy = Taxonomy.new([["Web Development", "Ruby"], ["Web Development", "Ruby"], ["Recipes", "Soups"],
                                ["Unsorted", "To Review"]])
    end

    def test_counts
      assert_equal({ "Ruby" => 2 }, @taxonomy.to_h["Web Development"])
    end

    def test_remove_drops_what_is_empty
      @taxonomy.remove("Web Development", "Ruby")
      assert_equal({ "Ruby" => 1 }, @taxonomy.to_h["Web Development"])
      @taxonomy.remove("Web Development", "Ruby")
      assert_nil @taxonomy.find_category("Web Development")

      @taxonomy.add("Recipes", "Cakes")
      @taxonomy.remove("Recipes", "Soups")
      assert_equal({ "Recipes" => ["Cakes"] }, @taxonomy.for_ai)
    end

    def test_remove_ignores_unknown_names
      @taxonomy.remove("Travel", "Kerala")
      @taxonomy.remove("Recipes", nil)
      assert_equal 3, @taxonomy.size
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

    def test_ai_does_not_see_unsorted
      assert_equal({ "Recipes" => ["Soups"], "Web Development" => ["Ruby"] }, @taxonomy.for_ai)
    end
  end
end
