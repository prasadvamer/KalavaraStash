require_relative "test_helper"
require_relative "../lib/kalavara_stash/notion/notion_store"
require_relative "../lib/kalavara_stash/users"

module KalavaraStash
  class UsersTest < Minitest::Test
    def test_reads_the_settings
      users = Users.from_settings("ALLOWED_USER_IDS" => "111, 222,", "USER_NAMES" => "111:PersonA, 222: PersonB Kumar ,broken")
      assert_equal 111, users.owner_id
      assert_equal ["PersonA", "PersonB Kumar"], users.allowed_names
      assert users.allowed?(222)
      refute users.allowed?(333)
    end

    def test_settings_can_be_empty
      users = Users.from_settings({})
      assert_nil users.owner_id
      assert_empty users.known_names
    end

    def test_telegram_name_is_used_only_without_a_configured_name
      users = Users.new(allowed_ids: [1, 2, 3], names: { 1 => "PersonA" })
      users.seen(1, "PK")
      users.seen(2, "PersonB")
      assert_equal ["PersonA", "PersonB", "User 3"], users.allowed_names
    end

    def test_learns_names_from_saved_links
      users = Users.new(allowed_ids: [1])
      users.learn([NotionStore::Item.new(saved_by: "New", saved_by_id: 2),
                   NotionStore::Item.new(saved_by: "Old", saved_by_id: 2),
                   NotionStore::Item.new(saved_by: nil, saved_by_id: 1)])
      assert_equal [2], users.ids_named("new")
      assert_equal ["User 1"], users.allowed_names # somebody who was removed is not listed
    end

    def tailored(ids, names) = Users.from_settings({ "ALLOWED_USER_IDS" => ids, "USER_NAMES" => names }, true)

    def test_tailored
      users = tailored("111,222", "111:Person A,222:Person B")
      assert users.tailored?
      assert users.two?
      refute Users.new(allowed_ids: [1, 2]).two? # only in tailored mode
      assert_equal "Person A & Person B", users.all_names
      assert_equal ["Person B"], users.other_names(111)
      assert_equal ["Person A"], users.other_names(222)
      users.learn([NotionStore::Item.new(saved_by: "Old user", saved_by_id: 333)])
      assert_equal ["Person A", "Person B"], users.known_names # only these two
      refute Users.from_settings({}).tailored?
    end

    def test_tailored_for_three
      users = tailored("111,222,333", "111:Person A,222:Person B,333:Person C")
      refute users.two?
      assert_equal "Person A, Person B & Person C", users.all_names
      assert_equal ["Person A", "Person C"], users.other_names(222)
    end

    def test_tailored_mode_needs_two_or_more_people_with_different_names
      both = "111:Person A,222:Person B"
      ["", "111", "111,111"].each do |ids|
        assert_includes assert_raises(Users::Error, ids) { tailored(ids, both) }.message, "two or more ids"
      end
      ["", "111:Person A", "111:Person A,222:", "111:Person A,333:Person B"].each do |names|
        error = assert_raises(Users::Error, names) { tailored("111,222", names) }
        assert_includes error.message, "a name in USER_NAMES for every id"
        refute_match(/Person|111|222/, error.message)
      end
      assert_includes assert_raises(Users::Error) { tailored("111,222", "111:Person,222:person") }.message, "a different name for each"
      assert_raises(Users::Error) { tailored("111,222,333", both) } # the third has no name
    end
  end
end
