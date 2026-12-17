defmodule Medoru.AccountsAiEnabledTest do
  use Medoru.DataCase

  alias Medoru.Accounts
  alias Medoru.Accounts.UserProfile

  import Medoru.AccountsFixtures

  describe "update_ai_enabled/3" do
    test "allows an admin to enable and disable AI for a user" do
      admin = user_fixture(%{type: "admin"})
      user = user_fixture_with_registration()

      assert {:ok, profile} = Accounts.update_ai_enabled(admin, user, true)
      assert profile.ai_enabled == true
      assert Accounts.ai_enabled?(user)

      assert {:ok, profile} = Accounts.update_ai_enabled(admin, user, false)
      assert profile.ai_enabled == false
      refute Accounts.ai_enabled?(user)
    end

    test "rejects non-admin callers" do
      caller = user_fixture(%{type: "student"})
      user = user_fixture_with_registration()

      assert {:error, :not_authorized} = Accounts.update_ai_enabled(caller, user, true)
      refute Accounts.ai_enabled?(user)
    end

    test "rejects moderators (not admins)" do
      caller = user_fixture(%{moderator: true})
      user = user_fixture_with_registration()

      assert {:error, :not_authorized} = Accounts.update_ai_enabled(caller, user, true)
    end
  end

  describe "UserProfile ai_enabled flag" do
    test "ai_enabled is not cast by the public changeset" do
      profile = %UserProfile{} = Accounts.get_user_profile(user_fixture_with_registration().id)

      changeset = UserProfile.changeset(profile, %{ai_enabled: true})
      assert %{} = changeset.changes
      refute Map.has_key?(changeset.changes, :ai_enabled)

      assert {:ok, unchanged} = Accounts.update_profile(profile, %{ai_enabled: true})
      assert unchanged.ai_enabled == false
    end

    test "ai_enabled_changeset casts the flag" do
      profile = %UserProfile{} = Accounts.get_user_profile(user_fixture_with_registration().id)

      changeset = UserProfile.ai_enabled_changeset(profile, %{ai_enabled: true})
      assert changeset.changes == %{ai_enabled: true}
    end
  end
end
