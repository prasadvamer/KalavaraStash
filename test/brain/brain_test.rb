require_relative "../test_helper"
require_relative "brain_fakes"

module KalavaraStash
  class BrainTest < Minitest::Test
    def new_brain(*rows)
      @store = FakeBrainStore.new(*rows)
      names = rows.select { |row| row.first == "Category" }.map { |row| Taxonomy.path(row[1]) }
      Brain.new(store: @store, taxonomy: Taxonomy.new(names)).tap(&:reload)
    end

    def test_an_empty_brain_says_nothing
      assert_equal "", new_brain.for_ai("appam")
    end

    def test_full_guides_only_for_the_categories_that_fit
      brain = new_brain(["Category", "Movies", "Films and series.\nTypes: Thrillers, Dramas"],
                        ["Category", "Recipes", "Food to cook.\nTypes: Breakfasts"],
                        ["Rule", "Anime belongs to Movies"])
      text = brain.for_ai("A new thriller, one of the best movies. Thrillers!")
      assert_includes text, "- Movies: Films and series."
      assert_includes text, "- Recipes: Food to cook."
      assert_includes text, "- Anime belongs to Movies"
      assert_includes text, "Types: Thrillers"
      refute_includes text, "Types: Breakfasts"
    end

    def test_at_most_three_full_guides_best_first
      brain = new_brain(*%w[A1 B1 C1 D1].map { |name| ["Category", name, "about tea\nguide of #{name}"] },
                        ["Category", "Tea", "drinks\nguide of Tea"])
      names = brain.for_ai("tea").scan(/^guide of (\S+)/).flatten
      assert_equal 3, names.size
      assert_equal "Tea", names.first # a word in the name counts more
    end

    def test_malayalam_words
      brain = new_brain(["Category", "Recipes", "Food, അപ്പം\nall about it"])
      assert_includes brain.for_ai("അപ്പം ഉണ്ടാക്കാം"), "all about it"
    end

    def test_guide_is_replaced_not_added
      brain = new_brain
      brain.save_guide(["Movies"], "one")
      brain.save_guide(["Movies"], "two")
      assert_equal({ "Movies" => "two" }, @store.to_h)
      assert_equal ["two"], brain.guides.map(&:guide)
    end

    def test_changes_made_in_notion_are_seen
      brain = new_brain(["Category", "Movies", "old"])
      @store.update_guide("1", "written by hand")
      assert_equal "written by hand", brain.current_guide(["Movies"])
      @store.trash("1")
      assert_equal "", brain.current_guide(["Movies"])
      brain.save_guide(["Movies"], "new") # a new row, the old one is gone
      assert_equal({ "Movies" => "new" }, @store.to_h)
    end

    def test_the_ai_sees_no_guides_of_branches_that_are_gone
      store = FakeBrainStore.new(["Category", "Old > Branch", "about tea"], ["Rule", "No tips"])
      brain = Brain.new(store: store, taxonomy: Taxonomy.new([%w[Drinks Tea]])).tap(&:reload)
      text = brain.for_ai("tea")
      refute_includes text, "about tea"
      assert_includes text, "No tips"
    end

    def test_move_and_merge
      brain = new_brain(["Category", "Films", "f"], ["Category", "Movies", "m"])
      brain.move(["Films"], ["Cinema"])
      assert_equal({ "Cinema" => "f", "Movies" => "m" }, @store.to_h)
      brain.move(["Cinema"], ["Movies"])
      assert_equal({ "Movies" => "m\nf" }, @store.to_h)
      assert_equal ["Movies"], brain.guides.map(&:name)
      brain.move(["Unknown"], ["Movies"])
    end

    def test_moving_a_branch_moves_the_guides_below_it
      brain = new_brain(["Category", "Tech > AI", "a"], ["Category", "Tech > Web", "w"], ["Category", "Technology > AI", "t"])
      brain.move(["Tech"], ["Technology"])
      assert_equal({ "Technology > AI" => "t\na", "Technology > Web" => "w" }, @store.to_h)
      brain.move(%w[Technology Web], %w[Technology AI Web]) # a guide covers 2 levels
      assert_equal ["Technology > AI"], @store.to_h.keys
    end
  end
end
