require_relative "../test_helper"
require_relative "../../lib/kalavara_stash/telegram/scope"
require_relative "../../lib/kalavara_stash/users"

module KalavaraStash
  class ScopeTest < Minitest::Test
    def setup
      @users = Users.new(allowed_ids: [1, 2, 3], names: { 1 => "PersonA", 2 => "PersonB", 3 => "PersonB Kumar" })
    end

    # Returns [user id, remaining text]. The sender is user 1.
    def parse(text, **options) = Scope.parse(text, users: @users, user_id: 1, **options)

    def test_default_is_everyone
      assert_equal [nil, "Web Development"], parse("Web Development")
      assert_equal [nil, ""], parse("")
      assert_equal [nil, "me@example.com"], parse("me@example.com")
    end

    def test_scope_words_win_over_the_default
      assert_equal [1, "Food"], parse("Food", default: 1)
      assert_equal [nil, "Food"], parse("Food all", default: 1)
      assert_equal [2, "Food"], parse("Food @PersonB", default: 1)
    end

    def test_mine
      assert_equal [1, ""], parse("mine")
      assert_equal [1, "Web Development Ruby"], parse("Web Development MINE Ruby")
      assert_equal [nil, "minerals"], parse("minerals")
    end

    def test_name
      assert_equal [2, "Web Development"], parse("Web Development @personb")
      assert_equal [2, "Web Development"], parse("@PersonB Web Development")
    end

    def test_name_with_a_space
      assert_equal [3, "Food Soups"], parse("Food @personb kumar Soups")
    end

    def test_unknown_name_lists_the_known_ones
      error = assert_raises(Scope::Error) { parse("Food @Binu") }
      assert_equal "I don't know @Binu. Known names: @PersonA, @PersonB, @PersonB Kumar", error.message
    end

    def test_both_is_a_scope_word_only_in_tailored_mode
      assert_equal [nil, "Food both"], parse("Food both")
      assert_equal [1, "Food both"], parse("Food both", default: 1)
      @users = Users.new(allowed_ids: [1, 2], names: { 1 => "Person A", 2 => "Person B" }, tailored: true)
      assert_equal [nil, "Food"], parse("Food Both", default: 1)
      assert_equal [nil, "Food"], parse("Food all", default: 1)
      assert_equal [1, "Food"], parse("Food mine")
      assert_equal [2, "Food"], parse("Food @person b")
    end

    def test_switch
      users = Users.new(allowed_ids: [1, 2], names: { 1 => "Person A", 2 => "Person B" }, tailored: true)
      # [what is shown, switch of, on] => what is shown then
      { [nil, 1, false] => 2, [nil, 2, false] => 1, # one off: the other one stays
        [1, 2, true] => nil, [2, 1, true] => nil,   # both on
        [1, 1, false] => nil, [2, 2, false] => nil, # both off
        [nil, 1, true] => nil, [1, 1, true] => 1, [2, 1, false] => 2 }.each do |(whose, id, on), result| # no change
        assert_equal [result], [Scope.switch(whose, id, users: users, on: on)], [whose, id, on].inspect
      end
    end

    def test_two_people_with_the_same_name
      @users = Users.new(allowed_ids: [1, 2], names: { 1 => "PersonB", 2 => "personb" })
      assert_includes assert_raises(Scope::Error) { parse("@PersonB") }.message, "More than one person"
    end
  end
end
