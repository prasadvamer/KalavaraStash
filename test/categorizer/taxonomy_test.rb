require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/categorizer/taxonomy"

module KalavaraStash
  class TaxonomyTest < Minitest::Test
    AI = %w[Technology AI].freeze

    def setup
      @taxonomy = Taxonomy.new([[*AI, "Agents", "Claude Skills"], [*AI, "Agents"], [*AI, "Agents"], AI,
                                ["Technology", "Web Development", "Ruby"], %w[Recipes Soups], ["Travel"], ["Unsorted", "To Review"], []])
    end

    def test_counts_at_every_level
      assert_equal 4, @taxonomy.size
      assert_equal({ "Recipes" => 1, "Technology" => 5, "Travel" => 1, "Unsorted" => 1 }, @taxonomy.children([]))
      assert_equal({ "AI" => 4, "Web Development" => 1 }, @taxonomy.children(["Technology"]))
      assert_equal({ "Agents" => 3 }, @taxonomy.children(AI))
      assert_empty @taxonomy.children(["Travel"])
      assert_equal [4, 1], [@taxonomy.total(AI), @taxonomy.direct(AI)]
      assert_equal [3, 2, 0], [["Technology"], AI, ["Travel"]].map { |path| @taxonomy.depth_below(path) }
      assert @taxonomy.branch?(["Technology"]) # no link is directly there
      refute @taxonomy.branch?([])
    end

    def test_the_ai_sees_a_tree_without_unsorted
      assert_equal <<~TREE.chomp, @taxonomy.for_ai
        Recipes
          Soups (1)
        Technology
          AI (1)
            Agents (2)
              Claude Skills (1)
          Web Development
            Ruby (1)
        Travel (1)
      TREE
      assert_equal "", Taxonomy.new.for_ai
    end

    def test_remove_drops_what_is_empty
      @taxonomy.remove(%w[Recipes Soups])
      refute @taxonomy.branch?(["Recipes"])
      @taxonomy.remove(AI) # the deeper links stay
      assert_equal 3, @taxonomy.total(AI)
      @taxonomy.remove(%w[Unknown Path])
      @taxonomy.remove([])
      assert_equal 3, @taxonomy.size
    end

    def test_rename_moves_everything_below
      @taxonomy.rename(AI, ["Science", "Machine Learning"])
      assert_equal({ "Agents" => 3 }, @taxonomy.children(["Science", "Machine Learning"]))
      refute @taxonomy.branch?(AI)
      @taxonomy.rename(["Unknown"], ["Travel"])
      assert_equal 1, @taxonomy.total(["Travel"])
    end

    def test_rename_into_an_existing_branch_and_one_level_up
      @taxonomy.add(%w[Science Agents])
      @taxonomy.rename(AI, ["Science"])
      assert_equal({ "Agents" => 4 }, @taxonomy.children(["Science"]))
      @taxonomy.rename(%w[Science Agents], ["Science"])
      assert_equal 4, @taxonomy.direct(["Science"])
      assert_equal({ "Claude Skills" => 1 }, @taxonomy.children(["Science"]))
    end

    def test_a_copy_is_independent
      copy = @taxonomy.copy
      copy.remove(["Travel"])
      assert @taxonomy.branch?(["Travel"])
      assert_equal 3, copy.size
    end

    def test_resolve_uses_the_spelling_at_every_level
      assert_equal [*AI, "Agents", "New Thing"], @taxonomy.resolve(["technology", "a.i.", "AGENTS", "New Thing"])
      assert_equal %w[Movies AI], @taxonomy.resolve(%w[Movies AI])
    end

    def test_similar_names_that_are_different
      refute Taxonomy.same?("C++", "C#")
      refute Taxonomy.same?("C", "C++")
      assert Taxonomy.same?("Food & Drinks", "food and drinks")
    end

    def test_split_query
      { "ai agents" => [[*AI, "Agents"], ""], "agents claude skills" => [[*AI, "Agents", "Claude Skills"], ""],
        "Technology > AI" => [AI, ""], "web development ruby" => [["Technology", "Web Development", "Ruby"], ""],
        "recipes cakes" => [["Recipes"], "cakes"], "unknown" => [nil, "unknown"], ">" => [nil, ">"] }
        .each { |text, expected| assert_equal expected, @taxonomy.split_query(text), text }
    end

    def test_a_main_category_wins_over_a_deeper_one
      @taxonomy.add(%w[Books Travel])
      assert_equal [["Travel"], ""], @taxonomy.split_query("travel")
    end

    def test_two_threads
      2.times.map { |name| Thread.new { 500.times { @taxonomy.add(["T", name.to_s]); @taxonomy.for_ai } } }.each(&:join)
      assert_equal 1000, @taxonomy.total(["T"])
    end
  end
end
