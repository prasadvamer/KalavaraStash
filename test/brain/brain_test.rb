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
                        ["Rule", "Anime belongs to Movies"], ["Rule", "Tea is a drink"])
      text = brain.for_ai("A new thriller, one of the best movies. Thrillers!")
      assert_includes text, "- Movies: Films and series."
      assert_includes text, "- Recipes: Food to cook."
      assert_includes text, "- Anime belongs to Movies"
      refute_includes text, "Tea is a drink"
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

    def sent_rules(brain, text) = brain.rules_text(text).scan(/^- (.+)/).flatten

    def test_at_most_ten_rules_that_fit_best
      brain = new_brain(["Rule", "Green tea from Japan"], *(1..15).map { |n| ["Rule", "Tea rule #{n}"] }, ["Rule", "Coffee"])
      assert_equal ["Green tea from Japan", *(7..15).map { |n| "Tea rule #{n}" }], sent_rules(brain, "green tea")
      assert_equal "", brain.rules_text("a car")
    end

    def test_rules_with_always_are_for_every_link
      brain = new_brain(*(1..12).map { |n| ["Rule", "Always #{n}", "", :always] }, ["Rule", "Tea"])
      assert_equal (3..12).map { |n| "Always #{n}" }, sent_rules(brain, "a car")
      assert_equal 11, sent_rules(brain, "tea").size
      assert_includes brain.report.last.last, "12 rules"
    end

    def test_the_same_rule_goes_only_once
      brain = new_brain(["Rule", "Tea is a drink"], ["Rule", "Tea is food"], ["Rule", "tea  is a Drink"])
      assert_equal ["Tea is food", "tea  is a Drink"], sent_rules(brain, "tea") # the later one counts
      brain = new_brain(["Rule", "No tips", "", :always], ["Rule", "No tips"])
      assert_equal ["No tips"], sent_rules(brain, "a car")
    end

    def test_two_capital_letters_are_a_word
      brain = new_brain(["Rule", "AI goes to Technology"], ["Rule", "What is it"])
      assert_equal ["AI goes to Technology"], sent_rules(brain, "New AI model, IS it good?")
      assert_empty sent_rules(brain, "ai")
    end

    def test_at_most_twenty_short_guides
      rows = (1..25).map { |n| ["Category", "Branch#{n}", "about #{n == 25 ? 'tea' : 'cars'}"] }
      names = new_brain(*rows).overview("tea").scan(/^- (\S+):/).flatten
      assert_equal [*(1..19).map { |n| "Branch#{n}" }, "Branch25"], names
    end

    def test_the_active_prompt
      brain = new_brain(["Prompt", "v1", "old"], ["Prompt", "v2", "new", :active])
      assert_equal ["new", "v2"], [brain.filing_prompt, brain.prompt_name]
      assert_equal "", brain.for_ai("new") # it is not a guide or a rule
      assert_equal %i[info info], brain.report.map(&:first)
    end

    def test_the_built_in_prompt_when_there_is_no_good_one
      { [["Prompt", "v1", "a"]] => "no prompt", [["Prompt", "v1", " \n", :active]] => "is empty",
        [["Prompt", "v1", "a", :active], ["Prompt", "v2", "b", :active]] => "more than one" }.each do |rows, reason|
        brain = new_brain(*rows)
        assert_nil brain.filing_prompt
        assert_includes brain.prompt_name, reason
        assert_includes brain.report, [:warn, "Brain: prompt: #{brain.prompt_name}"]
      end
      assert_equal [nil, nil], [new_brain.filing_prompt, new_brain.prompt_name]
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
      store = FakeBrainStore.new(["Category", "Old > Branch", "about tea"], ["Rule", "No tea tips"])
      brain = Brain.new(store: store, taxonomy: Taxonomy.new([%w[Drinks Tea]])).tap(&:reload)
      text = brain.for_ai("tea")
      refute_includes text, "about tea"
      assert_includes text, "No tea tips"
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
