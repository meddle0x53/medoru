defmodule MedoruWeb.Admin.UserLive.Edit do
  @moduledoc """
  Admin interface for editing a user (changing type).
  """
  use MedoruWeb, :live_view

  alias Medoru.Accounts
  alias Medoru.Accounts.User

  embed_templates "edit/*"

  @impl true
  def render(assigns) do
    ~H"""
    {edit(assigns)}
    """
  end

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = Accounts.get_user_for_admin!(id)

    {:ok,
     socket
     |> assign(:page_title, gettext("Edit User - %{email}", email: user.email))
     |> assign(:user, user)
     |> assign(:user_types, User.types())
     |> assign(:current_type, user.type)}
  end

  @impl true
  def handle_event("change_type", %{"type" => type}, socket) do
    if type in User.types() do
      case Accounts.update_user_type(socket.assigns.user, type) do
        {:ok, updated_user} ->
          {:noreply,
           socket
           |> assign(:user, updated_user)
           |> assign(:current_type, updated_user.type)
           |> put_flash(:info, gettext("User type updated to %{type}.", type: type))}

        {:error, _changeset} ->
          {:noreply,
           socket
           |> put_flash(:error, gettext("Failed to update user type."))}
      end
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_moderator", _, socket) do
    user = socket.assigns.user
    new_value = !user.moderator

    case Accounts.update_user_moderator(user, new_value) do
      {:ok, updated_user} ->
        {:noreply,
         socket
         |> assign(:user, updated_user)
         |> put_flash(:info, gettext("Moderator status updated."))}

      {:error, _changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Failed to update moderator status."))}
    end
  end

  @impl true
  def handle_event("toggle_ai", _, socket) do
    admin = socket.assigns.current_scope.current_user
    user = socket.assigns.user
    new_value = !Accounts.ai_enabled?(user)

    case Accounts.update_ai_enabled(admin, user, new_value) do
      {:ok, _profile} ->
        updated_user = Accounts.get_user_for_admin!(user.id)

        {:noreply,
         socket
         |> assign(:user, updated_user)
         |> put_flash(:info, gettext("AI features %{status}.", status: ai_status(new_value)))}

      {:error, _reason} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Failed to update AI feature access."))}
    end
  end

  defp ai_status(true), do: gettext("enabled")
  defp ai_status(false), do: gettext("disabled")

  @impl true
  def handle_event("go_back", _, socket) do
    {:noreply,
     socket
     |> push_navigate(to: ~p"/admin/users")}
  end

  @impl true
  def handle_event("reset_progress", _, socket) do
    user = socket.assigns.user

    {:ok, stats} = Accounts.reset_user_progress(user.id)

    # Reload user to get updated stats
    updated_user = Accounts.get_user_for_admin!(user.id)

    {:noreply,
     socket
     |> assign(:user, updated_user)
     |> put_flash(
       :info,
       gettext(
         "User progress reset successfully. Deleted %{sessions} test sessions, %{progress} progress records.",
         sessions: stats.test_sessions_deleted,
         progress: stats.lesson_progress_deleted + stats.classroom_progress_deleted
       )
     )}
  end

  @impl true
  def handle_event("soft_delete", _, socket) do
    user = socket.assigns.user

    if User.admin?(user) do
      {:noreply,
       socket
       |> put_flash(:error, gettext("Cannot delete admin users."))}
    else
      case Accounts.delete_user(user) do
        {:ok, updated_user} ->
          {:noreply,
           socket
           |> assign(:user, updated_user)
           |> put_flash(:info, gettext("User has been soft-deleted."))}

        {:error, _changeset} ->
          {:noreply,
           socket
           |> put_flash(:error, gettext("Failed to delete user."))}
      end
    end
  end

  @impl true
  def handle_event("restore_user", _, socket) do
    user = socket.assigns.user

    case Accounts.restore_user(user) do
      {:ok, updated_user} ->
        {:noreply,
         socket
         |> assign(:user, updated_user)
         |> put_flash(:info, gettext("User has been restored."))}

      {:error, _changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Failed to restore user."))}
    end
  end
end
