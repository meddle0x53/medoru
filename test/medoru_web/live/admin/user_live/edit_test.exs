defmodule MedoruWeb.Admin.UserLive.EditTest do
  use MedoruWeb.ConnCase

  import Phoenix.LiveViewTest
  import Medoru.AccountsFixtures

  setup %{conn: conn} do
    admin = user_fixture(%{type: "admin", email: "admin@example.com"})
    conn = log_in_user(conn, admin)
    %{conn: conn, admin: admin}
  end

  describe "Edit" do
    test "admin can visit the edit page", %{conn: conn} do
      user = user_fixture_with_profile(%{email: "student@example.com"})

      {:ok, _view, html} = live(conn, ~p"/admin/users/#{user.id}/edit")

      assert html =~ "Edit User"
      assert html =~ user.email
      assert html =~ "AI Features"
    end

    test "admin can enable AI features for a user", %{conn: conn} do
      user = user_fixture_with_profile(%{email: "student@example.com"})
      refute Medoru.Accounts.ai_enabled?(user)

      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}/edit")
      html = view |> element("button", "AI Access") |> render_click()

      assert html =~ "AI features are enabled"
      assert Medoru.Accounts.ai_enabled?(user)
    end

    test "admin can disable AI features for a user", %{conn: conn, admin: admin} do
      user = user_fixture_with_profile(%{email: "student@example.com"})
      {:ok, _profile} = Medoru.Accounts.update_ai_enabled(admin, user, true)

      {:ok, view, _html} = live(conn, ~p"/admin/users/#{user.id}/edit")
      html = view |> element("button", "AI Access") |> render_click()

      assert html =~ "AI features are disabled"
      refute Medoru.Accounts.ai_enabled?(user)
    end

    test "non-admin users are redirected away", %{conn: conn} do
      user = user_fixture_with_profile(%{email: "student@example.com"})
      student = user_fixture(%{type: "student", email: "other@example.com"})
      conn = log_in_user(conn, student)

      {:error, {:redirect, %{to: to}}} = live(conn, ~p"/admin/users/#{user.id}/edit")
      assert to == ~p"/dashboard"
    end

    test "unauthenticated users are redirected to log in", %{conn: _conn} do
      user = user_fixture_with_profile(%{email: "student@example.com"})

      {:error, {:redirect, %{to: to}}} =
        Phoenix.ConnTest.build_conn()
        |> live(~p"/admin/users/#{user.id}/edit")

      assert to == ~p"/"
    end
  end
end
