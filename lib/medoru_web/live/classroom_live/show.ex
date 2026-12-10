defmodule MedoruWeb.ClassroomLive.Show do
  @moduledoc """
  LiveView for students to view a classroom they're a member of.
  Shows classroom info, rankings, and available lessons/tests.
  """
  use MedoruWeb, :live_view

  require Logger

  import MedoruWeb.Components.Helpers, only: [display_name: 3]

  alias Medoru.AI.ChatAssistant
  alias Medoru.Chat
  alias Medoru.Classrooms
  alias Medoru.Content
  alias Medoru.Content.MatureContent
  alias Medoru.Dictionaries
  alias Medoru.Social
  alias MedoruWeb.SlugRoutes
  alias Medoru.Games
  alias Medoru.Learning.WordSets
  alias Medoru.Notifications
  alias MedoruWeb.GrammarChatPreview
  alias MedoruWeb.KanjiChatPreview
  alias MedoruWeb.LinkPreviewCard
  alias MedoruWeb.LinkPreviewSubscribers
  alias MedoruWeb.WordChatPreview
  alias MedoruWeb.Presence
  alias Medoru.LinkPreviews

  import MedoruWeb.ChatMediaFolderComponent, only: [chat_media_folder: 1]
  import MedoruWeb.ChatDictionaryComponents, only: [chat_dictionary_drawer: 1]
  import MedoruWeb.ChatAIComponents, only: [ai_response_modal: 1]

  @chat_message_limit 20

  @skill_level_colors %{
    1 => "bg-success/10 text-success border-success/20",
    2 => "bg-info/10 text-info border-info/20",
    3 => "bg-purple-500/20 text-purple-500 border-purple-500/40",
    4 => "bg-error/10 text-error border-error/20",
    5 => "bg-warning/10 text-warning border-warning/20"
  }

  @skill_level_card_bgs %{
    1 => "bg-success/5 border-success/20 hover:border-success/40",
    2 => "bg-info/5 border-info/20 hover:border-info/40",
    3 => "bg-purple-500/5 border-purple-500/20 hover:border-purple-500/40",
    4 => "bg-error/5 border-error/20 hover:border-error/40",
    5 => "bg-warning/5 border-warning/20 hover:border-warning/40"
  }

  @skill_level_labels %{
    1 => gettext("Beginner"),
    2 => gettext("Elementary"),
    3 => gettext("Intermediate"),
    4 => gettext("Advanced"),
    5 => gettext("Expert")
  }

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns.current_scope.current_user
    classroom = SlugRoutes.load_classroom!(id)

    cond do
      classroom.teacher_id == user.id ->
        members = Classrooms.list_classroom_members(classroom.id)
        published_tests = Classrooms.list_classroom_tests(classroom.id, status: :active)
        user_attempts = Classrooms.list_user_test_attempts(classroom.id, user.id)
        published_games = Games.list_classroom_games(classroom.id, status: :published)
        conversation = Chat.get_classroom_conversation(classroom.id)

        chat_enter_sends =
          user.profile && user.profile.chat_enter_sends != false

        convert_emoticons =
          user.profile && user.profile.convert_emoticons != false

        socket =
          socket
          |> assign(:page_title, classroom.name)
          |> assign(:classroom, classroom)
          |> assign(:membership, nil)
          |> assign(:members, members)
          |> assign(:published_tests, published_tests)
          |> assign(:user_attempts, user_attempts)
          |> assign(:published_games, published_games)
          |> assign(:lessons_filter, :all)
          |> assign(:lessons_page, 1)
          |> assign(:lessons_per_page, 10)
          |> assign(:active_tab, "overview")
          |> assign(:copy_lesson_modal_open, false)
          |> assign(:copy_lesson_id, nil)
          |> assign(:copy_lesson_title, nil)
          |> assign(:conversation, conversation)
          |> assign(:chat_messages, [])
          |> assign(:chat_has_more, false)
          |> assign(:chat_typing_users, [])
          |> assign(:reply_to, nil)
          |> assign(:preview_message, nil)
          |> assign(:editing_message, nil)
          |> assign(:chat_enter_sends, chat_enter_sends)
          |> assign(:convert_emoticons, convert_emoticons)
          |> assign(:message_reactions, %{})
          |> assign(:reaction_picker_message_id, nil)
          |> assign(:link_preview_tick, nil)
          |> assign(:media_folder_open, false)
          |> assign(:media_filter, "all")
          |> assign(:media_items, [])
          |> assign(:media_has_more, false)
          |> assign(:media_offset, 0)
          |> assign(:media_loading, false)
          |> assign_dictionary_state()
          |> reset_ai_modal()

        {:ok, socket}

      true ->
        case Classrooms.get_user_membership(classroom.id, user.id) do
          nil ->
            {:ok,
             socket
             |> put_flash(:error, gettext("You are not a member of this classroom."))
             |> push_navigate(to: ~p"/classrooms")}

          membership ->
            if membership.status != :approved do
              {:ok,
               socket
               |> put_flash(:error, gettext("Your membership is pending approval."))
               |> push_navigate(to: ~p"/classrooms")}
            else
              members = Classrooms.list_classroom_members(classroom.id)
              published_tests = Classrooms.list_classroom_tests(classroom.id, status: :active)
              user_attempts = Classrooms.list_user_test_attempts(classroom.id, user.id)
              published_games = Games.list_classroom_games(classroom.id, status: :published)
              conversation = Chat.get_classroom_conversation(classroom.id)

              chat_enter_sends =
                user.profile && user.profile.chat_enter_sends != false

              convert_emoticons =
                user.profile && user.profile.convert_emoticons != false

              socket =
                socket
                |> assign(:page_title, classroom.name)
                |> assign(:classroom, classroom)
                |> assign(:membership, membership)
                |> assign(:members, members)
                |> assign(:published_tests, published_tests)
                |> assign(:user_attempts, user_attempts)
                |> assign(:published_games, published_games)
                |> assign(:lessons_filter, :all)
                |> assign(:lessons_page, 1)
                |> assign(:lessons_per_page, 10)
                |> assign(:active_tab, "overview")
                |> assign(:copy_lesson_modal_open, false)
                |> assign(:copy_lesson_id, nil)
                |> assign(:copy_lesson_title, nil)
                |> assign(:conversation, conversation)
                |> assign(:chat_messages, [])
                |> assign(:chat_has_more, false)
                |> assign(:chat_typing_users, [])
                |> assign(:reply_to, nil)
                |> assign(:preview_message, nil)
                |> assign(:editing_message, nil)
                |> assign(:chat_enter_sends, chat_enter_sends)
                |> assign(:convert_emoticons, convert_emoticons)
                |> assign(:message_reactions, %{})
                |> assign(:reaction_picker_message_id, nil)
                |> assign(:link_preview_tick, nil)
                |> assign(:media_folder_open, false)
                |> assign(:media_filter, "all")
                |> assign(:media_items, [])
                |> assign(:media_has_more, false)
                |> assign(:media_offset, 0)
                |> assign(:media_loading, false)
                |> assign_dictionary_state()
                |> reset_ai_modal()

              {:ok, socket}
            end
        end
    end
  end

  @impl true
  def handle_params(params, _url, socket) do
    old_tab = socket.assigns[:active_tab] || "overview"
    tab = params["tab"] || "overview"
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user

    # Untrack chat_active when leaving the chat tab
    if old_tab == "chat" && tab != "chat" && conversation && connected?(socket) do
      Presence.untrack(self(), "chat_active:#{conversation.id}", current_user.id)
    end

    # Load tab-specific data
    socket =
      cond do
        tab == "lessons" ->
          load_lessons_data(socket)

        tab == "games" ->
          load_games_data(socket)

        tab == "chat" ->
          load_chat_data(socket)

        true ->
          socket
      end

    {:noreply, assign(socket, :active_tab, tab)}
  end

  defp load_lessons_data(socket) do
    classroom_id = socket.assigns.classroom.id
    user_id = socket.assigns.current_scope.current_user.id
    filter = socket.assigns.lessons_filter
    page = socket.assigns.lessons_page
    per_page = socket.assigns.lessons_per_page

    result =
      Classrooms.list_classroom_lessons_with_progress(classroom_id, user_id,
        filter: filter,
        page: page,
        per_page: per_page
      )

    socket
    |> assign(:custom_lessons, result.lessons)
    |> assign(:lesson_progress, result.progress)
    |> assign(:lessons_page, result.page)
    |> assign(:lessons_total_pages, result.total_pages)
    |> assign(:lessons_total_count, result.total_count)
  end

  defp load_games_data(socket) do
    classroom_id = socket.assigns.classroom.id
    user_id = socket.assigns.current_scope.current_user.id
    published_games = Games.list_classroom_games(classroom_id, status: :published)

    game_sessions =
      Enum.map(published_games, fn game ->
        session = Games.get_user_session(game.id, user_id)
        {game.id, session}
      end)
      |> Enum.into(%{})

    socket
    |> assign(:published_games, published_games)
    |> assign(:game_sessions, game_sessions)
  end

  defp load_chat_data(socket) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user

    if conversation do
      if connected?(socket) do
        Chat.subscribe_to_conversation(conversation.id)
        Chat.mark_read(current_user.id, conversation.id)

        # Mark chat notifications for this conversation as read
        {:ok, _} =
          Notifications.mark_chat_notifications_as_read(
            current_user.id,
            conversation.id
          )

        # Broadcast notification count update to dropdown
        unread_count = Notifications.count_unread_notifications(current_user.id)

        Phoenix.PubSub.broadcast(
          Medoru.PubSub,
          "notifications:#{current_user.id}",
          {:unread_count_updated, unread_count}
        )

        # Track active viewing for notification suppression
        Presence.track(self(), "chat_active:#{conversation.id}", current_user.id, %{
          joined_at: System.system_time(:second)
        })
      end

      messages = Chat.list_messages(conversation.id, limit: @chat_message_limit)
      has_more = length(messages) == @chat_message_limit

      # Filter out messages from deleted or removed users
      visible_messages =
        Enum.filter(messages, &Chat.sender_visible_in_classroom?(&1, conversation))

      message_ids = Enum.map(visible_messages, & &1.id)
      message_reactions = Chat.list_reactions_for_messages(message_ids, current_user.id)

      socket =
        socket
        |> assign(:chat_messages, visible_messages)
        |> assign(:chat_has_more, has_more)
        |> assign(:chat_offset, 0)
        |> assign(:message_reactions, message_reactions)

      if connected?(socket) do
        LinkPreviewSubscribers.subscribe_for_texts(
          socket,
          Enum.map(visible_messages, & &1.content)
        )
      else
        socket
      end
    else
      socket
    end
  end

  @impl true
  def handle_event("change_tab", %{"tab" => tab}, socket) do
    {:noreply,
     socket
     |> assign(:active_tab, tab)
     |> push_patch(to: ~p"/classrooms/#{socket.assigns.classroom.slug}?tab=#{tab}")}
  end

  @impl true
  def handle_event("filter_lessons", %{"filter" => filter}, socket) do
    filter_atom =
      case filter do
        "completed" -> :completed
        "learned" -> :completed
        "not_started" -> :not_started
        "unlearned" -> :not_started
        "in_progress" -> :in_progress
        _ -> :all
      end

    socket =
      socket
      |> assign(:lessons_filter, filter_atom)
      |> assign(:lessons_page, 1)
      |> load_lessons_data()

    {:noreply, socket}
  end

  @impl true
  def handle_event("change_lessons_page", %{"page" => page}, socket) do
    page = String.to_integer(page)

    socket =
      socket
      |> assign(:lessons_page, page)
      |> load_lessons_data()

    {:noreply, socket}
  end

  @impl true
  def handle_event("leave_classroom", _, socket) do
    membership = socket.assigns.membership

    if is_nil(membership) do
      {:noreply, socket}
    else
      case Classrooms.leave_classroom(membership) do
        {:ok, _} ->
          {:noreply,
           socket
           |> put_flash(:info, gettext("You have left the classroom."))
           |> push_navigate(to: ~p"/classrooms")}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to leave classroom."))}
      end
    end
  end

  @impl true
  def handle_event(
        "open_copy_modal",
        %{"lesson_id" => lesson_id, "lesson_title" => lesson_title},
        socket
      ) do
    {:noreply,
     socket
     |> assign(:copy_lesson_modal_open, true)
     |> assign(:copy_lesson_id, lesson_id)
     |> assign(:copy_lesson_title, lesson_title)}
  end

  @impl true
  def handle_event("close_copy_modal", _, socket) do
    {:noreply,
     socket
     |> assign(:copy_lesson_modal_open, false)
     |> assign(:copy_lesson_id, nil)
     |> assign(:copy_lesson_title, nil)}
  end

  @impl true
  def handle_event("confirm_copy_lesson", _, socket) do
    user_id = socket.assigns.current_scope.current_user.id
    lesson_id = socket.assigns.copy_lesson_id

    case WordSets.create_word_set_from_lesson(user_id, lesson_id) do
      {:ok, word_set} ->
        {:noreply,
         socket
         |> assign(:copy_lesson_modal_open, false)
         |> assign(:copy_lesson_id, nil)
         |> assign(:copy_lesson_title, nil)
         |> put_flash(
           :info,
           gettext("Words copied to new word set: %{name}", name: word_set.name)
         )
         |> push_navigate(to: ~p"/words/sets/#{word_set.id}")}

      {:error, :no_words_in_lesson} ->
        {:noreply,
         socket
         |> assign(:copy_lesson_modal_open, false)
         |> put_flash(:error, gettext("This lesson has no words to copy."))}

      {:error, _} ->
        {:noreply,
         socket
         |> assign(:copy_lesson_modal_open, false)
         |> put_flash(:error, gettext("Failed to copy words to word set."))}
    end
  end

  @impl true
  def handle_event("send_message", %{"content" => content}, socket) do
    conversation = socket.assigns.conversation
    user = socket.assigns.current_scope.current_user
    trimmed = String.trim(content)

    if conversation && trimmed != "" do
      valid? =
        case parse_kanji_command(trimmed) do
          {:ok, _char} ->
            true

          :error ->
            case parse_word_command(trimmed) do
              {:ok, word_text} ->
                Content.get_word_by_text_or_meaning_or_conjugation(word_text) != nil

              :error ->
                case parse_grammar_command(trimmed) do
                  {:ok, grammar_text} ->
                    Content.get_grammar_definition_by_title(grammar_text) != nil

                  :error ->
                    true
                end
            end
        end

      if valid? do
        reply_to = socket.assigns.reply_to
        opts = if reply_to, do: [reply_to_message_id: reply_to.id], else: []

        case Chat.store_plaintext_message(conversation.id, user.id, trimmed, opts) do
          {:ok, _message} ->
            {:noreply,
             socket
             |> assign(:reply_to, nil)
             |> assign(:preview_message, nil)}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, gettext("Failed to send message."))}
        end
      else
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext(
             "Invalid command or not found. Usage: /kanji <single kanji>, /k <single kanji>, \\kanji <single kanji>, \\k <single kanji>, /word <word>, /w <word>, \\word <word>, \\w <word>, /grammar <pattern>, /g <pattern>, \\grammar <pattern>, or \\g <pattern>"
           )
         )}
      end
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event(
        "send_voice_message",
        %{"audio_base64" => audio_b64, "mime_type" => mime_type, "duration" => duration},
        socket
      ) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user
    reply_to = socket.assigns.reply_to

    uploads_dir = Application.get_env(:medoru, :uploads_dir)

    ext =
      cond do
        String.contains?(mime_type, "webm") -> ".webm"
        String.contains?(mime_type, "ogg") -> ".ogg"
        String.contains?(mime_type, "mp4") -> ".m4a"
        true -> ".webm"
      end

    filename = "#{Ecto.UUID.generate()}#{ext}"
    dest_dir = Path.join(uploads_dir, "voice_messages")
    File.mkdir_p!(dest_dir)
    dest_path = Path.join(dest_dir, filename)

    try do
      File.write!(dest_path, Base.decode64!(audio_b64))

      voice_path = "/uploads/voice_messages/#{filename}"

      opts = [
        reply_to_message_id: reply_to && reply_to.id,
        attachment_path: voice_path,
        attachment_type: "voice",
        duration_seconds: duration
      ]

      case Chat.store_plaintext_message(conversation.id, current_user.id, "🎤 Voice message", opts) do
        {:ok, _message} ->
          {:noreply,
           socket
           |> assign(:reply_to, nil)
           |> assign(:preview_message, nil)}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to send voice message."))}
      end
    rescue
      _ ->
        {:noreply, put_flash(socket, :error, gettext("Failed to process voice message."))}
    end
  end

  @impl true
  def handle_event(
        "send_image_message",
        %{"image_base64" => img_b64, "mime_type" => mime_type},
        socket
      ) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user
    reply_to = socket.assigns.reply_to

    valid_image_type =
      String.starts_with?(mime_type, "image/jpeg") or
        String.starts_with?(mime_type, "image/png") or
        String.starts_with?(mime_type, "image/gif") or
        String.starts_with?(mime_type, "image/webp")

    if not valid_image_type do
      {:noreply,
       put_flash(
         socket,
         :error,
         gettext("Invalid image format. Only JPEG, PNG, GIF, and WebP are supported.")
       )}
    else
      uploads_dir = Application.get_env(:medoru, :uploads_dir)

      ext =
        cond do
          String.contains?(mime_type, "png") -> ".png"
          String.contains?(mime_type, "gif") -> ".gif"
          String.contains?(mime_type, "webp") -> ".webp"
          true -> ".jpg"
        end

      filename = "#{Ecto.UUID.generate()}#{ext}"
      dest_dir = Path.join(uploads_dir, "chat_images")
      File.mkdir_p!(dest_dir)
      dest_path = Path.join(dest_dir, filename)

      try do
        decoded = Base.decode64!(img_b64)

        if byte_size(decoded) > 5_000_000 do
          {:noreply,
           put_flash(socket, :error, gettext("Image is too large. Maximum size is 5MB."))}
        else
          File.write!(dest_path, decoded)
          image_path = "/uploads/chat_images/#{filename}"

          opts = [
            reply_to_message_id: reply_to && reply_to.id,
            attachment_path: image_path,
            attachment_type: "image"
          ]

          case Chat.store_plaintext_message(conversation.id, current_user.id, "📷 Image", opts) do
            {:ok, _message} ->
              {:noreply,
               socket
               |> assign(:reply_to, nil)
               |> assign(:preview_message, nil)}

            {:error, _} ->
              {:noreply, put_flash(socket, :error, gettext("Failed to send image."))}
          end
        end
      rescue
        _ ->
          {:noreply, put_flash(socket, :error, gettext("Failed to process image."))}
      end
    end
  end

  @impl true
  def handle_event(
        "send_file_message",
        %{"path" => path, "type" => type, "name" => name, "size" => _size} = params,
        socket
      ) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user
    reply_to = socket.assigns.reply_to

    {content, attachment_type} =
      case type do
        "image" -> {"📷 Image", "image"}
        "audio" -> {"🔊 Audio", "audio"}
        "video" -> {"🎬 Video", "video"}
        _ -> {"📎 #{name}", "document"}
      end

    opts = [
      reply_to_message_id: reply_to && reply_to.id,
      attachment_path: path,
      attachment_type: attachment_type,
      duration_seconds: params["duration_seconds"]
    ]

    case Chat.store_plaintext_message(conversation.id, current_user.id, content, opts) do
      {:ok, _message} ->
        {:noreply,
         socket
         |> assign(:reply_to, nil)
         |> assign(:preview_message, nil)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to send file."))}
    end
  end

  # ============================================================================
  # Chat Dictionary
  # ============================================================================

  @impl true
  def handle_event("open_dictionary", _params, socket) do
    {:noreply, assign(socket, :dictionary_open, true)}
  end

  @impl true
  def handle_event("close_dictionary", _params, socket) do
    {:noreply,
     socket
     |> assign(:dictionary_open, false)
     |> assign(:dictionary_editing_entry, nil)
     |> assign(:dictionary_add_from_message, nil)}
  end

  @impl true
  def handle_event("toggle_dictionary", _params, socket) do
    chat_dictionary = socket.assigns.chat_dictionary

    case Dictionaries.toggle_enabled(chat_dictionary) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:chat_dictionary, updated)
         |> assign(:dictionary_enabled, updated.enabled)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to update dictionary setting."))}
    end
  end

  @impl true
  def handle_event("set_dictionary_tab", %{"tab" => tab}, socket) do
    tab = if tab in ["entries", "people"], do: tab, else: "entries"
    {:noreply, assign(socket, :dictionary_active_tab, tab)}
  end

  @impl true
  def handle_event("dictionary_search", %{"query" => query}, socket) do
    {:noreply,
     socket
     |> assign(:dictionary_search, query)
     |> assign(:dictionary_page, 1)
     |> refresh_dictionary_entries()}
  end

  @impl true
  def handle_event("dictionary_category", %{"category" => category}, socket) do
    category = if category in ["", nil], do: nil, else: category

    {:noreply,
     socket
     |> assign(:dictionary_selected_category, category)
     |> assign(:dictionary_page, 1)
     |> refresh_dictionary_entries()}
  end

  @impl true
  def handle_event("dictionary_sort", %{"sort" => sort}, socket) do
    sort = if sort in Dictionaries.sort_orders(), do: sort, else: "key_asc"

    {:noreply,
     socket
     |> assign(:dictionary_sort, sort)
     |> assign(:dictionary_page, 1)
     |> refresh_dictionary_entries()}
  end

  @impl true
  def handle_event("dictionary_page", %{"page" => page}, socket) do
    page =
      case Integer.parse(to_string(page)) do
        {n, _} -> max(n, 1)
        :error -> 1
      end

    {:noreply,
     socket
     |> assign(:dictionary_page, page)
     |> refresh_dictionary_entries()}
  end

  @impl true
  def handle_event("create_dictionary_entry", %{"entry" => entry_params}, socket) do
    dictionary = socket.assigns.chat_dictionary

    case Dictionaries.create_entry(dictionary, entry_params) do
      {:ok, _entry} ->
        {:noreply,
         socket
         |> refresh_dictionary_state()
         |> assign(:dictionary_add_from_message, nil)}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, format_changeset_errors(changeset))}
    end
  end

  @impl true
  def handle_event(
        "update_dictionary_entry",
        %{"entry_id" => id, "entry" => entry_params},
        socket
      ) do
    current_user = socket.assigns.current_scope.current_user

    case Dictionaries.get_entry!(current_user.id, id) do
      entry ->
        case Dictionaries.update_entry(entry, entry_params) do
          {:ok, _entry} ->
            {:noreply,
             socket
             |> refresh_dictionary_state()
             |> assign(:dictionary_editing_entry, nil)}

          {:error, changeset} ->
            {:noreply, put_flash(socket, :error, format_changeset_errors(changeset))}
        end
    end
  rescue
    Ecto.NoResultsError ->
      {:noreply, put_flash(socket, :error, gettext("Entry not found."))}
  end

  @impl true
  def handle_event("delete_dictionary_entry", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Dictionaries.get_entry!(current_user.id, id) do
      entry ->
        Dictionaries.delete_entry(entry)
        {:noreply, refresh_dictionary_state(socket)}
    end
  rescue
    Ecto.NoResultsError ->
      {:noreply, put_flash(socket, :error, gettext("Entry not found."))}
  end

  @impl true
  def handle_event("copy_entry_to_main", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Dictionaries.get_entry!(current_user.id, id) do
      entry ->
        Dictionaries.copy_entry_to_main(entry, current_user.id)
        {:noreply, put_flash(socket, :info, gettext("Copied to main dictionary."))}
    end
  rescue
    Ecto.NoResultsError ->
      {:noreply, put_flash(socket, :error, gettext("Entry not found."))}
  end

  @impl true
  def handle_event(
        "add_message_to_dictionary",
        %{
          "message_id" => message_id,
          "content" => content
        },
        socket
      ) do
    conversation = socket.assigns.conversation

    message = Chat.get_message!(message_id)

    if message.conversation_id == conversation.id do
      {:noreply,
       socket
       |> assign(:dictionary_open, true)
       |> assign(:dictionary_active_tab, "entries")
       |> assign(:dictionary_add_from_message, %{message_id: message_id, content: content})}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event(
        "save_user_relation",
        %{
          "target_user_id" => target_user_id,
          "relation" => relation_params
        },
        socket
      ) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    valid_target? =
      Enum.any?(conversation.participants, &(&1.user_id == target_user_id))

    if valid_target? do
      nicknames =
        relation_params
        |> Map.get("nicknames", "")
        |> String.split(",")
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))

      attrs =
        relation_params
        |> Map.put("nicknames", nicknames)
        |> Map.take([
          "relationship_type",
          "address_style",
          "description",
          "nicknames"
        ])

      case Social.upsert_relation(current_user.id, target_user_id, attrs) do
        {:ok, _relation} ->
          {:noreply,
           socket
           |> refresh_dictionary_state()
           |> put_flash(:info, gettext("Relation saved."))}

        {:error, changeset} ->
          {:noreply, put_flash(socket, :error, format_changeset_errors(changeset))}
      end
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("start_edit_dictionary_entry", %{"id" => id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Dictionaries.get_entry!(current_user.id, id) do
      entry ->
        {:noreply, assign(socket, :dictionary_editing_entry, entry)}
    end
  rescue
    Ecto.NoResultsError ->
      {:noreply, put_flash(socket, :error, gettext("Entry not found."))}
  end

  @impl true
  def handle_event("cancel_edit_dictionary_entry", _params, socket) do
    {:noreply, assign(socket, :dictionary_editing_entry, nil)}
  end

  # ============================================================================
  # AI Chat Assistant
  # ============================================================================

  @impl true
  def handle_event("generate_ai_response", %{"prompt" => prompt, "context" => context}, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation
    prompt = String.trim(prompt)

    if prompt == "" do
      {:noreply, socket}
    else
      case ChatAssistant.generate_response(current_user, conversation, prompt, context: context) do
        {:ok, %{response: response, explanation: explanation}} ->
          {:noreply,
           socket
           |> assign(:ai_response_modal_open, true)
           |> assign(:ai_mode, :generate)
           |> assign(:ai_message_id, nil)
           |> assign(:ai_translation, nil)
           |> assign(:ai_prompt, prompt)
           |> assign(:ai_response, response)
           |> assign(:ai_explanation, explanation)}

        {:error, message} ->
          {:noreply,
           put_flash(socket, :error, gettext("AI assistant failed: %{message}", message: message))}
      end
    end
  end

  @impl true
  def handle_event("generate_ai_response", %{"prompt" => prompt}, socket) do
    handle_event("generate_ai_response", %{"prompt" => prompt, "context" => []}, socket)
  end

  @impl true
  def handle_event(
        "explain_message",
        %{"message_id" => message_id, "content" => content} = params,
        socket
      ) do
    current_user = socket.assigns.current_scope.current_user
    content = String.trim(content || "")
    context = params |> Map.get("context", []) |> List.wrap() |> Enum.take(-5)
    author = explain_author_context(socket, message_id)

    if content == "" do
      {:noreply, socket}
    else
      case ChatAssistant.explain_message(current_user, content, context: context, author: author) do
        {:ok, %{translation: translation, explanation: explanation}} ->
          {:noreply,
           socket
           |> assign(:ai_response_modal_open, true)
           |> assign(:ai_mode, :explain)
           |> assign(:ai_message_id, message_id)
           |> assign(:ai_translation, translation)
           |> assign(:ai_prompt, content)
           |> assign(:ai_response, nil)
           |> assign(:ai_explanation, explanation)}

        {:error, message} ->
          {:noreply,
           put_flash(socket, :error, gettext("AI assistant failed: %{message}", message: message))}
      end
    end
  end

  @impl true
  def handle_event("replace_ai_translation", _params, socket) do
    message_id = socket.assigns.ai_message_id
    translation = socket.assigns.ai_translation

    if is_binary(message_id) and is_binary(translation) and translation != "" do
      {:noreply,
       socket
       |> reset_ai_modal()
       |> push_event("replace_message_translation", %{
         message_id: message_id,
         translation: translation
       })}
    else
      {:noreply, reset_ai_modal(socket)}
    end
  end

  @impl true
  def handle_event("close_ai_response_modal", _params, socket) do
    {:noreply, reset_ai_modal(socket)}
  end

  @impl true
  def handle_event("update_ai_response", %{"response" => response}, socket) do
    {:noreply, assign(socket, :ai_response, response)}
  end

  @impl true
  def handle_event("regenerate_ai_response", %{"prompt" => prompt}, socket) do
    handle_event("generate_ai_response", %{"prompt" => prompt, "context" => []}, socket)
  end

  @impl true
  def handle_event("send_ai_response", _params, socket) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user
    trimmed = socket.assigns.ai_response && String.trim(socket.assigns.ai_response)

    if is_nil(trimmed) or trimmed == "" do
      {:noreply, socket}
    else
      reply_to = socket.assigns.reply_to
      opts = if reply_to, do: [reply_to_message_id: reply_to.id], else: []

      case Chat.store_plaintext_message(conversation.id, current_user.id, trimmed, opts) do
        {:ok, _message} ->
          {:noreply,
           socket
           |> reset_ai_modal()
           |> assign(:reply_to, nil)
           |> assign(:preview_message, nil)}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to send message."))}
      end
    end
  end

  @impl true
  def handle_event("jump_to_message", %{"id" => message_id}, socket) do
    {:noreply, push_event(socket, "jump_to_message", %{message_id: message_id})}
  end

  @impl true
  def handle_event("toggle_reaction", %{"message_id" => message_id, "emoji" => emoji}, socket) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user

    case Chat.toggle_reaction(message_id, current_user.id, emoji) do
      {:ok, added, removed} ->
        if removed do
          Chat.broadcast_reaction_from(
            self(),
            conversation.id,
            message_id,
            current_user.id,
            removed.emoji,
            false
          )
        end

        if added do
          Chat.broadcast_reaction_from(
            self(),
            conversation.id,
            message_id,
            current_user.id,
            added.emoji,
            true
          )
        end

        updated_reactions =
          socket.assigns.message_reactions
          |> update_reaction_map(message_id, removed, false)
          |> update_reaction_map(message_id, added, true)

        {:noreply,
         socket
         |> assign(:reaction_picker_message_id, nil)
         |> assign(:message_reactions, updated_reactions)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to toggle reaction."))}
    end
  end

  @impl true
  def handle_event("open_reaction_picker", %{"id" => message_id}, socket) do
    {:noreply, assign(socket, :reaction_picker_message_id, message_id)}
  end

  @impl true
  def handle_event("close_reaction_picker", _params, socket) do
    {:noreply, assign(socket, :reaction_picker_message_id, nil)}
  end

  @impl true
  def handle_event("set_reply", %{"id" => message_id}, socket) do
    message = Enum.find(socket.assigns.chat_messages, &(&1.id == message_id))
    {:noreply, assign(socket, :reply_to, message)}
  end

  @impl true
  def handle_event("cancel_reply", _params, socket) do
    {:noreply, assign(socket, :reply_to, nil)}
  end

  @impl true
  def handle_event("preview_message", %{"id" => message_id}, socket) do
    message = Enum.find(socket.assigns.chat_messages, &(&1.id == message_id))
    {:noreply, assign(socket, :preview_message, message)}
  end

  @impl true
  def handle_event("close_preview", _params, socket) do
    {:noreply, assign(socket, :preview_message, nil)}
  end

  @impl true
  def handle_event("open_media_folder", _params, socket) do
    conversation_id = socket.assigns.conversation.id
    {items, has_more} = load_media(conversation_id, "all", 0)

    {:noreply,
     socket
     |> assign(:media_folder_open, true)
     |> assign(:media_filter, "all")
     |> assign(:media_items, items)
     |> assign(:media_has_more, has_more)
     |> assign(:media_offset, length(items))
     |> assign(:media_loading, false)}
  end

  @impl true
  def handle_event("close_media_folder", _params, socket) do
    {:noreply, assign(socket, :media_folder_open, false)}
  end

  @impl true
  def handle_event("set_media_filter", %{"type" => type}, socket) do
    conversation_id = socket.assigns.conversation.id

    filter =
      if type in ["all", "image", "voice", "audio", "video", "document"], do: type, else: "all"

    {items, has_more} = load_media(conversation_id, filter, 0)

    {:noreply,
     socket
     |> assign(:media_filter, filter)
     |> assign(:media_items, items)
     |> assign(:media_has_more, has_more)
     |> assign(:media_offset, length(items))
     |> assign(:media_loading, false)}
  end

  @impl true
  def handle_event("load_more_media", _params, socket) do
    if socket.assigns.media_loading || !socket.assigns.media_has_more do
      {:noreply, socket}
    else
      conversation_id = socket.assigns.conversation.id
      filter = socket.assigns.media_filter
      current_offset = socket.assigns.media_offset

      {:noreply,
       socket
       |> assign(:media_loading, true)
       |> start_async(:load_more_media, fn ->
         load_media(conversation_id, filter, current_offset)
       end)}
    end
  end

  @impl true
  def handle_event("start_edit", %{"id" => message_id}, socket) do
    message = Enum.find(socket.assigns.chat_messages, &(&1.id == message_id))

    if message && Chat.can_edit_message?(message, socket.assigns.current_scope.current_user.id) do
      {:noreply, begin_edit(socket, message)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("edit_last_message", _params, socket) do
    current_user_id = socket.assigns.current_scope.current_user.id

    message =
      socket.assigns.chat_messages
      |> Enum.reverse()
      |> Enum.find(&Chat.can_edit_message?(&1, current_user_id))

    if message do
      {:noreply, begin_edit(socket, message)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, :editing_message, nil)}
  end

  @impl true
  def handle_event("edit_message", %{"content" => content, "message_id" => message_id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Chat.edit_message(message_id, current_user.id, %{"content" => String.trim(content)}) do
      {:ok, _} ->
        {:noreply, assign(socket, :editing_message, nil)}

      {:error, :unauthorized} ->
        {:noreply, put_flash(socket, :error, gettext("You can only edit your own messages."))}

      {:error, :edit_window_expired} ->
        {:noreply,
         put_flash(socket, :error, gettext("Message can only be edited within 15 minutes."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to edit message."))}
    end
  end

  @impl true
  def handle_event("delete_message", %{"id" => message_id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Chat.delete_message(message_id, current_user.id) do
      {:ok, _} -> {:noreply, socket}
      {:error, _} -> {:noreply, put_flash(socket, :error, gettext("Failed to delete message."))}
    end
  end

  @impl true
  def handle_event("set_typing", %{"typing" => is_typing}, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    if conversation do
      Chat.set_typing(current_user.id, conversation.id, is_typing)
    end

    {:noreply, socket}
  end

  @impl true
  def handle_event("load_more_messages", _, socket) do
    conversation = socket.assigns.conversation
    current_offset = socket.assigns.chat_offset

    if conversation do
      new_offset = current_offset + @chat_message_limit

      older_messages =
        Chat.list_messages(conversation.id, limit: @chat_message_limit, offset: new_offset)

      # Filter out messages from deleted or removed users
      older_messages =
        Enum.filter(older_messages, &Chat.sender_visible_in_classroom?(&1, conversation))

      has_more = length(older_messages) == @chat_message_limit

      current_user = socket.assigns.current_scope.current_user
      older_ids = Enum.map(older_messages, & &1.id)
      older_reactions = Chat.list_reactions_for_messages(older_ids, current_user.id)

      # Prepend older messages so the list stays in chronological order
      # (oldest first, newest last). list_messages returns each batch in
      # oldest-to-newest order, so older_messages belongs before existing messages.
      all_messages = older_messages ++ socket.assigns.chat_messages

      socket =
        socket
        |> assign(:chat_messages, all_messages)
        |> assign(:chat_has_more, has_more)
        |> assign(:chat_offset, new_offset)
        |> assign(
          :message_reactions,
          Map.merge(socket.assigns.message_reactions, older_reactions)
        )

      socket =
        LinkPreviewSubscribers.subscribe_for_texts(socket, Enum.map(all_messages, & &1.content))

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_async(:load_more_media, {:ok, {items, has_more}}, socket) do
    current_offset = socket.assigns.media_offset

    {:noreply,
     socket
     |> assign(:media_items, socket.assigns.media_items ++ items)
     |> assign(:media_has_more, has_more)
     |> assign(:media_offset, current_offset + length(items))
     |> assign(:media_loading, false)}
  end

  @impl true
  def handle_async(:load_more_media, {:exit, reason}, socket) do
    require Logger
    Logger.warning("load_more_media failed: #{inspect(reason)}")

    {:noreply,
     socket
     |> assign(:media_loading, false)
     |> put_flash(:error, gettext("Failed to load more media."))}
  end

  defp load_media(conversation_id, filter, offset) do
    type = if filter == "all", do: :all, else: String.to_existing_atom(filter)

    items =
      Chat.list_messages_with_attachments(conversation_id, type: type, limit: 20, offset: offset)

    has_more = length(items) == 20
    {items, has_more}
  end

  @impl true
  def handle_info({:link_preview_ready, preview}, socket) do
    Logger.debug(
      "ClassroomLive.Show: received :link_preview_ready for preview #{preview.id} (status: #{preview.status})"
    )

    {:noreply, LinkPreviewSubscribers.handle_preview_ready(socket)}
  end

  @impl true
  def handle_info({:new_message, message}, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    if connected?(socket) do
      Chat.mark_read(current_user.id, message.conversation_id)

      # Clear any chat notifications that may have slipped through
      {:ok, _} =
        Notifications.mark_chat_notifications_as_read(
          current_user.id,
          message.conversation_id
        )
    end

    message =
      Medoru.Repo.preload(message, sender: [:profile], reply_to_message: [sender: [:profile]])

    # Skip messages from deleted or removed users
    if Chat.sender_visible_in_classroom?(message, conversation) do
      is_sender = message.sender_id == current_user.id

      messages = socket.assigns.chat_messages ++ [message]

      socket =
        socket
        |> assign(:chat_messages, messages)

      socket =
        LinkPreviewSubscribers.subscribe_for_texts(socket, Enum.map(messages, & &1.content))

      socket =
        if is_sender do
          push_event(socket, "scroll_to_bottom", %{})
        else
          socket
        end

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:message_deleted, message_id}, socket) do
    messages =
      Enum.map(socket.assigns.chat_messages, fn msg ->
        if msg.id == message_id do
          %{msg | is_deleted: true}
        else
          msg
        end
      end)

    {:noreply, assign(socket, :chat_messages, messages)}
  end

  @impl true
  def handle_info({:message_edited, message}, socket) do
    message = Medoru.Repo.preload(message, [:sender, :reply_to_message])

    messages =
      Enum.map(socket.assigns.chat_messages, fn msg ->
        if msg.id == message.id do
          message
        else
          msg
        end
      end)

    {:noreply, assign(socket, :chat_messages, messages)}
  end

  @impl true
  def handle_info({:reaction, message_id, user_id, emoji, added?}, socket) do
    current_user = socket.assigns.current_scope.current_user

    msg_reactions = Map.get(socket.assigns.message_reactions, message_id, %{})

    r = Map.get(msg_reactions, emoji, %{count: 0, me?: false})
    count = if added?, do: r.count + 1, else: max(r.count - 1, 0)
    me? = if user_id == current_user.id, do: added?, else: r.me?

    updated_msg_reactions =
      if count == 0 do
        Map.delete(msg_reactions, emoji)
      else
        Map.put(msg_reactions, emoji, %{count: count, me?: me?})
      end

    reactions = Map.put(socket.assigns.message_reactions, message_id, updated_msg_reactions)

    {:noreply, assign(socket, :message_reactions, reactions)}
  end

  @impl true
  def handle_info({:typing, user_id, is_typing}, socket) do
    current_user = socket.assigns.current_scope.current_user

    typing_users =
      if user_id != current_user.id do
        if is_typing do
          [user_id | socket.assigns.chat_typing_users] |> Enum.uniq()
        else
          Enum.reject(socket.assigns.chat_typing_users, &(&1 == user_id))
        end
      else
        socket.assigns.chat_typing_users
      end

    {:noreply, assign(socket, :chat_typing_users, typing_users)}
  end

  @impl true
  def handle_info({:read_receipt, user_id, read_at}, socket) do
    conversation = socket.assigns.conversation

    if conversation do
      updated_participants =
        Enum.map(conversation.participants, fn p ->
          if p.user_id == user_id do
            %{p | last_read_at: read_at}
          else
            p
          end
        end)

      updated_conversation = %{conversation | participants: updated_participants}

      {:noreply, assign(socket, :conversation, updated_conversation)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} socket={@socket}>
      <div class="max-w-6xl mx-auto px-4 py-8" data-theme={@classroom.theme}>
        <%!-- Header --%>
        <div class="mb-6 sm:mb-8">
          <.link
            navigate={~p"/classrooms"}
            class="text-secondary hover:text-primary text-sm flex items-center gap-1 mb-3 sm:mb-4 transition-colors"
          >
            <.icon name="hero-arrow-left" class="w-4 h-4" /> {gettext("Back to My Classrooms")}
          </.link>

          <div class="flex flex-col sm:flex-row sm:items-start sm:justify-between gap-4">
            <div class="flex-1 min-w-0">
              <h1 class="text-2xl sm:text-3xl font-bold text-base-content truncate">
                {@classroom.name}
              </h1>
              <p class="text-secondary max-w-2xl mt-1 sm:mt-2 text-sm sm:text-base">
                {@classroom.description || gettext("No description")}
              </p>
            </div>

            <%= if @membership do %>
              <button
                phx-click="leave_classroom"
                data-confirm={gettext("Are you sure you want to leave this classroom?")}
                class="btn btn-error btn-outline btn-sm self-start"
              >
                <.icon name="hero-arrow-right-on-rectangle" class="w-4 h-4 mr-1" /> {gettext("Leave")}
              </button>
            <% end %>
          </div>
        </div>

        <%= if @membership do %>
          <%!-- My Stats Card --%>
          <div class="card bg-gradient-to-br from-primary/10 to-secondary/10 border border-primary/20 mb-6 sm:mb-8">
            <div class="card-body p-4 sm:p-6">
              <div class="flex items-center gap-3 sm:gap-4">
                <div class="w-12 h-12 sm:w-16 sm:h-16 bg-primary/20 rounded-full flex items-center justify-center shrink-0">
                  <.icon name="hero-trophy" class="w-6 h-6 sm:w-8 sm:h-8 text-primary" />
                </div>
                <div class="min-w-0">
                  <p class="text-xs sm:text-sm text-secondary">{gettext("My Points")}</p>
                  <p class="text-2xl sm:text-3xl font-bold text-base-content">{@membership.points}</p>
                </div>
                <div class="ml-auto text-right">
                  <p class="text-xs sm:text-sm text-secondary">{gettext("Rank")}</p>
                  <p class="text-xl sm:text-2xl font-bold text-base-content">
                    #{get_rank(@members, @current_scope.current_user.id)}
                  </p>
                </div>
              </div>
            </div>
          </div>
        <% end %>

        <%!-- Tabs - Scrollable on mobile --%>
        <div class="border-b border-base-300 mb-6 overflow-x-auto">
          <div class="flex gap-1 min-w-max">
            <.tab_button
              active={@active_tab == "overview"}
              tab="overview"
              label={gettext("Overview")}
            />
            <.tab_button
              active={@active_tab == "rankings"}
              tab="rankings"
              label={gettext("Rankings")}
            />
            <.tab_button active={@active_tab == "lessons"} tab="lessons" label={gettext("Lessons")} />
            <.tab_button active={@active_tab == "tests"} tab="tests" label={gettext("Tests")} />
            <.tab_button active={@active_tab == "games"} tab="games" label={gettext("Games")} />
            <.tab_button active={@active_tab == "chat"} tab="chat" label={gettext("Chat")} />
          </div>
        </div>

        <%!-- Tab Content --%>
        <div class="min-h-[400px]">
          <%= case @active_tab do %>
            <% "overview" -> %>
              <.overview_tab
                classroom={@classroom}
                members={@members}
                current_user={@current_scope.current_user}
              />
            <% "rankings" -> %>
              <.rankings_tab members={@members} current_user={@current_scope.current_user} />
            <% "lessons" -> %>
              <.lessons_tab
                classroom={@classroom}
                custom_lessons={@custom_lessons}
                lesson_progress={@lesson_progress}
                current_user={@current_scope.current_user}
                lessons_filter={@lessons_filter}
                lessons_total_count={@lessons_total_count}
                lessons_page={@lessons_page}
                lessons_total_pages={@lessons_total_pages}
                copy_lesson_modal_open={@copy_lesson_modal_open}
                copy_lesson_id={@copy_lesson_id}
                copy_lesson_title={@copy_lesson_title}
              />
            <% "tests" -> %>
              <.tests_tab
                classroom={@classroom}
                published_tests={@published_tests}
                user_attempts={@user_attempts}
                current_user={@current_scope.current_user}
              />
            <% "games" -> %>
              <.games_tab
                classroom={@classroom}
                published_games={@published_games}
                game_sessions={@game_sessions}
                current_user={@current_scope.current_user}
              />
            <% "chat" -> %>
              <.chat_tab
                classroom={@classroom}
                conversation={@conversation}
                messages={@chat_messages}
                has_more={@chat_has_more}
                current_user={@current_scope.current_user}
                reply_to={@reply_to}
                preview_message={@preview_message}
                editing_message={@editing_message}
                typing_users={@chat_typing_users}
                chat_enter_sends={@chat_enter_sends}
                convert_emoticons={@convert_emoticons}
                message_reactions={@message_reactions}
                reaction_picker_message_id={@reaction_picker_message_id}
                link_preview_tick={@link_preview_tick}
                media_folder_open={@media_folder_open}
                media_filter={@media_filter}
                media_items={@media_items}
                media_has_more={@media_has_more}
                media_loading={@media_loading}
                dictionary_open={@dictionary_open}
                chat_dictionary={@chat_dictionary}
                dictionary_enabled={@dictionary_enabled}
                dictionary_active_tab={@dictionary_active_tab}
                dictionary_entries={@dictionary_entries}
                dictionary_entries_json={@dictionary_entries_json}
                dictionary_categories={@dictionary_categories}
                user_aliases={@user_aliases}
                user_aliases_json={@user_aliases_json}
                current_user_alias={@current_user_alias}
                dictionary_editing_entry={@dictionary_editing_entry}
                dictionary_add_from_message={@dictionary_add_from_message}
                dictionary_search={@dictionary_search}
                dictionary_selected_category={@dictionary_selected_category}
                dictionary_sort={@dictionary_sort}
                dictionary_page={@dictionary_page}
                dictionary_total_pages={@dictionary_total_pages}
                dictionary_total_entries={@dictionary_total_entries}
                ai_response_modal_open={@ai_response_modal_open}
                ai_mode={@ai_mode}
                ai_prompt={@ai_prompt}
                ai_response={@ai_response}
                ai_explanation={@ai_explanation}
              />
          <% end %>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ============================================================================
  # Tab Components
  # ============================================================================

  defp overview_tab(assigns) do
    ~H"""
    <div class="space-y-6">
      <%!-- Classroom Info --%>
      <div class="card bg-base-100 border border-base-300 shadow-sm">
        <div class="card-body">
          <h3 class="card-title text-base-content mb-4">About this Classroom</h3>
          <div class="space-y-3">
            <div class="flex justify-between items-center py-2 border-b border-base-200">
              <span class="text-secondary">Teacher</span>
              <span class="font-medium text-base-content">
                {display_name(@classroom.teacher, @current_user.id, @current_user.type == "admin")}
              </span>
            </div>
            <div class="flex justify-between items-center py-2 border-b border-base-200">
              <span class="text-secondary">Members</span>
              <span class="font-medium text-base-content">{length(@members)} students</span>
            </div>
            <div class="flex justify-between items-center py-2 border-b border-base-200">
              <span class="text-secondary">Created</span>
              <span class="text-base-content">
                {Calendar.strftime(@classroom.inserted_at, "%B %d, %Y")}
              </span>
            </div>
          </div>
        </div>
      </div>

      <%!-- Top Students --%>
      <div class="card bg-base-100 border border-base-300 shadow-sm">
        <div class="card-body">
          <h3 class="card-title text-base-content mb-4">Top Students</h3>
          <%= if @members == [] do %>
            <p class="text-secondary">No members yet.</p>
          <% else %>
            <div class="space-y-2">
              <%= for {member, index} <- Enum.take(@members, 5) |> Enum.with_index(1) do %>
                <div class={[
                  "flex items-center justify-between p-3 rounded-xl",
                  member.user_id == @current_user.id && "bg-primary/10"
                ]}>
                  <div class="flex items-center gap-3">
                    <span class={[
                      "w-8 h-8 rounded-lg flex items-center justify-center font-bold text-sm shrink-0",
                      index == 1 && "bg-yellow-100 text-yellow-700",
                      index == 2 && "bg-gray-200 text-gray-700",
                      index == 3 && "bg-orange-100 text-orange-700",
                      index > 3 && "bg-base-200 text-secondary"
                    ]}>
                      {index}
                    </span>
                    <.link
                      navigate={~p"/users/#{member.user.id}"}
                      class="flex items-center gap-3 min-w-0"
                    >
                      <% avatar_src =
                        (member.user.profile && member.user.profile.avatar) || member.user.avatar_url %>
                      <%= if avatar_src do %>
                        <div class="avatar shrink-0">
                          <div class="w-8 h-8 rounded-full">
                            <img src={avatar_src} alt="" class="object-cover" />
                          </div>
                        </div>
                      <% else %>
                        <div class="avatar placeholder shrink-0">
                          <div class="bg-primary text-primary-content rounded-full w-8 h-8 flex items-center justify-center">
                            <% initial =
                              if member.user.profile && member.user.profile.display_name,
                                do: String.first(member.user.profile.display_name) |> String.upcase(),
                                else:
                                  String.first(member.user.name || member.user.email)
                                  |> String.upcase() %>
                            <span class="text-xs">{initial}</span>
                          </div>
                        </div>
                      <% end %>
                      <span class={[
                        "truncate",
                        member.user_id == @current_user.id && "font-medium text-base-content"
                      ]}>
                        {display_name(member.user, @current_user.id, @current_user.type == "admin")}
                        <%= if member.user_id == @current_user.id do %>
                          <span class="badge badge-primary badge-sm ml-2">You</span>
                        <% end %>
                      </span>
                    </.link>
                  </div>
                  <span class="font-semibold text-base-content shrink-0">{member.points} pts</span>
                </div>
              <% end %>
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp rankings_tab(assigns) do
    ~H"""
    <div class="card bg-base-100 border border-base-300 shadow-sm">
      <div class="card-body p-4 sm:p-6">
        <div class="flex flex-col sm:flex-row justify-between items-start sm:items-center gap-3 mb-4">
          <h3 class="card-title text-lg sm:text-xl text-base-content">
            {gettext("Classroom Rankings")}
          </h3>
          <.link
            navigate={~p"/classrooms/#{@current_user.id}/rankings"}
            class="btn btn-primary btn-sm w-full sm:w-auto"
          >
            <.icon name="hero-chart-bar" class="w-4 h-4 mr-1" /> {gettext("Full Rankings")}
          </.link>
        </div>
        <%= if @members == [] do %>
          <p class="text-secondary">{gettext("No members yet.")}</p>
        <% else %>
          <div class="space-y-2">
            <%= for {member, index} <- Enum.with_index(@members, 1) do %>
              <div class={[
                "flex items-center justify-between p-3 sm:p-4 rounded-xl",
                member.user_id == @current_user.id && "bg-primary/10 border border-primary/30"
              ]}>
                <div class="flex items-center gap-2 sm:gap-4 min-w-0 flex-1">
                  <span class={[
                    "w-8 h-8 sm:w-10 sm:h-10 rounded-lg sm:rounded-xl flex items-center justify-center font-bold text-sm shrink-0",
                    index == 1 && "bg-yellow-100 text-yellow-700",
                    index == 2 && "bg-gray-200 text-gray-700",
                    index == 3 && "bg-orange-100 text-orange-700",
                    index > 3 && "bg-base-200 text-secondary"
                  ]}>
                    {index}
                  </span>
                  <.link
                    navigate={~p"/users/#{member.user.id}"}
                    class="flex items-center gap-3 min-w-0"
                  >
                    <% avatar_src =
                      (member.user.profile && member.user.profile.avatar) || member.user.avatar_url %>
                    <%= if avatar_src do %>
                      <div class="avatar shrink-0">
                        <div class="w-8 h-8 sm:w-10 sm:h-10 rounded-full">
                          <img src={avatar_src} alt="" class="object-cover" />
                        </div>
                      </div>
                    <% else %>
                      <div class="avatar placeholder shrink-0">
                        <div class="bg-primary text-primary-content rounded-full w-8 h-8 sm:w-10 sm:h-10 flex items-center justify-center">
                          <% initial =
                            if member.user.profile && member.user.profile.display_name,
                              do: String.first(member.user.profile.display_name) |> String.upcase(),
                              else:
                                String.first(member.user.name || member.user.email) |> String.upcase() %>
                          <span class="text-xs sm:text-sm">{initial}</span>
                        </div>
                      </div>
                    <% end %>
                    <div class="min-w-0">
                      <p class={[
                        "text-sm sm:text-base truncate",
                        member.user_id == @current_user.id && "font-medium text-base-content"
                      ]}>
                        {display_name(member.user, @current_user.id, @current_user.type == "admin")}
                        <%= if member.user_id == @current_user.id do %>
                          <span class="badge badge-primary badge-xs sm:badge-sm ml-1 sm:ml-2">
                            {gettext("You")}
                          </span>
                        <% end %>
                      </p>
                      <p class="text-xs sm:text-sm text-secondary">
                        {gettext("Joined")} {Calendar.strftime(
                          member.joined_at || member.inserted_at,
                          "%b %d, %Y"
                        )}
                      </p>
                    </div>
                  </.link>
                </div>
                <span class="font-bold text-base sm:text-lg text-base-content ml-2 shrink-0">
                  {member.points} {gettext("pts")}
                </span>
              </div>
            <% end %>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  attr :classroom, :map, required: true
  attr :custom_lessons, :list, required: true
  attr :lesson_progress, :list, required: true
  attr :current_user, :map, required: true
  attr :lessons_filter, :atom, required: true
  attr :lessons_total_count, :integer, required: true
  attr :lessons_page, :integer, required: true
  attr :lessons_total_pages, :integer, required: true
  attr :copy_lesson_modal_open, :boolean, required: true
  attr :copy_lesson_id, :any, required: true
  attr :copy_lesson_title, :any, required: true

  defp lessons_tab(assigns) do
    ~H"""
    <div class="space-y-4 sm:space-y-6">
      <%!-- Filter Buttons --%>
      <div class="flex flex-wrap gap-2">
        <.filter_button
          active={@lessons_filter == :all}
          label={gettext("All")}
          filter="all"
          count={@lessons_total_count}
        />
        <.filter_button
          active={@lessons_filter == :not_started}
          label={gettext("Not Started")}
          filter="not_started"
        />
        <.filter_button
          active={@lessons_filter == :in_progress}
          label={gettext("In Progress")}
          filter="in_progress"
        />
        <.filter_button
          active={@lessons_filter == :completed}
          label={gettext("Completed")}
          filter="completed"
        />
      </div>

      <%= if @custom_lessons == [] do %>
        <div class="card bg-base-100 border border-base-300 shadow-sm p-6 sm:p-8 text-center">
          <.icon
            name="hero-book-open"
            class="w-12 h-12 sm:w-16 sm:h-16 text-secondary/20 mx-auto mb-3 sm:mb-4"
          />
          <h3 class="text-lg sm:text-xl font-semibold text-base-content mb-2">
            {gettext("No Lessons Available")}
          </h3>
          <p class="text-secondary max-w-md mx-auto text-sm sm:text-base">
            {gettext(
              "Your teacher hasn't published any lessons to this classroom yet. Check back later!"
            )}
          </p>
        </div>
      <% else %>
        <div class="space-y-3 sm:space-y-4">
          <%= for classroom_lesson <- @custom_lessons do %>
            <% lesson = classroom_lesson.custom_lesson %>
            <% progress = get_lesson_progress_map(@lesson_progress, lesson.id) %>
            <% progress_status = progress.status %>
            <div class={[
              "card border shadow-sm hover:shadow-md transition-shadow",
              skill_level_card_bg(lesson.difficulty)
            ]}>
              <div class="card-body p-4 sm:p-6">
                <div class="flex flex-col sm:flex-row sm:items-start sm:justify-between gap-3 sm:gap-4">
                  <div class="flex-1 min-w-0">
                    <h3 class="card-title text-base sm:text-lg text-base-content mb-1">
                      {lesson.title}
                    </h3>
                    <div class="text-secondary text-sm mb-2 sm:mb-3 line-clamp-2">
                      {raw(render_markdown(lesson.description || gettext("No description")))}
                    </div>

                    <div class="flex flex-wrap gap-2 sm:gap-3 text-xs sm:text-sm">
                      <%= if lesson.lesson_subtype != "grammar" do %>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-bookmark" class="w-3 h-3 mr-1" />
                          {lesson.word_count} {gettext("words")}
                        </span>
                      <% end %>

                      <span class={[
                        "px-2 py-0.5 rounded-full border text-xs font-medium",
                        skill_level_color(lesson.difficulty)
                      ]}>
                        {skill_level_label(lesson.difficulty)}
                      </span>

                      <%= if lesson.requires_test do %>
                        <span
                          class="badge badge-info badge-sm"
                          title={gettext("Requires test to complete")}
                        >
                          <.icon name="hero-pencil" class="w-3 h-3 mr-1" /> {gettext("Test")}
                        </span>
                      <% end %>

                      <%= case progress_status do %>
                        <% "completed" -> %>
                          <span class="badge badge-success badge-sm">
                            <.icon name="hero-check" class="w-3 h-3 mr-1" /> {gettext("Completed")}
                          </span>
                        <% "in_progress" -> %>
                          <span class="badge badge-warning badge-sm">
                            <.icon name="hero-play" class="w-3 h-3 mr-1" /> {gettext("In Progress")}
                          </span>
                        <% _ -> %>
                          <span class="badge badge-ghost badge-sm">
                            {gettext("Not Started")}
                          </span>
                      <% end %>
                    </div>
                  </div>

                  <div class="sm:ml-4 self-start sm:self-auto">
                    <div class="flex items-center gap-2">
                      <%= if lesson.lesson_subtype != "grammar" do %>
                        <%!-- Copy to Word Set button --%>
                        <button
                          type="button"
                          phx-click="open_copy_modal"
                          phx-value-lesson_id={lesson.id}
                          phx-value-lesson_title={lesson.title}
                          class="btn btn-ghost btn-sm"
                          title={gettext("Copy words to word set")}
                        >
                          <.icon name="hero-document-plus" class="w-4 h-4" />
                        </button>
                      <% end %>

                      <%= case progress_status do %>
                        <% "completed" -> %>
                          <div class="flex items-center gap-2">
                            <span class="badge badge-success">
                              +{progress.points_earned} {gettext("pts")}
                            </span>
                            <.link
                              navigate={
                                ~p"/classrooms/#{@classroom.slug}/custom-lessons/#{lesson.slug}"
                              }
                              class="btn btn-secondary btn-sm"
                            >
                              <.icon name="hero-arrow-path" class="w-4 h-4 mr-1" /> {gettext("Review")}
                            </.link>
                          </div>
                        <% _ -> %>
                          <.link
                            navigate={
                              ~p"/classrooms/#{@classroom.slug}/custom-lessons/#{lesson.slug}"
                            }
                            class="btn btn-primary btn-sm sm:btn-md"
                          >
                            <%= if progress_status == "in_progress" do %>
                              <.icon name="hero-play" class="w-4 h-4 mr-1" /> {gettext("Continue")}
                            <% else %>
                              <.icon name="hero-book-open" class="w-4 h-4 mr-1" /> {gettext("Start")}
                            <% end %>
                          </.link>
                      <% end %>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          <% end %>
        </div>

        <%!-- Pagination --%>
        <%= if @lessons_total_pages > 1 do %>
          <div class="flex justify-center gap-2 pt-4">
            <%= for page_num <- 1..@lessons_total_pages do %>
              <button
                phx-click="change_lessons_page"
                phx-value-page={page_num}
                class={[
                  "btn btn-sm",
                  @lessons_page == page_num && "btn-primary",
                  @lessons_page != page_num && "btn-ghost"
                ]}
              >
                {page_num}
              </button>
            <% end %>
          </div>
        <% end %>

        <%!-- Copy to Word Set Modal --%>
        <%= if @copy_lesson_modal_open do %>
          <div class="fixed inset-0 bg-black/50 z-50 flex items-center justify-center p-4">
            <div class="bg-base-100 rounded-2xl shadow-xl max-w-md w-full p-6">
              <h3 class="text-xl font-bold text-base-content mb-4">
                {gettext("Copy to Word Set")}
              </h3>
              <p class="text-secondary mb-6">
                {gettext("Create a new word set from '%{lesson}'?", lesson: @copy_lesson_title)}
              </p>
              <p class="text-sm text-secondary mb-6">
                {gettext(
                  "All words from this lesson will be copied to a new word set with the same name and description."
                )}
              </p>
              <div class="flex gap-3 justify-end">
                <button
                  type="button"
                  phx-click="close_copy_modal"
                  class="btn btn-ghost"
                >
                  {gettext("Cancel")}
                </button>
                <button
                  type="button"
                  phx-click="confirm_copy_lesson"
                  class="btn btn-primary"
                >
                  {gettext("Confirm")}
                </button>
              </div>
            </div>
          </div>
        <% end %>
      <% end %>
    </div>
    """
  end

  defp get_lesson_progress_map(progress_map, lesson_id) do
    case Map.get(progress_map, lesson_id) do
      nil -> %{status: "not_started", points_earned: 0}
      progress when is_map(progress) -> progress
      status -> %{status: status, points_earned: 0}
    end
  end

  attr :active, :boolean, required: true
  attr :label, :string, required: true
  attr :filter, :string, required: true
  attr :count, :integer, default: nil

  defp filter_button(assigns) do
    ~H"""
    <button
      phx-click="filter_lessons"
      phx-value-filter={@filter}
      class={[
        "px-4 py-2 rounded-lg text-sm font-medium transition-colors",
        @active && "bg-primary text-primary-content",
        !@active && "bg-base-200 text-secondary hover:bg-base-300"
      ]}
    >
      {@label}
      <%= if @count do %>
        <span class="ml-1 opacity-75">({@count})</span>
      <% end %>
    </button>
    """
  end

  attr :classroom, :map, required: true
  attr :published_tests, :list, required: true
  attr :user_attempts, :list, required: true
  attr :current_user, :map, required: true

  defp tests_tab(assigns) do
    ~H"""
    <div class="space-y-3 sm:space-y-4">
      <%= if @published_tests == [] do %>
        <div class="card bg-base-100 border border-base-300 shadow-sm p-6 sm:p-8 text-center">
          <.icon
            name="hero-clipboard-document-list"
            class="w-12 h-12 sm:w-16 sm:h-16 text-secondary/20 mx-auto mb-3 sm:mb-4"
          />
          <h3 class="text-lg sm:text-xl font-semibold text-base-content mb-2">
            {gettext("No Tests Available")}
          </h3>
          <p class="text-secondary max-w-md mx-auto text-sm sm:text-base">
            {gettext(
              "Your teacher hasn't published any tests to this classroom yet. Check back later!"
            )}
          </p>
        </div>
      <% else %>
        <%= for classroom_test <- @published_tests do %>
          <div class="card bg-base-100 border border-base-300 shadow-sm hover:shadow-md transition-shadow">
            <div class="card-body p-4 sm:p-6">
              <div class="flex flex-col sm:flex-row sm:items-start sm:justify-between gap-3 sm:gap-4">
                <div class="flex-1 min-w-0">
                  <h3 class="card-title text-base sm:text-lg text-base-content mb-1">
                    {classroom_test.test.title}
                  </h3>
                  <p class="text-secondary text-sm mb-2 sm:mb-3">
                    {classroom_test.test.description || gettext("No description")}
                  </p>

                  <div class="flex flex-wrap gap-2 sm:gap-3 text-xs sm:text-sm">
                    <span class="badge badge-outline badge-sm">
                      <.icon name="hero-clock" class="w-3 h-3 mr-1" />
                      <%= if classroom_test.test.time_limit_seconds do %>
                        {format_duration(classroom_test.test.time_limit_seconds)}
                      <% else %>
                        {gettext("No time limit")}
                      <% end %>
                    </span>

                    <span class="badge badge-outline badge-sm">
                      <.icon name="hero-star" class="w-3 h-3 mr-1" />
                      {classroom_test.test.total_points} {gettext("points")}
                    </span>

                    <%= if classroom_test.max_attempts do %>
                      <span class="badge badge-outline badge-sm">
                        <.icon name="hero-arrow-path" class="w-3 h-3 mr-1" />
                        {classroom_test.max_attempts} {if classroom_test.max_attempts != 1,
                          do: gettext("attempts"),
                          else: gettext("attempt")}
                      </span>
                    <% end %>

                    <%= if classroom_test.due_date do %>
                      <% is_overdue =
                        DateTime.compare(classroom_test.due_date, DateTime.utc_now()) == :lt %>
                      <span class={[
                        "badge badge-sm",
                        is_overdue && "badge-error",
                        !is_overdue && "badge-warning"
                      ]}>
                        <.icon name="hero-calendar" class="w-3 h-3 mr-1" />
                        <%= if is_overdue do %>
                          {gettext("Overdue")}
                        <% else %>
                          {gettext("Due")} {Calendar.strftime(classroom_test.due_date, "%b %d")}
                        <% end %>
                      </span>
                    <% end %>
                  </div>
                </div>

                <div class="sm:ml-4 self-start sm:self-auto">
                  <% attempt = get_attempt_for_test(@user_attempts, classroom_test.test_id) %>
                  <%= case get_test_status(@classroom.id, @current_user.id, classroom_test.test_id, attempt) do %>
                    <% :not_started -> %>
                      <.link
                        navigate={
                          ~p"/classrooms/#{@classroom.slug}/tests/#{classroom_test.test.slug}"
                        }
                        class="btn btn-primary btn-sm sm:btn-md"
                      >
                        <.icon name="hero-play" class="w-4 h-4 mr-1" /> {gettext("Start Test")}
                      </.link>
                    <% :in_progress -> %>
                      <.link
                        navigate={
                          ~p"/classrooms/#{@classroom.slug}/tests/#{classroom_test.test.slug}"
                        }
                        class="btn btn-warning btn-sm sm:btn-md"
                      >
                        <.icon name="hero-play" class="w-4 h-4 mr-1" /> {gettext("Continue")}
                      </.link>
                    <% :completed -> %>
                      <span class="badge badge-success">
                        {gettext("Completed")} {attempt.score}/{attempt.max_score}
                      </span>
                    <% :timed_out -> %>
                      <span class="badge badge-error">{gettext("Timed Out")}</span>
                  <% end %>
                </div>
              </div>
            </div>
          </div>
        <% end %>
      <% end %>
    </div>
    """
  end

  attr :classroom, :map, required: true
  attr :published_games, :list, required: true
  attr :game_sessions, :map, required: true
  attr :current_user, :map, required: true

  defp games_tab(assigns) do
    ~H"""
    <div class="space-y-3 sm:space-y-4">
      <%= if @published_games == [] do %>
        <div class="card bg-base-100 border border-base-300 shadow-sm p-6 sm:p-8 text-center">
          <.icon
            name="hero-puzzle-piece"
            class="w-12 h-12 sm:w-16 sm:h-16 text-secondary/20 mx-auto mb-3 sm:mb-4"
          />
          <h3 class="text-lg sm:text-xl font-semibold text-base-content mb-2">
            {gettext("No Games Available")}
          </h3>
          <p class="text-secondary max-w-md mx-auto text-sm sm:text-base">
            {gettext(
              "Your teacher hasn't published any games to this classroom yet. Check back later!"
            )}
          </p>
        </div>
      <% else %>
        <%= for game <- @published_games do %>
          <% session = Map.get(@game_sessions, game.id) %>
          <div class={[
            "card shadow-sm hover:shadow-md transition-all",
            skill_level_card_bg(game.skill_level)
          ]}>
            <div class="card-body p-4 sm:p-6">
              <div class="flex flex-col sm:flex-row sm:items-start sm:justify-between gap-3 sm:gap-4">
                <div class="flex-1 min-w-0">
                  <div class="flex items-center gap-2 mb-1">
                    <h3 class="card-title text-base sm:text-lg text-base-content">
                      {game.name}
                    </h3>
                    <span class={[
                      "text-xs px-2 py-0.5 rounded-full border font-medium",
                      skill_level_color(game.skill_level)
                    ]}>
                      {skill_level_label(game.skill_level)}
                    </span>
                  </div>
                  <%= cond do %>
                    <% game.memory_card_game -> %>
                      <div class="flex flex-wrap gap-2 text-xs sm:text-sm">
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-squares-2x2" class="w-3 h-3 mr-1" />
                          {game.memory_card_game.board_size}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-heart" class="w-3 h-3 mr-1" />
                          {game.memory_card_game.max_attempts} {gettext("attempts")}
                        </span>
                      </div>
                    <% game.kana_memory_card_game -> %>
                      <div class="flex flex-wrap gap-2 text-xs sm:text-sm">
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-squares-2x2" class="w-3 h-3 mr-1" />
                          {game.kana_memory_card_game.board_size}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-heart" class="w-3 h-3 mr-1" />
                          {game.kana_memory_card_game.max_attempts} {gettext("attempts")}
                        </span>
                        <%= if game.kana_memory_card_game.require_reading do %>
                          <span class="badge badge-outline badge-sm">
                            <.icon name="hero-pencil" class="w-3 h-3 mr-1" />
                            {gettext("Reading")}
                          </span>
                        <% end %>
                      </div>
                    <% game.kana_falling_game -> %>
                      <div class="flex flex-wrap gap-2 text-xs sm:text-sm">
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-bolt" class="w-3 h-3 mr-1" />
                          {gettext("Speed")} {game.kana_falling_game.initial_speed}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-heart" class="w-3 h-3 mr-1" />
                          {game.kana_falling_game.lives} {gettext("lives")}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-language" class="w-3 h-3 mr-1" />
                          {length(game.kana_falling_game.selected_kana)} {gettext("kana")}
                        </span>
                      </div>
                    <% game.kanji_falling_game -> %>
                      <div class="flex flex-wrap gap-2 text-xs sm:text-sm">
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-bolt" class="w-3 h-3 mr-1" />
                          {gettext("Speed")} {game.kanji_falling_game.initial_speed}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-heart" class="w-3 h-3 mr-1" />
                          {game.kanji_falling_game.lives} {gettext("lives")}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-language" class="w-3 h-3 mr-1" />
                          {length(game.kanji_falling_game.selected_kanji)} {gettext("kanji")}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-pencil" class="w-3 h-3 mr-1" />
                          {game.kanji_falling_game.reading_type}
                        </span>
                      </div>
                    <% game.words_falling_game -> %>
                      <div class="flex flex-wrap gap-2 text-xs sm:text-sm">
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-bolt" class="w-3 h-3 mr-1" />
                          {gettext("Speed")} {game.words_falling_game.initial_speed}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-heart" class="w-3 h-3 mr-1" />
                          {game.words_falling_game.lives} {gettext("lives")}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-book-open" class="w-3 h-3 mr-1" />
                          {length(game.words_falling_game.selected_words)} {gettext("words")}
                        </span>
                      </div>
                    <% game.radical_hunt_game -> %>
                      <div class="flex flex-wrap gap-2 text-xs sm:text-sm">
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-magnifying-glass" class="w-3 h-3 mr-1" />
                          {gettext("Component")} {game.radical_hunt_game.component}
                        </span>
                        <span class="badge badge-outline badge-sm">
                          <.icon name="hero-clock" class="w-3 h-3 mr-1" />
                          {game.radical_hunt_game.timeout_seconds}s
                        </span>
                      </div>
                    <% true -> %>
                  <% end %>
                </div>

                <div class="sm:ml-4 self-start sm:self-auto">
                  <div class="flex items-center gap-2">
                    <% play_path =
                      cond do
                        game.type == "kana_falling" ->
                          ~p"/classrooms/#{@classroom.slug}/kana-falling-games/#{game.slug}"

                        game.type == "kanji_falling" ->
                          ~p"/classrooms/#{@classroom.slug}/kanji-falling-games/#{game.slug}"

                        game.type == "words_falling" ->
                          ~p"/classrooms/#{@classroom.slug}/words-falling-games/#{game.slug}"

                        game.type == "radical_hunt" ->
                          ~p"/classrooms/#{@classroom.slug}/radical-hunt-games/#{game.slug}"

                        true ->
                          ~p"/classrooms/#{@classroom.slug}/games/#{game.slug}"
                      end %>
                    <%= case get_game_status(session) do %>
                      <% :not_started -> %>
                        <.link
                          navigate={play_path}
                          class="btn btn-primary btn-sm sm:btn-md"
                        >
                          <.icon name="hero-play" class="w-4 h-4 mr-1" /> {gettext("Play")}
                        </.link>
                      <% :in_progress -> %>
                        <.link
                          navigate={play_path}
                          class="btn btn-warning btn-sm sm:btn-md"
                        >
                          <.icon name="hero-play" class="w-4 h-4 mr-1" /> {gettext("Continue")}
                        </.link>
                      <% :completed -> %>
                        <span class="badge badge-success">
                          {session.score} {gettext("pts")}
                        </span>
                        <.link
                          navigate={play_path}
                          class="btn btn-secondary btn-sm"
                        >
                          <.icon name="hero-arrow-path" class="w-4 h-4 mr-1" /> {gettext("Play Again")}
                        </.link>
                    <% end %>
                    <%= if game.type in ["kana_falling", "kanji_falling", "words_falling", "radical_hunt"] do %>
                      <%!-- No rankings link for falling games (shown on game over instead) --%>
                    <% else %>
                      <.link
                        navigate={~p"/classrooms/#{@classroom.slug}/games/#{game.slug}/rankings"}
                        class="btn btn-ghost btn-sm"
                      >
                        <.icon name="hero-trophy" class="w-4 h-4 mr-1" /> {gettext("Rankings")}
                      </.link>
                    <% end %>
                  </div>
                </div>
              </div>
            </div>
          </div>
        <% end %>
      <% end %>
    </div>
    """
  end

  attr :classroom, :map, required: true
  attr :conversation, :any, required: true
  attr :messages, :list, required: true
  attr :has_more, :boolean, required: true
  attr :current_user, :map, required: true
  attr :reply_to, :any, required: true
  attr :preview_message, :any, required: true
  attr :editing_message, :any, required: true
  attr :typing_users, :list, required: true
  attr :chat_enter_sends, :boolean, required: true
  attr :convert_emoticons, :boolean, required: true
  attr :message_reactions, :map, required: true
  attr :reaction_picker_message_id, :any, required: true
  attr :link_preview_tick, :any, required: true
  attr :media_folder_open, :boolean, required: true
  attr :media_filter, :string, required: true
  attr :media_items, :list, required: true
  attr :media_has_more, :boolean, required: true
  attr :media_loading, :boolean, required: true
  attr :dictionary_open, :boolean, default: false
  attr :chat_dictionary, :any, default: nil
  attr :dictionary_enabled, :boolean, default: false
  attr :dictionary_active_tab, :string, default: "entries"
  attr :dictionary_entries, :list, default: []
  attr :dictionary_entries_json, :string, default: "[]"
  attr :dictionary_categories, :list, default: []
  attr :user_aliases, :list, default: []
  attr :user_aliases_json, :string, default: "[]"
  attr :current_user_alias, :string, default: ""
  attr :dictionary_editing_entry, :any, default: nil
  attr :dictionary_add_from_message, :any, default: nil
  attr :dictionary_search, :string, default: ""
  attr :dictionary_selected_category, :string, default: nil
  attr :dictionary_sort, :string, default: "key_asc"
  attr :dictionary_page, :integer, default: 1
  attr :dictionary_total_pages, :integer, default: 1
  attr :dictionary_total_entries, :integer, default: 0
  attr :ai_response_modal_open, :boolean, default: false
  attr :ai_mode, :atom, default: :generate
  attr :ai_prompt, :string, default: nil
  attr :ai_response, :string, default: nil
  attr :ai_explanation, :string, default: nil

  defp chat_tab(assigns) do
    ~H"""
    <div class="max-w-2xl mx-auto flex flex-col classroom-chat-tab h-[calc(100dvh-14rem)] min-h-[400px]">
      <%= if @conversation do %>
        <div class="flex items-center justify-end gap-2 px-2 pb-2">
          <button
            type="button"
            phx-click="open_media_folder"
            class="p-2 text-base-content/40 hover:text-primary transition-colors"
            title={gettext("Media")}
          >
            <.icon name="hero-folder" class="w-5 h-5" />
          </button>
          <button
            type="button"
            phx-click="open_dictionary"
            class={[
              "p-2 transition-colors",
              if(@dictionary_enabled,
                do: "text-primary hover:text-primary/80",
                else: "text-base-content/40 hover:text-primary"
              )
            ]}
            title={gettext("Dictionary")}
          >
            <.icon name="hero-language" class="w-5 h-5" />
          </button>
        </div>
        <div class="flex flex-col flex-1 w-full relative">
          <.chat_media_folder
            open={@media_folder_open}
            filter={@media_filter}
            items={@media_items}
            has_more={@media_has_more}
            loading={@media_loading}
            current_user_id={@current_user.id}
            sender_name_fn={&chat_message_sender_name/2}
            time_formatter_fn={&format_message_time/1}
            can_manage_media={@classroom.teacher_id == @current_user.id}
            classroom_id={@classroom.id}
          />

          <.chat_dictionary_drawer
            open={@dictionary_open}
            dictionary={@chat_dictionary}
            enabled={@dictionary_enabled}
            active_tab={@dictionary_active_tab}
            entries={@dictionary_entries}
            categories={@dictionary_categories}
            aliases={@user_aliases}
            current_user={@current_user}
            editing_entry={@dictionary_editing_entry}
            add_from_message={@dictionary_add_from_message}
            search_query={@dictionary_search}
            selected_category={@dictionary_selected_category}
            sort={@dictionary_sort}
            page={@dictionary_page}
            total_pages={@dictionary_total_pages}
            total_entries={@dictionary_total_entries}
          />

          <.ai_response_modal
            open={@ai_response_modal_open}
            mode={@ai_mode}
            prompt={@ai_prompt}
            response={@ai_response}
            explanation={@ai_explanation}
          />

          <%!-- Messages Area --%>
          <div class="flex-1 relative overflow-hidden">
            <div
              id="classroom-chat-messages"
              class="absolute inset-0 overflow-y-auto px-3 py-2 space-y-1"
              phx-hook="ClassroomChatScroll"
            >
              <%!-- Drag & Drop Overlay --%>
              <div
                id="classroom-chat-drag-overlay"
                class="hidden absolute inset-0 z-50 bg-primary/10 border-2 border-dashed border-primary rounded-lg flex items-center justify-center pointer-events-none"
              >
                <div class="text-center">
                  <.icon name="hero-arrow-up-tray" class="w-12 h-12 text-primary mx-auto mb-2" />
                  <p class="text-lg font-medium text-primary">{gettext("Drop files here")}</p>
                </div>
              </div>

              <%!-- Load More Button --%>
              <%= if @has_more do %>
                <div class="flex justify-center py-2">
                  <button
                    phx-click="load_more_messages"
                    class="btn btn-ghost btn-xs text-secondary"
                  >
                    <.icon name="hero-arrow-up" class="w-3 h-3 mr-1" />
                    {gettext("Load more messages")}
                  </button>
                </div>
              <% end %>

              <%= for {message, index} <- Enum.with_index(@messages) do %>
                <% is_me = message.sender_id == @current_user.id %>
                <% is_teacher = message.sender_id == @classroom.teacher_id %>
                <% is_last_message = index == length(@messages) - 1 %>
                <% show_avatar =
                  index == length(@messages) - 1 ||
                    (Enum.at(@messages, index + 1) &&
                       Enum.at(@messages, index + 1).sender_id != message.sender_id) %>

                <%!-- Date Separator --%>
                <%= if index == 0 || !same_day?(message.inserted_at, Enum.at(@messages, index - 1).inserted_at) do %>
                  <div class="flex items-center justify-center my-3">
                    <span
                      class="text-xs text-base-content/40 bg-base-200 px-3 py-1 rounded-full"
                      data-local-time={DateTime.to_iso8601(message.inserted_at)}
                      data-local-time-type="date"
                    >
                      {format_message_date(message.inserted_at)}
                    </span>
                  </div>
                <% end %>

                <%!-- Reply Preview --%>
                <%= if message.reply_to_message do %>
                  <div class={[
                    "flex mb-1",
                    is_me && "justify-end",
                    not is_me && "justify-start"
                  ]}>
                    <button
                      type="button"
                      phx-click="jump_to_message"
                      phx-value-id={message.reply_to_message.id}
                      class={[
                        "max-w-[80%] px-3 py-1.5 rounded-lg text-xs text-left cursor-pointer",
                        "bg-base-200/70 text-base-content/60 border-l-2 border-primary/40",
                        "hover:bg-base-200 hover:border-primary/60 transition-colors"
                      ]}
                    >
                      <span class="font-medium text-primary/70">
                        {chat_sender_name(message.reply_to_message.sender, @current_user.id)}
                      </span>
                      <span class="truncate block">
                        <%= cond do %>
                          <% message.reply_to_message.is_deleted -> %>
                            {gettext("This message was deleted")}
                          <% message.reply_to_message.attachment_type == "image" -> %>
                            {gettext("📷 Image")}
                          <% message.reply_to_message.attachment_type == "voice" -> %>
                            {gettext("🎤 Voice message")}
                          <% message.reply_to_message.attachment_type == "audio" -> %>
                            {gettext("🔊 Audio")}
                          <% message.reply_to_message.attachment_type == "video" -> %>
                            {gettext("🎬 Video")}
                          <% message.reply_to_message.attachment_type == "document" -> %>
                            {gettext("📎 File")}
                          <% true -> %>
                            {render_message_content(
                              message.reply_to_message.content,
                              @convert_emoticons,
                              @current_user,
                              @link_preview_tick
                            )}
                        <% end %>
                      </span>
                    </button>
                  </div>
                <% end %>

                <div
                  id={"msg-#{message.id}"}
                  data-sender-id={message.sender_id}
                  class={[
                    "flex group/message",
                    is_me && "justify-end",
                    not is_me && "justify-start"
                  ]}
                >
                  <%= if not is_me do %>
                    <%= if show_avatar do %>
                      <a
                        href={~p"/users/#{message.sender_id}"}
                        target="_blank"
                        rel="noopener noreferrer"
                        class="shrink-0 self-end"
                      >
                        <%= if avatar = chat_avatar(message.sender) do %>
                          <img
                            src={avatar}
                            alt=""
                            class={[
                              "w-7 h-7 rounded-full object-cover mr-1.5",
                              is_teacher && "ring-2 ring-primary"
                            ]}
                          />
                        <% else %>
                          <div class={[
                            "w-7 h-7 rounded-full flex items-center justify-center mr-1.5",
                            is_teacher && "bg-primary text-primary-content ring-2 ring-primary",
                            not is_teacher && "bg-primary/10"
                          ]}>
                            <.icon name="hero-user" class="w-3.5 h-3.5 text-primary/50" />
                          </div>
                        <% end %>
                      </a>
                    <% else %>
                      <div class="w-7 mr-1.5 shrink-0"></div>
                    <% end %>
                  <% end %>

                  <div class="flex flex-col max-w-[85%] sm:max-w-[70%]">
                    <%= if not is_me do %>
                      <span class="text-[10px] text-base-content/40 px-1 mb-0.5 flex items-center gap-1">
                        {chat_sender_name(message.sender, @current_user.id)}
                        <%= if is_teacher do %>
                          <span class="badge badge-primary badge-xs">{gettext("Teacher")}</span>
                        <% end %>
                      </span>
                    <% end %>
                    <div class="flex items-end gap-1">
                      <% is_emoji_msg =
                        not is_nil(message.content) && emoji_only?(message.content) &&
                          is_nil(message.attachment_type) %>
                      <div class={[
                        "message-bubble relative rounded-2xl",
                        is_emoji_msg && "bg-transparent border-transparent text-base-content",
                        not is_emoji_msg && is_me &&
                          "bg-primary text-primary-content rounded-br-md border border-primary",
                        not is_emoji_msg && not is_me &&
                          "bg-accent/15 text-base-content rounded-bl-md border border-accent/30",
                        if(message.is_deleted,
                          do: "px-2.5 pt-0 pb-2.5",
                          else:
                            if(message.attachment_type in ["voice", "image", "audio", "document"],
                              do: "px-2.5 py-1.5",
                              else: "px-2.5 pt-0 pb-2.5"
                            )
                        )
                      ]}>
                        <%= cond do %>
                          <% message.is_deleted -> %>
                            <p class="text-[15px] leading-snug italic opacity-60">
                              {gettext("This message was deleted")}
                            </p>
                          <% message.attachment_type == "voice" && message.attachment_path -> %>
                            <div
                              id={"classroom-audio-#{message.id}"}
                              class="flex items-center gap-2"
                              phx-hook="ChatAudioPlayer"
                              data-src={message.attachment_path}
                              data-duration={message.duration_seconds || 0}
                            >
                              <button
                                type="button"
                                class="chat-audio-play w-8 h-8 rounded-full bg-primary/20 flex items-center justify-center hover:bg-primary/30 transition-colors shrink-0"
                              >
                                <.icon name="hero-play" class="w-4 h-4 chat-audio-play-icon" />
                                <.icon name="hero-pause" class="w-4 h-4 chat-audio-pause-icon hidden" />
                              </button>
                              <div class="flex-1 min-w-0">
                                <div class="chat-audio-progress h-1.5 bg-base-300/50 rounded-full overflow-hidden cursor-pointer">
                                  <div
                                    class="chat-audio-progress-bar h-full bg-primary rounded-full transition-all duration-100"
                                    style="width: 0%"
                                  >
                                  </div>
                                </div>
                                <div class="flex justify-between mt-0.5">
                                  <span class="chat-audio-current text-[10px] opacity-70 tabular-nums">
                                    0:00
                                  </span>
                                  <span class="chat-audio-duration text-[10px] opacity-70 tabular-nums">
                                    {format_audio_duration(message.duration_seconds)}
                                  </span>
                                </div>
                              </div>
                              <audio
                                class="chat-audio-el absolute w-0 h-0 opacity-0"
                                src={message.attachment_path}
                                preload="auto"
                              >
                              </audio>
                            </div>
                          <% message.attachment_type == "image" && message.attachment_path -> %>
                            <div class="relative group/image">
                              <a href={message.attachment_path} target="_blank">
                                <img
                                  src={message.attachment_path}
                                  class="max-w-[240px] max-h-[240px] rounded-lg object-cover"
                                  loading="lazy"
                                />
                              </a>
                              <a
                                href={message.attachment_path}
                                download
                                class="absolute bottom-1 right-1 p-1 rounded bg-black/50 text-white opacity-0 group-hover/image:opacity-100 transition-opacity"
                                title={gettext("Download")}
                              >
                                <.icon name="hero-arrow-down-tray" class="w-3.5 h-3.5" />
                              </a>
                            </div>
                          <% message.attachment_type == "audio" && message.attachment_path -> %>
                            <div
                              id={"classroom-audio-#{message.id}"}
                              class="flex items-center gap-2"
                              phx-hook="ChatAudioPlayer"
                              data-src={message.attachment_path}
                              data-duration={message.duration_seconds || 0}
                            >
                              <button
                                type="button"
                                class="chat-audio-play w-8 h-8 rounded-full bg-primary/20 flex items-center justify-center hover:bg-primary/30 transition-colors shrink-0"
                              >
                                <.icon name="hero-play" class="w-4 h-4 chat-audio-play-icon" />
                                <.icon name="hero-pause" class="w-4 h-4 chat-audio-pause-icon hidden" />
                              </button>
                              <div class="flex-1 min-w-0">
                                <div class="chat-audio-progress h-1.5 bg-base-300/50 rounded-full overflow-hidden cursor-pointer">
                                  <div
                                    class="chat-audio-progress-bar h-full bg-primary rounded-full transition-all duration-100"
                                    style="width: 0%"
                                  >
                                  </div>
                                </div>
                                <div class="flex justify-between mt-0.5">
                                  <span class="chat-audio-current text-[10px] opacity-70 tabular-nums">
                                    0:00
                                  </span>
                                  <span class="chat-audio-duration text-[10px] opacity-70 tabular-nums">
                                    {format_audio_duration(message.duration_seconds)}
                                  </span>
                                </div>
                              </div>
                              <audio
                                class="chat-audio-el absolute w-0 h-0 opacity-0"
                                src={message.attachment_path}
                                preload="auto"
                              >
                              </audio>
                            </div>
                          <% message.attachment_type == "video" && message.attachment_path -> %>
                            <div class="relative group/video">
                              <video
                                class="max-w-[320px] max-h-[240px] rounded-lg object-cover"
                                controls
                                preload="metadata"
                              >
                                <source
                                  src={message.attachment_path}
                                  type={video_mime_type(message.attachment_path)}
                                />
                                <a
                                  href={message.attachment_path}
                                  class="text-primary underline"
                                  download
                                >
                                  {gettext("Download video")}
                                </a>
                              </video>
                              <a
                                href={message.attachment_path}
                                download
                                class="absolute bottom-2 right-2 p-1.5 rounded bg-black/50 text-white opacity-0 group-hover/video:opacity-100 transition-opacity"
                                title={gettext("Download")}
                              >
                                <.icon name="hero-arrow-down-tray" class="w-3.5 h-3.5" />
                              </a>
                            </div>
                          <% message.attachment_type == "document" && message.attachment_path -> %>
                            <a
                              href={message.attachment_path}
                              download
                              class="flex items-center gap-2 px-3 py-2 rounded-lg bg-base-200/70 hover:bg-base-200 transition-colors group/doc"
                            >
                              <.icon
                                name="hero-document"
                                class="w-5 h-5 text-primary/70 group-hover/doc:text-primary transition-colors shrink-0"
                              />
                              <span class="text-sm truncate">
                                {message.content || gettext("File")}
                              </span>
                              <.icon
                                name="hero-arrow-down-tray"
                                class="w-4 h-4 text-base-content/40 group-hover/doc:text-primary transition-colors shrink-0"
                              />
                            </a>
                          <% is_emoji_msg -> %>
                            <p
                              id={"classroom-msg-content-#{message.id}"}
                              class="text-4xl leading-none py-1"
                            >
                              {render_message_content(
                                message.content,
                                @convert_emoticons,
                                @current_user,
                                @link_preview_tick
                              )}
                            </p>
                          <% true -> %>
                            <p
                              id={"classroom-msg-content-#{message.id}"}
                              class="text-[15px] leading-[17px] whitespace-pre-line break-words -mt-[5px]"
                            >
                              {render_message_content(
                                message.content,
                                @convert_emoticons,
                                @current_user,
                                @link_preview_tick
                              )}
                            </p>
                        <% end %>
                      </div>
                      <div class="relative message-actions shrink-0 self-center flex items-center gap-0.5">
                        <div
                          class="relative"
                          phx-click-away={
                            if @reaction_picker_message_id == message.id, do: "close_reaction_picker"
                          }
                        >
                          <button
                            type="button"
                            phx-click={
                              if @reaction_picker_message_id == message.id,
                                do: "close_reaction_picker",
                                else: "open_reaction_picker"
                            }
                            phx-value-id={message.id}
                            class="p-1.5 rounded-full text-base-content/30 hover:text-base-content/70 hover:bg-base-200 transition-colors"
                            title={gettext("React")}
                          >
                            <.icon name="hero-face-smile" class="w-4 h-4" />
                          </button>

                          <%!-- Reaction Picker --%>
                          <%= if @reaction_picker_message_id == message.id do %>
                            <div
                              id={"reaction-picker-#{message.id}"}
                              class={[
                                "absolute bottom-10 z-50 bg-base-100 border border-base-300 rounded-xl shadow-xl p-2 w-40 sm:w-48 max-w-[90vw]",
                                is_me && "right-0",
                                not is_me && "left-0"
                              ]}
                            >
                              <div class="flex flex-wrap gap-1 justify-center">
                                <% reaction_emojis = [
                                  "👍",
                                  "❤️",
                                  "😂",
                                  "😮",
                                  "😢",
                                  "🎉",
                                  "👏",
                                  "🔥",
                                  "😊",
                                  "😭",
                                  "🙏",
                                  "✨",
                                  "🥰",
                                  "🤔",
                                  "😅"
                                ] %>
                                <%= for emoji <- reaction_emojis do %>
                                  <button
                                    type="button"
                                    phx-click="toggle_reaction"
                                    phx-value-message_id={message.id}
                                    phx-value-emoji={emoji}
                                    class="text-xl hover:bg-base-200 rounded-lg transition-colors w-10 h-10 sm:w-11 sm:h-11 flex items-center justify-center"
                                  >
                                    {emoji}
                                  </button>
                                <% end %>
                              </div>
                            </div>
                          <% end %>
                        </div>
                        <button
                          type="button"
                          class="message-menu-btn p-1.5 rounded-full text-base-content/30 hover:text-base-content/70 hover:bg-base-200 transition-colors"
                          data-message-id={message.id}
                        >
                          <.icon name="hero-ellipsis-vertical" class="w-4 h-4" />
                        </button>

                        <div
                          class={[
                            "message-menu-dropdown hidden absolute z-30 bg-base-100 border border-base-300 rounded-xl shadow-lg py-1 min-w-[120px]",
                            is_me && "right-0",
                            not is_me && "left-0"
                          ]}
                          data-message-id={message.id}
                        >
                          <button
                            type="button"
                            phx-click="set_reply"
                            phx-value-id={message.id}
                            class="w-full px-3 py-2 text-left text-sm hover:bg-base-200 flex items-center gap-2 transition-colors"
                          >
                            <.icon name="hero-arrow-uturn-left" class="w-4 h-4" />
                            {gettext("Reply")}
                          </button>
                          <button
                            type="button"
                            class="add-to-dictionary-btn w-full px-3 py-2 text-left text-sm hover:bg-base-200 flex items-center gap-2 transition-colors"
                            data-action="add-to-dictionary"
                            data-message-id={message.id}
                          >
                            <.icon name="hero-book-open" class="w-4 h-4" />
                            {gettext("Dictionary")}
                          </button>
                          <%= if can_explain_message?(message) do %>
                            <button
                              type="button"
                              class="w-full px-3 py-2 text-left text-sm hover:bg-base-200 flex items-center gap-2 transition-colors"
                              data-action="explain-message"
                              data-message-id={message.id}
                            >
                              <.icon name="hero-language" class="w-4 h-4" />
                              {gettext("Explain")}
                            </button>
                          <% end %>
                          <%= if is_me && not message.is_deleted do %>
                            <%= if can_edit_message?(message, @current_user.id) do %>
                              <button
                                type="button"
                                phx-click="start_edit"
                                phx-value-id={message.id}
                                class="w-full px-3 py-2 text-left text-sm hover:bg-base-200 flex items-center gap-2 transition-colors"
                              >
                                <.icon name="hero-pencil" class="w-4 h-4" />
                                {gettext("Edit")}
                              </button>
                            <% end %>
                            <%= if can_delete_message?(message, @current_user.id) do %>
                              <button
                                type="button"
                                phx-click="delete_message"
                                phx-value-id={message.id}
                                data-confirm={gettext("Delete this message?")}
                                class="w-full px-3 py-2 text-left text-sm hover:bg-base-200 text-error flex items-center gap-2 transition-colors"
                              >
                                <.icon name="hero-trash" class="w-4 h-4" />
                                {gettext("Delete")}
                              </button>
                            <% end %>
                          <% end %>
                        </div>
                      </div>
                    </div>

                    <%!-- Reactions --%>
                    <% msg_reactions = Map.get(@message_reactions, message.id, %{}) %>
                    <%= if map_size(msg_reactions) > 0 do %>
                      <div
                        id={"reactions-#{message.id}"}
                        class={[
                          "flex flex-wrap gap-1 mt-1 px-1",
                          is_me && "justify-end",
                          not is_me && "justify-start"
                        ]}
                      >
                        <%= for {emoji, r} <- msg_reactions do %>
                          <button
                            type="button"
                            phx-click="toggle_reaction"
                            phx-value-message_id={message.id}
                            phx-value-emoji={emoji}
                            class={[
                              "inline-flex items-center gap-1 px-2 py-1 rounded-full text-xs border transition-colors",
                              r.me? && "bg-primary/15 border-primary/30 text-primary",
                              not r.me? &&
                                "bg-base-200/70 border-base-300 text-base-content/70 hover:bg-base-200"
                            ]}
                          >
                            <span>{emoji}</span>
                            <span class="text-[10px] font-medium">{r.count}</span>
                          </button>
                        <% end %>
                      </div>
                    <% end %>

                    <span class={[
                      "text-[10px] text-base-content/40 mt-0.5 px-1 flex items-center gap-1",
                      is_me && "justify-end",
                      not is_me && "justify-start"
                    ]}>
                      <span data-local-time={DateTime.to_iso8601(message.inserted_at)}>
                        {format_message_time(message.inserted_at)}
                      </span>
                      <%= if message.edited_at do %>
                        <span class="italic opacity-70">({gettext("edited")})</span>
                      <% end %>
                      <%= if is_me && is_last_message && not message.is_deleted do %>
                        <%= if message_read_by_others?(message, @conversation, @current_user.id) do %>
                          <span class="text-primary" title={gettext("Read")}>
                            <.icon name="hero-check" class="w-3 h-3" />
                            <.icon name="hero-check" class="w-3 h-3 -ml-1.5" />
                          </span>
                        <% else %>
                          <span class="opacity-50" title={gettext("Sent")}>
                            <.icon name="hero-check" class="w-3 h-3" />
                          </span>
                        <% end %>
                      <% end %>
                    </span>
                  </div>
                </div>
              <% end %>
            </div>

            <%= if @preview_message do %>
              <div
                id="classroom-message-preview-overlay"
                class="absolute inset-0 bg-base-100 z-20 flex flex-col"
                phx-hook="PreviewOverlay"
                phx-window-keydown="close_preview"
                phx-key="Escape"
              >
                <.classroom_message_preview_panel
                  message={@preview_message}
                  current_user={@current_user}
                  link_preview_tick={@link_preview_tick}
                />
              </div>
            <% end %>
          </div>

          <%!-- Reply Preview Bar --%>
          <%= if @reply_to do %>
            <div
              class="px-4 py-2 bg-base-200/50 border-t border-base-300 flex items-center gap-2 cursor-pointer"
              phx-click="preview_message"
              phx-value-id={@reply_to.id}
            >
              <div class="flex-1 min-w-0 hover:bg-base-200/60 rounded-lg transition-colors -mx-2 px-2 py-0.5">
                <p class="text-xs text-base-content/60">
                  {gettext("Replying to")}
                  <span class="font-medium text-base-content">
                    {chat_sender_name(@reply_to.sender, @current_user.id)}
                  </span>
                </p>
                <p class="text-sm text-base-content/80 truncate">
                  <%= cond do %>
                    <% @reply_to.is_deleted -> %>
                      {gettext("This message was deleted")}
                    <% @reply_to.attachment_type == "image" -> %>
                      {gettext("📷 Image")}
                    <% @reply_to.attachment_type == "voice" -> %>
                      {gettext("🎤 Voice message")}
                    <% @reply_to.attachment_type == "audio" -> %>
                      {gettext("🔊 Audio")}
                    <% @reply_to.attachment_type == "video" -> %>
                      {gettext("🎬 Video")}
                    <% @reply_to.attachment_type == "document" -> %>
                      {gettext("📎 File")}
                    <% true -> %>
                      {@reply_to.content}
                  <% end %>
                </p>
              </div>
              <button
                type="button"
                phx-click="cancel_reply"
                class="p-1 text-base-content/40 hover:text-base-content transition-colors"
              >
                <.icon name="hero-x-mark" class="w-4 h-4" />
              </button>
            </div>
          <% end %>

          <%!-- Edit Preview Bar --%>
          <%= if @editing_message do %>
            <div class="px-4 py-2 bg-info/5 border-t border-base-300 flex items-center gap-2">
              <.icon name="hero-pencil" class="w-4 h-4 text-info shrink-0" />
              <div class="flex-1 min-w-0">
                <p class="text-xs text-base-content/60">
                  {gettext("Editing message")}
                </p>
              </div>
              <button
                type="button"
                phx-click="cancel_edit"
                class="p-1 text-base-content/40 hover:text-base-content transition-colors"
              >
                <.icon name="hero-x-mark" class="w-4 h-4" />
              </button>
            </div>
          <% end %>

          <%!-- Input Area --%>
          <div
            id="classroom-chat-input"
            class="px-4 py-3 border-t border-base-300 bg-base-100 shrink-0 relative z-30"
            phx-hook="ClassroomChatInput"
            data-enter-sends={if @chat_enter_sends != false, do: "true", else: "false"}
            data-can-upload-video="true"
            data-dictionary-enabled={if @dictionary_enabled, do: "true", else: "false"}
            data-dictionary-entries={@dictionary_entries_json}
            data-user-aliases={@user_aliases_json}
            data-current-user-alias={@current_user_alias}
            data-teacher-user-id={@classroom.teacher_id}
          >
            <%!-- File Preview --%>
            <div id="classroom-file-preview" class="hidden mb-2 relative">
              <div class="flex items-center gap-2 px-3 py-2 rounded-lg bg-base-200/70 border border-base-300 max-w-fit">
                <.icon name="hero-document" class="w-5 h-5 text-primary/70" />
                <span id="classroom-file-preview-name" class="text-sm truncate max-w-[200px]"></span>
                <button
                  type="button"
                  id="classroom-file-cancel"
                  class="w-5 h-5 bg-error text-error-content rounded-full flex items-center justify-center text-xs shrink-0"
                >
                  <.icon name="hero-x-mark" class="w-3 h-3" />
                </button>
              </div>
            </div>

            <input
              type="file"
              id="classroom-file-input"
              accept="image/*,audio/*,video/*,application/pdf,text/plain,text/csv,application/json,text/markdown,application/vnd.openxmlformats-officedocument.wordprocessingml.document,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet,application/epub+zip"
              class="hidden"
            />

            <%!-- Emoji Picker Panel --%>
            <div
              id="classroom-emoji-panel"
              class="hidden absolute bottom-20 left-4 right-4 sm:left-auto sm:right-4 sm:w-72 bg-base-100 border border-base-300 rounded-xl shadow-lg p-3 z-20"
            >
              <% all_emojis = ~w[
                😀 😁 😂 🤣 😃 😄 😅 😆 😉 😊 😋 😎 😍 😘 😗 😙 😚 ☺️ 🙂 🤗 🤩 🤔 🤨 😐 😑 😶 🙄 😏 😣 😥 😮 🤐 😯 😪 😫 😴 😌 😛 😜 😝 🤤 😒 😓 😔 😕 🙃 🤑 😲 ☹️ 🙁 😖
                😞 😟 😤 😢 😭 😦 😧 😨 😩 🤯 😬 😰 😱 😳 🤪 😵 😡 😠 🤬 😷 🤒 🤕 🤢 🤮 🤧 😇 🤠 🤡 🤥 🤫 🤭 🧐 🤓 😈 👿 👹 👺 💀 👻 👽 🤖 💩 😺 😸 😹 😻 😼 😽 🙀 😿 😾 🥰
                🥳 🫡 ❤️ 💕 💔 👍 👎 🙏 🎉 🎊 🎵 🎮 🎲 🎯 🔥 ✨ 💯 ⭐ 🌈 🌙 🌸 🍀 🎌 🗾 🐱 🐶 🦊 🐼 🍜 🍱 🍡 🍣 🍙 🍥 🍘 🍮 🗡️ 🏴‍☠️ 🇧🇬 🇯🇵 🐭 🐹 🐰 🐻 🐨 🐯 🦁 🐮
                🐷 🐽 🐸 🐵 🙈 🙉 🙊 🐒 🐔 🐧 🐦 🐤 🐣 🐥 🦆 🦅 🦉 🦇 🐺 🐗 🐴 🦄 🐝 🐛 🦋 🐌 🐚 🐞 🐜 🦗 🕷 🕸 🦂 🐢 🐍 🦎 🦖 🦕 🐙 🦑 🦐 🦀 🐡 🐠 🐟 🐬 🐳 🐋 🦈 🐊 🐅 🐆
                🦓 🦍 🐘 🦏 🐪 🐫 🦒 🐃 🐂 🐄 🐎 🐖 🐏 🐑 🐐 🦌 🐕 🐩 🐈 🐓 🦃 🕊 🐇 🐁 🐀 🐿 🦔 🐾 🐉 🐲 🌵 🎄 🌲 🌳 🌴 🌱 🌿 ☘️ 🍃 🍂 🍁 🍄 🌾 💐 🌷 🌹 🥀 🌺 🌼 🌻 🌞
                🌝 🌛 🌜 🌚 🌕 🌖 🌗 🌘 🌑 🌒 🌓 🌔 🌎 🌍 🌏 💫 ⭐️ 🌟 ⚡️ ☄️ 💥 🌪 ☀️ 🌤 ⛅️ 🌥 ☁️ 🌦 🌧 ⛈ 🌩 🌨 ❄️ ☃️ ⛄️ 🌬 💨 💧 💦 ☔️ ☂️ 🌊 🌫 🍏 🍎 🍐
                🍊 🍋 🍌 🍉 🍇 🍓 🍈 🍒 🍑 🍍 🥥 🥝 🍅 🍆 🥑 🥦 🥒 🌶 🌽 🥕 🥔 🍠 🥐 🍞 🥖 🥨 🧀 🥚 🍳 🥞 🥓 🥩 🍗 🍖 🌭 🍔 🍟 🍕 🥪 🥙 🌮 🌯 🥗 🥘 🥫 🍝 🍲 🍛 🥟 🍤 🍚 🥠
                🍢 🍧 🍨 🍦 🥧 🍰 🎂 🍭 🍬 🍫 🍿 🍩 🍪 🌰 🥜 🍯 🥛 🍼 ☕️ 🍵 🥤 🍶 🍺 🍻 🥂 🍷 🥃 🍸 🍹 🍾 🥄 🍴 🍽 🥣 🥡 🥢
              ] ++ [":ouroboros:", ":medoru:"] %>
              <% pages = Enum.chunk_every(all_emojis, 48) %>
              <div class="emoji-pages">
                <%= for {page_emojis, page_idx} <- Enum.with_index(pages) do %>
                  <div
                    class={["emoji-page grid grid-cols-8 gap-2", page_idx != 0 && "hidden"]}
                    data-page={page_idx}
                  >
                    <%= for emoji <- page_emojis do %>
                      <%= if emoji in [":medoru:", ":ouroboros:"] do %>
                        <button
                          type="button"
                          data-emoji={emoji}
                          class="hover:bg-base-200 rounded-lg p-1 transition-colors flex items-center justify-center"
                        >
                          <img
                            src={
                              if emoji == ":medoru:",
                                do: "/favicon.png",
                                else: "/images/ouroboros.png"
                            }
                            class="w-6 h-6 object-contain pointer-events-none"
                          />
                        </button>
                      <% else %>
                        <button
                          type="button"
                          data-emoji={emoji}
                          class="text-2xl hover:bg-base-200 rounded-lg p-1 transition-colors"
                        >
                          {emoji}
                        </button>
                      <% end %>
                    <% end %>
                  </div>
                <% end %>
              </div>
              <div class="flex justify-between items-center mt-2 pt-2 border-t border-base-300">
                <button type="button" class="emoji-page-prev btn btn-ghost btn-xs" disabled>
                  <.icon name="hero-chevron-left" class="w-4 h-4" />
                </button>
                <span class="emoji-page-info text-xs text-base-content/60">1 / {length(pages)}</span>
                <button type="button" class="emoji-page-next btn btn-ghost btn-xs">
                  <.icon name="hero-chevron-right" class="w-4 h-4" />
                </button>
              </div>
            </div>

            <div class="flex flex-col sm:flex-row items-stretch sm:items-end gap-2">
              <div class="flex-1 relative">
                <textarea
                  id="classroom-chat-textarea"
                  placeholder={gettext("Type a message...")}
                  rows="1"
                  class="w-full px-4 py-3 bg-base-200 border-0 rounded-2xl text-base-content placeholder:text-base-content/40 focus:outline-none focus:ring-2 focus:ring-primary/20 resize-none max-h-32 sm:max-h-96"
                ></textarea>
              </div>
              <div class="flex items-center gap-1 shrink-0 flex-wrap">
                <div
                  id="classroom-voice-recorder"
                  phx-hook="ChatVoiceRecorder"
                  class="relative flex items-center"
                >
                  <button
                    id="chat-voice-button"
                    type="button"
                    class="btn btn-ghost btn-circle w-10 h-10 text-base-content/60 hover:text-primary"
                    title={gettext("Voice message")}
                  >
                    <.icon name="hero-microphone" class="w-5 h-5" />
                  </button>
                  <button
                    id="chat-mic-picker-button"
                    type="button"
                    class="absolute -top-1 -right-1 w-4 h-4 bg-base-200 hover:bg-primary hover:text-primary-content rounded-full flex items-center justify-center text-[10px] transition-colors"
                    title={gettext("Select microphone")}
                  >
                    <.icon name="hero-chevron-down" class="w-3 h-3" />
                  </button>
                  <span
                    id="chat-voice-status"
                    class="hidden absolute -top-2 -right-2 bg-error text-error-content text-xs font-bold px-1.5 py-0.5 rounded-full"
                  >
                    0s
                  </span>
                  <div
                    id="chat-mic-picker"
                    class="hidden absolute bottom-12 right-0 w-64 bg-base-100 border border-base-300 rounded-xl shadow-lg p-2 z-20 max-h-48 overflow-y-auto"
                  >
                    <p class="text-xs text-base-content/60 px-2 py-1 font-medium">
                      {gettext("Select microphone")}
                    </p>
                    <div id="chat-mic-picker-list" class="space-y-1"></div>
                  </div>
                </div>
                <button
                  id="classroom-attachment-button"
                  type="button"
                  class="btn btn-ghost btn-circle w-10 h-10 text-base-content/60 hover:text-primary"
                  title={gettext("Send file")}
                >
                  <.icon name="hero-paper-clip" class="w-5 h-5" />
                </button>
                <button
                  id="classroom-emoji-button"
                  type="button"
                  class="btn btn-ghost btn-circle w-10 h-10 text-base-content/60 hover:text-primary"
                  title={gettext("Emoji")}
                >
                  <.icon name="hero-face-smile" class="w-5 h-5" />
                </button>
                <button
                  id="classroom-chat-send-button"
                  type="button"
                  class="btn btn-primary btn-circle w-10 h-10"
                >
                  <.icon name="hero-paper-airplane" class="w-5 h-5" />
                </button>
              </div>
            </div>
          </div>
        </div>
      <% else %>
        <div class="card bg-base-100 border border-base-300 shadow-sm p-6 sm:p-8 text-center w-full">
          <.icon
            name="hero-chat-bubble-left-right"
            class="w-12 h-12 sm:w-16 sm:h-16 text-secondary/20 mx-auto mb-3 sm:mb-4"
          />
          <h3 class="text-lg sm:text-xl font-semibold text-base-content mb-2">
            {gettext("Chat Unavailable")}
          </h3>
          <p class="text-secondary max-w-md mx-auto text-sm sm:text-base">
            {gettext("The classroom chat could not be loaded. Please try again later.")}
          </p>
        </div>
      <% end %>
    </div>
    """
  end

  defp chat_avatar(sender) do
    user = sender

    if user do
      (user.profile && user.profile.avatar) || user.avatar_url
    end
  end

  defp chat_sender_name(sender, current_user_id) do
    user = sender

    if user do
      name = Social.display_name_for_viewer(user, current_user_id)

      if user.id == current_user_id do
        gettext("You")
      else
        name
      end
    else
      gettext("Unknown")
    end
  end

  defp chat_message_sender_name(message, current_user_id) do
    chat_sender_name(message.sender, current_user_id)
  end

  defp format_message_time(%DateTime{} = dt) do
    Calendar.strftime(dt, "%H:%M")
  end

  defp format_message_date(%DateTime{} = dt) do
    Calendar.strftime(dt, "%B %d, %Y")
  end

  defp same_day?(%DateTime{} = a, %DateTime{} = b) do
    DateTime.to_date(a) == DateTime.to_date(b)
  end

  defp begin_edit(socket, message) do
    socket
    |> assign(:editing_message, message)
    |> push_event("start_edit_text", %{text: message.content, message_id: message.id})
  end

  defp can_edit_message?(message, current_user_id) do
    Chat.can_edit_message?(message, current_user_id)
  end

  defp can_delete_message?(message, current_user_id) do
    Chat.can_delete_message?(message, current_user_id)
  end

  defp can_explain_message?(message) do
    not message.is_deleted and
      is_nil(message.attachment_path) and
      (is_binary(message.content) or not is_nil(message.ciphertext))
  end

  defp reset_ai_modal(socket) do
    socket
    |> assign(:ai_response_modal_open, false)
    |> assign(:ai_mode, :generate)
    |> assign(:ai_message_id, nil)
    |> assign(:ai_translation, nil)
    |> assign(:ai_prompt, nil)
    |> assign(:ai_response, nil)
    |> assign(:ai_explanation, nil)
  end

  defp explain_author_context(socket, message_id) do
    current_user_id = socket.assigns.current_scope.current_user.id
    message = Enum.find(socket.assigns.chat_messages, &(&1.id == message_id))

    if message && message.sender_id != current_user_id do
      case Social.get_relation(current_user_id, message.sender_id) do
        nil -> nil
        relation -> author_info_from_relation(relation)
      end
    end
  end

  defp author_info_from_relation(relation) do
    target_user = relation.target_user
    profile = target_user && target_user.profile

    %{
      name:
        (profile && profile.display_name) || (target_user && target_user.name) ||
          gettext("Unknown"),
      gender: gender_label(profile && profile.gender),
      relationship_type: relation.relationship_type,
      address_style: relation.address_style,
      description: relation.description,
      nicknames: relation.nicknames || []
    }
  end

  defp gender_label(0), do: gettext("Male")
  defp gender_label(1), do: gettext("Female")
  defp gender_label(2), do: gettext("Other")
  defp gender_label(_), do: nil

  defp message_read_by_others?(message, conversation, current_user_id) do
    other_participants = Enum.reject(conversation.participants, &(&1.user_id == current_user_id))

    Enum.any?(other_participants, fn participant ->
      participant.last_read_at &&
        DateTime.compare(participant.last_read_at, message.inserted_at) != :lt
    end)
  end

  defp format_audio_duration(nil), do: "0:00"

  defp format_audio_duration(seconds) when seconds < 60,
    do: "0:#{String.pad_leading("#{seconds}", 2, "0")}"

  defp format_audio_duration(seconds) do
    m = div(seconds, 60)
    s = rem(seconds, 60)
    "#{m}:#{String.pad_leading("#{s}", 2, "0")}"
  end

  defp emoji_only?(nil), do: false

  defp emoji_only?(text) do
    trimmed = String.trim(text)

    trimmed != "" and
      String.replace(
        trimmed,
        ~r/[\s\x{1F600}-\x{1F64F}\x{1F300}-\x{1F5FF}\x{1F680}-\x{1F6FF}\x{1F1E0}-\x{1F1FF}\x{2600}-\x{26FF}\x{2700}-\x{27BF}\x{1F900}-\x{1F9FF}\x{1F004}\x{1F0CF}\x{1F170}-\x{1F251}\x{238C}\x{2B50}\x{2B55}\x{2764}\x{2795}-\x{2797}\x{27A1}\x{27B0}\x{27BF}\x{2B05}-\x{2B07}\x{3030}\x{303D}\x{3297}\x{3299}\x{23F0}-\x{23F3}\x{23E9}-\x{23EF}\x{1F18E}\x{00A9}\x{00AE}\x{FE0F}\x{200D}\x{1F3FB}-\x{1F3FF}]/u,
        ""
      )
      |> String.replace(":medoru:", "")
      |> String.replace(":ouroboros:", "")
      |> String.trim() == ""
  end

  defp render_message_content(text, convert_emoticons, viewer, link_preview_tick)
  defp render_message_content(nil, _convert, _viewer, _link_preview_tick), do: ""

  defp render_message_content(text, convert_emoticons, viewer, link_preview_tick) do
    # Check for /grammar command first
    case parse_grammar_command(text) do
      {:ok, grammar_text} ->
        case Content.get_grammar_definition_by_title(grammar_text) do
          nil ->
            render_message_body(text, convert_emoticons, viewer, link_preview_tick)

          grammar ->
            GrammarChatPreview.render_html(%{grammar: grammar})
        end

      :error ->
        # Check for /word command
        case parse_word_command(text) do
          {:ok, word_text} ->
            case Content.get_word_by_text_or_meaning_or_conjugation(word_text) do
              nil ->
                render_message_body(text, convert_emoticons, viewer, link_preview_tick)

              word ->
                if MatureContent.mature_word_visible_to_user?(word, viewer) do
                  WordChatPreview.render_html(%{word: word})
                else
                  WordChatPreview.render_html(%{blocked: true})
                end
            end

          :error ->
            # Check for /kanji command
            case parse_kanji_command(text) do
              {:ok, character} ->
                case Content.get_kanji_by_character(character) do
                  nil ->
                    render_message_body(text, convert_emoticons, viewer, link_preview_tick)

                  kanji ->
                    locale = Gettext.get_locale(MedoruWeb.Gettext)
                    assigns = KanjiChatPreview.build_preview_assigns(kanji, locale)
                    KanjiChatPreview.render_html(assigns)
                end

              :error ->
                render_message_body(text, convert_emoticons, viewer, link_preview_tick)
            end
        end
    end
  end

  defp render_message_body(text, convert_emoticons, viewer, _link_preview_tick) do
    pipe_matches = Regex.scan(~r/\|([^|]+)\|/, text, return: :index)
    bracket_matches = Regex.scan(~r/\[\[([^\]]+)\]\]/, text, return: :index)
    corner_matches = Regex.scan(~r/「([^」]+)」/u, text, return: :index)
    grammar_matches = Regex.scan(~r/\\([^\/]+)\//, text, return: :index)

    matches =
      (Enum.map(pipe_matches, &{:word, &1}) ++
         Enum.map(bracket_matches, &{:word, &1}) ++
         Enum.map(corner_matches, &{:word, &1}) ++
         Enum.map(grammar_matches, &{:grammar, &1}))
      |> Enum.sort_by(fn {_, [{match_start, _}, _]} -> match_start end)

    if matches == [] do
      rendered = render_text_segment(text, convert_emoticons)
      append_link_preview(rendered, text)
    else
      segments = build_tagged_segments(text, matches, 0, [])

      rendered =
        Enum.flat_map(segments, fn
          {:text, segment_text} ->
            render_text_segment(segment_text, convert_emoticons)

          {:word, word_text} ->
            case Content.get_word_by_text_or_meaning_or_conjugation(word_text) do
              nil ->
                [Phoenix.HTML.html_escape(word_text)]

              word ->
                if MatureContent.mature_word_visible_to_user?(word, viewer) do
                  word_path = word_path(word)
                  {:safe, escaped} = Phoenix.HTML.html_escape(word_text)

                  [
                    {:safe,
                     ~s|<a href="#{word_path}" target="_blank" rel="noopener noreferrer" class="underline decoration-2 underline-offset-2 hover:opacity-80">#{escaped}</a>|}
                  ]
                else
                  [
                    {:safe, ~s|<span class="text-error text-sm">unsafe content detected</span>|}
                  ]
                end
            end

          {:grammar, grammar_text} ->
            case Content.get_grammar_definition_by_title(grammar_text) do
              nil ->
                {:safe, escaped} = Phoenix.HTML.html_escape("\\#{grammar_text}/")
                [escaped]

              grammar ->
                grammar_path = ~p"/grammars/#{grammar.slug}"
                {:safe, escaped} = Phoenix.HTML.html_escape(grammar_text)

                [
                  {:safe,
                   ~s|<a href="#{grammar_path}" target="_blank" rel="noopener noreferrer" class="underline decoration-2 underline-offset-2 hover:opacity-80">#{escaped}</a>|}
                ]
            end
        end)

      append_link_preview(rendered, text)
    end
  end

  defp append_link_preview(rendered, text) when is_list(rendered) do
    case LinkPreviews.cached_preview_for_text(text) do
      nil ->
        rendered

      preview ->
        assigns = %{preview: preview, __changed__: %{}}

        card_html =
          LinkPreviewCard.link_preview_card(assigns)
          |> Phoenix.HTML.Safe.to_iodata()
          |> IO.iodata_to_binary()

        rendered ++ [{:safe, ~s|<div class="mt-2">#{card_html}</div>|}]
    end
  end

  defp build_tagged_segments(text, [], pos, acc) do
    remaining =
      if pos < byte_size(text), do: binary_part(text, pos, byte_size(text) - pos), else: ""

    acc = if remaining != "", do: [{:text, remaining} | acc], else: acc
    Enum.reverse(acc)
  end

  defp build_tagged_segments(
         text,
         [{tag, [{match_start, match_len}, {cap_start, cap_len}]} | rest],
         pos,
         acc
       ) do
    before_len = match_start - pos
    before_text = if before_len > 0, do: binary_part(text, pos, before_len), else: ""
    captured_text = binary_part(text, cap_start, cap_len)

    acc = if before_text != "", do: [{:text, before_text} | acc], else: acc
    acc = [{tag, captured_text} | acc]

    build_tagged_segments(text, rest, match_start + match_len, acc)
  end

  defp render_text_segment(text, convert_emoticons) do
    url_regex = ~r/https?:\/\/[^\s<>"{}|\\^`\[\]]+/

    Regex.split(~r/(:medoru:|:ouroboros:)/, text, include_captures: true, trim: true)
    |> Enum.flat_map(fn
      ":medoru:" ->
        [
          {:safe,
           ~s|<img src="/favicon.png" class="medoru-emoji inline align-text-bottom" alt="medoru" />|}
        ]

      ":ouroboros:" ->
        [
          {:safe,
           ~s|<img src="/images/ouroboros.png" class="medoru-emoji inline align-text-bottom" alt="ouroboros" />|}
        ]

      part ->
        Regex.split(url_regex, part, include_captures: true, trim: true)
        |> Enum.map(fn
          "" ->
            ""

          segment ->
            cond do
              Regex.match?(url_regex, segment) ->
                case MedoruWeb.YoutubeEmbed.video_id(segment) do
                  {:ok, video_id} ->
                    {:safe, MedoruWeb.YoutubeEmbed.embed_html(video_id)}

                  :error ->
                    href = LinkPreviews.Fetcher.normalize_url(segment)
                    display = LinkPreviews.Fetcher.display_url(segment)

                    {:safe, escaped_href} = Phoenix.HTML.html_escape(href)
                    {:safe, escaped_display} = Phoenix.HTML.html_escape(display)

                    {:safe,
                     ~s|<a href="#{escaped_href}" target="_blank" rel="noopener noreferrer" class="underline break-all text-blue-300 hover:text-blue-200">#{escaped_display}</a>|}
                end

              true ->
                segment =
                  if convert_emoticons,
                    do: MedoruWeb.ChatEmoticons.replace(segment),
                    else: segment

                Phoenix.HTML.html_escape(segment)
            end
        end)
    end)
  end

  defp parse_kanji_command(text) do
    case text do
      "/kanji " <> rest -> parse_kanji_rest(rest)
      "/k " <> rest -> parse_kanji_rest(rest)
      "\\kanji " <> rest -> parse_kanji_rest(rest)
      "\\k " <> rest -> parse_kanji_rest(rest)
      _ -> :error
    end
  end

  defp parse_kanji_rest(rest) do
    rest = String.trim(rest)
    if valid_kanji_command?(rest), do: {:ok, rest}, else: :error
  end

  defp valid_kanji_command?(<<char::utf8>>) when char in 0x4E00..0x9FFF, do: true
  defp valid_kanji_command?(<<char::utf8>>) when char in 0x3400..0x4DBF, do: true
  defp valid_kanji_command?(_), do: false

  defp parse_grammar_command(text) do
    case text do
      "/grammar " <> rest -> parse_command_rest(rest)
      "/g " <> rest -> parse_command_rest(rest)
      "\\grammar " <> rest -> parse_command_rest(rest)
      "\\g " <> rest -> parse_command_rest(rest)
      _ -> :error
    end
  end

  defp parse_word_command(text) do
    case text do
      "/word " <> rest -> parse_command_rest(rest)
      "/w " <> rest -> parse_command_rest(rest)
      "\\word " <> rest -> parse_command_rest(rest)
      "\\w " <> rest -> parse_command_rest(rest)
      _ -> :error
    end
  end

  defp parse_command_rest(rest) do
    rest = String.trim(rest)
    if rest != "", do: {:ok, rest}, else: :error
  end

  defp get_game_status(nil), do: :not_started
  defp get_game_status(%{status: :in_progress}), do: :in_progress
  defp get_game_status(%{status: :completed}), do: :completed
  defp get_game_status(%{status: "in_progress"}), do: :in_progress
  defp get_game_status(%{status: "completed"}), do: :completed
  defp get_game_status(_), do: :not_started

  defp can_take_test?(classroom_id, user_id, test_id) do
    Classrooms.can_take_test?(classroom_id, user_id, test_id)
  end

  defp get_attempt_for_test(attempts, test_id) do
    Enum.find(attempts, &(&1.test_id == test_id))
  end

  defp get_test_status(classroom_id, user_id, test_id, nil) do
    if can_take_test?(classroom_id, user_id, test_id) do
      :not_started
    else
      :not_started
    end
  end

  defp get_test_status(_classroom_id, _user_id, _test_id, attempt) do
    case attempt.status do
      "in_progress" -> :in_progress
      "completed" -> :completed
      "timed_out" -> :timed_out
      _ -> :completed
    end
  end

  defp format_duration(seconds) when seconds < 60 do
    "#{seconds}s"
  end

  defp format_duration(seconds) when seconds < 3600 do
    "#{div(seconds, 60)}m"
  end

  defp format_duration(seconds) do
    hours = div(seconds, 3600)
    mins = rem(seconds, 3600) |> div(60)
    "#{hours}h #{mins}m"
  end

  # ============================================================================
  # Helper Components
  # ============================================================================

  attr :active, :boolean, required: true
  attr :tab, :string, required: true
  attr :label, :string, required: true

  defp tab_button(assigns) do
    ~H"""
    <button
      phx-click="change_tab"
      phx-value-tab={@tab}
      class={[
        "px-3 sm:px-4 py-3 text-sm font-medium border-b-2 transition-colors whitespace-nowrap",
        @active && "border-primary text-primary",
        !@active && "border-transparent text-secondary hover:text-base-content hover:border-base-300"
      ]}
    >
      {@label}
    </button>
    """
  end

  defp get_rank(members, user_id) do
    members
    |> Enum.with_index(1)
    |> Enum.find(fn {member, _index} -> member.user_id == user_id end)
    |> case do
      nil -> "-"
      {_member, index} -> index
    end
  end

  defp skill_level_color(level),
    do: Map.get(@skill_level_colors, level, "bg-base-200 text-base-content border-base-300")

  defp skill_level_label(level), do: Map.get(@skill_level_labels, level, "")

  defp skill_level_card_bg(level),
    do: Map.get(@skill_level_card_bgs, level, "bg-base-100 border-base-300 hover:border-primary")

  defp render_markdown(text) when is_binary(text) do
    case Earmark.as_html(text, escape: false, smartypants: false) do
      {:ok, html, _} -> html
      {:error, html, _} -> html
    end
  end

  defp render_markdown(nil), do: ""

  attr :message, :map, required: true
  attr :current_user, :map, required: true
  attr :link_preview_tick, :any, required: true

  defp classroom_message_preview_panel(assigns) do
    ~H"""
    <div class="flex items-center justify-between px-4 py-3 border-b border-base-300 shrink-0">
      <h3 class="font-medium text-sm text-base-content">{gettext("Message")}</h3>
      <button
        type="button"
        phx-click="close_preview"
        class="p-1 text-base-content/40 hover:text-base-content transition-colors"
      >
        <.icon name="hero-x-mark" class="w-5 h-5" />
      </button>
    </div>
    <div class="preview-body flex-1 overflow-y-auto p-4 flex flex-col gap-4">
      <div class="flex items-start gap-3">
        <a
          href={~p"/users/#{@message.sender.id}"}
          target="_blank"
          rel="noopener noreferrer"
          class="shrink-0"
        >
          <%= if avatar = chat_avatar(@message.sender) do %>
            <img
              src={avatar}
              alt=""
              class="w-10 h-10 rounded-full object-cover ring-2 ring-base-200"
            />
          <% else %>
            <div class="w-10 h-10 rounded-full bg-primary/10 flex items-center justify-center ring-2 ring-base-200">
              <.icon name="hero-user" class="w-5 h-5 text-primary/50" />
            </div>
          <% end %>
        </a>
        <div class="min-w-0">
          <p class="font-medium text-sm text-base-content">
            {chat_sender_name(@message.sender, @current_user.id)}
          </p>
          <p class="text-xs text-base-content/50">
            {format_message_time(@message.inserted_at)}
          </p>
        </div>
      </div>
      <div class="bg-base-200/50 rounded-2xl p-4">
        <%= cond do %>
          <% @message.is_deleted -> %>
            <p class="text-sm italic text-base-content/60">{gettext("This message was deleted")}</p>
          <% @message.attachment_type == "image" && @message.attachment_path -> %>
            <img
              src={@message.attachment_path}
              alt={gettext("Image")}
              class="max-w-full rounded-lg"
              loading="lazy"
            />
          <% @message.attachment_type == "voice" && @message.attachment_path -> %>
            <audio controls class="w-full">
              <source src={@message.attachment_path} />
            </audio>
          <% @message.attachment_type == "video" && @message.attachment_path -> %>
            <video controls class="max-w-full rounded-lg">
              <source src={@message.attachment_path} type={video_mime_type(@message.attachment_path)} />
              <a href={@message.attachment_path} class="text-primary underline" download>
                {gettext("Download video")}
              </a>
            </video>
          <% @message.ciphertext -> %>
            <p class="text-[15px] leading-snug whitespace-pre-wrap break-words text-base-content">
              [...]
            </p>
          <% true -> %>
            <p class="text-[15px] leading-snug whitespace-pre-wrap break-words text-base-content">
              {render_message_content(
                @message.content,
                @convert_emoticons,
                @current_user,
                @link_preview_tick
              )}
            </p>
        <% end %>
      </div>
    </div>
    """
  end

  defp update_reaction_map(reactions, _message_id, nil, _added?) do
    reactions
  end

  defp update_reaction_map(reactions, message_id, reaction, added?) do
    msg_reactions = Map.get(reactions, message_id, %{})

    r = Map.get(msg_reactions, reaction.emoji, %{count: 0, me?: false})
    count = if added?, do: r.count + 1, else: max(r.count - 1, 0)
    me? = if added?, do: true, else: false

    updated_msg_reactions =
      if count == 0 do
        Map.delete(msg_reactions, reaction.emoji)
      else
        Map.put(msg_reactions, reaction.emoji, %{count: count, me?: me?})
      end

    Map.put(reactions, message_id, updated_msg_reactions)
  end

  defp video_mime_type(path) do
    case Path.extname(path) |> String.downcase() do
      ".mp4" -> "video/mp4"
      ".mov" -> "video/quicktime"
      ".webm" -> "video/webm"
      ".ogv" -> "video/ogg"
      _ -> "video/mp4"
    end
  end

  defp assign_dictionary_state(socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    chat_dictionary = Dictionaries.get_or_create_chat_dictionary(current_user.id, conversation.id)
    main_dictionary = Dictionaries.get_or_create_main_dictionary(current_user.id)

    autocomplete_entries =
      Dictionaries.list_autocomplete_entries(current_user.id, conversation.id)

    categories = Dictionaries.list_categories(current_user.id, conversation.id)
    aliases = Dictionaries.build_user_aliases(current_user.id, conversation)
    current_user_alias = Dictionaries.resolve_alias(current_user.id, conversation, 0)

    socket
    |> assign(:chat_dictionary, chat_dictionary)
    |> assign(:main_dictionary, main_dictionary)
    |> assign(:dictionary_entries_json, serialize_dictionary_entries(autocomplete_entries))
    |> assign(:dictionary_categories, categories)
    |> assign(:user_aliases, aliases)
    |> assign(:user_aliases_json, Jason.encode!(aliases))
    |> assign(:current_user_alias, current_user_alias)
    |> assign(:dictionary_enabled, chat_dictionary.enabled)
    |> assign(:dictionary_open, false)
    |> assign(:dictionary_active_tab, "entries")
    |> assign(:dictionary_editing_entry, nil)
    |> assign(:dictionary_add_from_message, nil)
    |> assign(:dictionary_search, "")
    |> assign(:dictionary_selected_category, nil)
    |> assign(:dictionary_sort, "key_asc")
    |> assign(:dictionary_page, 1)
    |> assign(:dictionary_per_page, 20)
    |> refresh_dictionary_entries()
  end

  defp serialize_dictionary_entries(entries) do
    entries
    |> Enum.map(fn e ->
      %{
        id: e.id,
        key: e.key,
        value: e.value,
        category: e.category,
        match_mode: e.match_mode
      }
    end)
    |> Jason.encode!()
  end

  defp refresh_dictionary_state(socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    autocomplete_entries =
      Dictionaries.list_autocomplete_entries(current_user.id, conversation.id)

    categories = Dictionaries.list_categories(current_user.id, conversation.id)
    aliases = Dictionaries.build_user_aliases(current_user.id, conversation)

    socket
    |> assign(:dictionary_entries_json, serialize_dictionary_entries(autocomplete_entries))
    |> assign(:dictionary_categories, categories)
    |> assign(:user_aliases, aliases)
    |> assign(:user_aliases_json, Jason.encode!(aliases))
    |> refresh_dictionary_entries()
  end

  defp refresh_dictionary_entries(socket) do
    chat_dictionary = socket.assigns.chat_dictionary

    result =
      Dictionaries.list_entries(chat_dictionary.id,
        search: socket.assigns.dictionary_search,
        category: socket.assigns.dictionary_selected_category,
        sort: socket.assigns.dictionary_sort,
        page: socket.assigns.dictionary_page,
        per_page: socket.assigns.dictionary_per_page
      )

    socket
    |> assign(:dictionary_entries, result.entries)
    |> assign(:dictionary_page, result.page)
    |> assign(:dictionary_total_pages, result.total_pages)
    |> assign(:dictionary_total_entries, result.total)
  end

  defp format_changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%\{.*?\}", msg, fn _ ->
        to_string(Keyword.get(opts, String.to_atom(String.slice(msg, 2, -2)), ""))
      end)
    end)
    |> Enum.map(fn {field, errors} -> "#{field}: #{Enum.join(errors, ", ")}" end)
    |> Enum.join("; ")
  end
end
