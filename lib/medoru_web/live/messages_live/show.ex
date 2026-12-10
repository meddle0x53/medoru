defmodule MedoruWeb.MessagesLive.Show do
  @moduledoc """
  LiveView for an individual chat conversation.

  Supports both encrypted conversations (1:1 and group chats) and
  plaintext classroom chats.
  """
  use MedoruWeb, :live_view
  use Gettext, backend: MedoruWeb.Gettext

  require Logger

  alias Medoru.AI.ChatAssistant
  alias Medoru.Chat
  alias Medoru.Content
  alias Medoru.Content.MatureContent
  alias Medoru.Dictionaries
  alias Medoru.Social
  alias Medoru.Encryption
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

  @per_page 15

  @impl true
  def mount(%{"id" => conversation_id}, session, socket) do
    locale = session["locale"] || "en"
    current_user = socket.assigns.current_scope.current_user

    if current_user do
      conversation = Chat.get_conversation(current_user.id, conversation_id)

      if conversation do
        # For classroom chats, filter out participants who left or are deleted
        conversation =
          if conversation.classroom_id do
            active_participants =
              Enum.reject(conversation.participants, fn p ->
                p.has_left || (p.user && p.user.is_deleted)
              end)

            %{conversation | participants: active_participants}
          else
            conversation
          end

        if connected?(socket) do
          Chat.subscribe_to_conversation(conversation_id)
          Chat.mark_read(current_user.id, conversation_id)

          # Mark chat notifications for this conversation as read
          {:ok, _} =
            Medoru.Notifications.mark_chat_notifications_as_read(
              current_user.id,
              conversation_id
            )

          # Broadcast notification count update to dropdown
          unread_count = Medoru.Notifications.count_unread_notifications(current_user.id)

          Phoenix.PubSub.broadcast(
            Medoru.PubSub,
            "notifications:#{current_user.id}",
            {:unread_count_updated, unread_count}
          )

          # Track presence in this conversation and global online status
          Presence.track(self(), "chat_presence:#{conversation_id}", current_user.id, %{
            online_at: System.system_time(:second)
          })

          Presence.track(self(), "user_online:#{current_user.id}", "online", %{
            online_at: System.system_time(:second)
          })

          # Track active viewing for notification suppression
          Presence.track(self(), "chat_active:#{conversation_id}", current_user.id, %{
            joined_at: System.system_time(:second)
          })

          Phoenix.PubSub.subscribe(Medoru.PubSub, "chat_presence:#{conversation_id}")
        end

        online_user_ids = get_online_user_ids(conversation_id)

        other_participants = Chat.get_other_participants(conversation, current_user.id)

        is_blocked =
          if conversation.is_group do
            false
          else
            other = List.first(other_participants)

            other &&
              (Social.blocked_by?(current_user.id, other.user_id) ||
                 Social.blocked_by?(other.user_id, current_user.id))
          end

        # For 1:1 conversations, redirect if blocked in either direction
        if is_blocked do
          {:ok,
           socket
           |> put_flash(:error, gettext("Conversation not found."))
           |> push_navigate(to: ~p"/messages")}
        else
          # Get participant public keys for conversation key creation.
          # get_public_keys/1 now returns %{user_id => [keys]} (multi-device support).
          participant_ids = Enum.map(conversation.participants, & &1.user_id)
          public_keys = Encryption.get_public_keys(participant_ids)

          # Backward-compat: single most-recent key per user (old clients)
          participant_public_keys =
            Map.new(public_keys, fn {uid, keys} ->
              most_recent = List.first(keys)
              {to_string(uid), Base.encode64(most_recent.public_key_spki)}
            end)

          # Multi-key format: all active keys per user (new clients)
          participant_public_keys_v2 =
            Map.new(public_keys, fn {uid, keys} ->
              {to_string(uid), Enum.map(keys, &Base.encode64(&1.public_key_spki))}
            end)

          missing_keys = Enum.reject(participant_ids, &Map.has_key?(public_keys, &1))

          # Get current user's encrypted conversation keys (multi-device support).
          conversation_keys = Chat.get_conversation_keys(conversation_id, current_user.id)

          # Backward-compat: single string for old clients
          encrypted_key =
            case conversation_keys do
              [first | _] -> Base.encode64(first.encrypted_key)
              _ -> nil
            end

          # Multi-key format: array with fingerprints for new clients
          encrypted_keys_v2 =
            Enum.map(conversation_keys, fn ck ->
              %{
                fingerprint: ck.key_fingerprint || "legacy",
                key: Base.encode64(ck.encrypted_key)
              }
            end)

          # key_mismatch is detected client-side for accuracy.
          key_mismatch = false
          last_registered_key = nil

          # Chat keyboard shortcut preference
          chat_enter_sends =
            current_user.profile && current_user.profile.chat_enter_sends != false

          convert_emoticons =
            current_user.profile && current_user.profile.convert_emoticons != false

          # If this user has no conversation key but others do, request re-encryption.
          if connected?(socket) && conversation_keys == [] && missing_keys == [] do
            other_keys = Chat.list_conversation_keys(conversation_id)

            if other_keys != [] do
              Chat.broadcast_key_reencryption_request(conversation.id, current_user.id)
            end
          end

          messages = Chat.list_messages(conversation_id, limit: @per_page)

          # For classroom chats, filter out messages from deleted or removed users
          messages =
            if conversation.classroom_id do
              Enum.filter(messages, &Chat.sender_visible_in_classroom?(&1, conversation))
            else
              messages
            end

          has_more = length(messages) == @per_page

          message_ids = Enum.map(messages, & &1.id)
          message_reactions = Chat.list_reactions_for_messages(message_ids, current_user.id)

          page_title =
            if conversation.is_group do
              conversation.title || gettext("Group Chat")
            else
              other = List.first(other_participants)
              gettext("Chat with %{name}", name: participant_name(other, current_user.id))
            end

          socket =
            socket
            |> assign(:locale, locale)
            |> assign(:conversation, conversation)
            |> assign(:other_participants, other_participants)
            |> assign(:participant_public_keys, participant_public_keys)
            |> assign(:participant_public_keys_v2, participant_public_keys_v2)
            |> assign(:encrypted_key, encrypted_key)
            |> assign(:encrypted_keys_v2, encrypted_keys_v2)
            |> assign(:messages, messages)
            |> assign(:has_more_messages, has_more)
            |> assign(:message_offset, 0)
            |> assign(:message_reactions, message_reactions)
            |> assign(:reply_to, nil)
            |> assign(:preview_message, nil)
            |> assign(:editing_message, nil)
            |> assign(:reaction_picker_message_id, nil)
            |> assign(:page_title, page_title)
            |> assign(:typing_users, [])
            |> assign(:is_blocked, is_blocked)
            |> assign(:missing_keys, missing_keys)
            |> assign(:key_mismatch, key_mismatch)
            |> assign(:last_registered_key, last_registered_key)
            |> assign(:chat_enter_sends, chat_enter_sends)
            |> assign(:convert_emoticons, convert_emoticons)
            |> assign(:online_user_ids, online_user_ids)
            |> assign(:link_preview_tick, nil)
            |> assign(:media_folder_open, false)
            |> assign(:media_filter, "all")
            |> assign(:media_items, [])
            |> assign(:media_has_more, false)
            |> assign(:media_offset, 0)
            |> assign(:media_loading, false)
            |> assign_dictionary_state(current_user, conversation)
            |> reset_ai_modal()
            |> push_event("scroll_to_bottom", %{})

          socket =
            if connected?(socket) do
              LinkPreviewSubscribers.subscribe_for_texts(socket, Enum.map(messages, & &1.content))
            else
              socket
            end

          {:ok, socket}
        end
      else
        {:ok, push_navigate(socket, to: ~p"/messages")}
      end
    else
      {:ok, push_navigate(socket, to: ~p"/")}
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
    trimmed = socket.assigns.ai_response && String.trim(socket.assigns.ai_response)

    if is_nil(trimmed) or trimmed == "" do
      {:noreply, socket}
    else
      # Encrypted chats: send via the encrypted message event with ciphertext/iv.
      # The client encrypts and sends the message because the server cannot
      # decrypt E2E messages.
      {:noreply,
       socket
       |> reset_ai_modal()
       |> push_event("send_encrypted_ai_message", %{content: trimmed})}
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

  @impl true
  def handle_event("send_encrypted_message", %{"ciphertext" => ct, "iv" => iv} = params, socket) do
    if socket.assigns.is_blocked || socket.assigns.missing_keys != [] do
      {:noreply, socket}
    else
      current_user = socket.assigns.current_scope.current_user
      conversation = socket.assigns.conversation
      reply_to = socket.assigns.reply_to
      reply_to_id = params["reply_to_message_id"] || (reply_to && reply_to.id)

      opts = if reply_to_id, do: [reply_to_message_id: reply_to_id], else: []

      case Chat.store_message(conversation.id, current_user.id, ct, iv, opts) do
        {:ok, _message} ->
          {:noreply,
           socket
           |> assign(:reply_to, nil)
           |> assign(:preview_message, nil)}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to send message."))}
      end
    end
  end

  @impl true
  def handle_event("register_public_key", %{"public_key" => public_key_b64}, socket) do
    current_user = socket.assigns.current_scope.current_user
    public_key_spki = Base.decode64!(public_key_b64)

    Encryption.store_public_key(current_user.id, public_key_spki)

    conversation = socket.assigns.conversation

    # Update missing_keys since this user now has a registered key
    missing_keys = Enum.reject(socket.assigns.missing_keys, &(&1 == current_user.id))

    # If this user was previously missing from the conversation key,
    # ask other online participants to re-encrypt for them.
    if connected?(socket) do
      Chat.broadcast_key_reencryption_request(conversation.id, current_user.id)

      # Notify other participants that this user now has a key so they can update UI
      Phoenix.PubSub.broadcast(
        Medoru.PubSub,
        "chat:#{conversation.id}",
        {:participant_key_registered, current_user.id}
      )
    end

    {:noreply,
     socket
     |> assign(:missing_keys, missing_keys)
     |> assign(:last_registered_key, public_key_b64)}
  end

  @impl true
  def handle_event("report_key_mismatch", _params, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    require Logger
    Logger.debug("[ChatRekey] Client reported key mismatch for user #{current_user.id}")

    # Immediately broadcast a re-encryption request to any online participants.
    # The client will also retry periodically until someone responds.
    if connected?(socket) do
      preferred_key = socket.assigns.last_registered_key
      Chat.broadcast_key_reencryption_request(conversation.id, current_user.id, preferred_key)
    end

    socket = assign(socket, :key_mismatch, true)

    # Check if anyone else is actually online to provide the key
    other_online =
      Presence.list("chat_presence:#{conversation.id}")
      |> Enum.reject(fn {uid, _} -> uid == current_user.id end)

    socket =
      if other_online == [] do
        put_flash(
          socket,
          :info,
          gettext(
            "No one else is online right now. We'll keep trying when someone comes online, or you can reset encryption below."
          )
        )
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("acknowledge_conversation_key", _params, socket) do
    {:noreply, assign(socket, :key_mismatch, false)}
  end

  @impl true
  def handle_event("send_chat_invitation", _params, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation
    missing_keys = socket.assigns.missing_keys

    sender_name =
      (current_user.profile && current_user.profile.display_name) ||
        current_user.name || gettext("Someone")

    for user_id <- missing_keys do
      Notifications.notify_chat_invitation(user_id, sender_name, conversation.id)

      Notifications.send_push_notification(
        user_id,
        "💬 #{sender_name} wants to chat",
        "Tap to open the conversation and set up encryption.",
        %{conversation_id: conversation.id}
      )
    end

    {:noreply,
     socket
     |> assign(:invitation_sent, true)
     |> put_flash(
       :info,
       gettext("Invitation sent. You'll be able to chat once they set up encryption.")
     )}
  end

  @impl true
  def handle_event("set_typing", %{"typing" => is_typing}, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation_id = socket.assigns.conversation.id
    Chat.set_typing(current_user.id, conversation_id, is_typing)
    {:noreply, socket}
  end

  @impl true
  def handle_event("send_message", %{"content" => content}, socket) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user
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
        case Chat.store_plaintext_message(conversation.id, current_user.id, trimmed) do
          {:ok, _message} ->
            {:noreply, assign(socket, :preview_message, nil)}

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
  def handle_event("ensure_conversation_key", _params, socket) do
    conversation_id = socket.assigns.conversation.id
    current_user_id = socket.assigns.current_scope.current_user.id

    existing_keys = Chat.get_conversation_keys(conversation_id, current_user_id)

    if existing_keys != [] do
      # Backward-compat: send single string
      encrypted_key = Base.encode64(hd(existing_keys).encrypted_key)

      # Multi-key: send array with fingerprints
      encrypted_keys_v2 =
        Enum.map(existing_keys, fn ck ->
          %{
            fingerprint: ck.key_fingerprint || "legacy",
            key: Base.encode64(ck.encrypted_key)
          }
        end)

      {:noreply,
       push_event(socket, "conversation_key", %{
         encrypted_key: encrypted_key,
         encrypted_keys_v2: encrypted_keys_v2
       })}
    else
      other_keys = Chat.list_conversation_keys(conversation_id)

      cond do
        other_keys != [] ->
          # A shared key exists for other participants but not yet for this user.
          # Re-encryption is in progress (triggered by register_public_key or mount).
          # The client will receive the key via the conversation_key event shortly.
          {:noreply, socket}

        socket.assigns.missing_keys != [] ->
          {:noreply,
           push_event(socket, "encryption_error", %{
             message: gettext("Some participants haven't set up encryption yet.")
           })}

        true ->
          # No keys exist at all — this user is the first to create the shared key.
          # Send both formats so old and new clients can both create keys.
          {:noreply,
           push_event(socket, "create_conversation_key", %{
             participant_public_keys: socket.assigns.participant_public_keys,
             participant_public_keys_v2: socket.assigns.participant_public_keys_v2
           })}
      end
    end
  end

  @impl true
  def handle_event("store_conversation_keys", %{"encrypted_keys" => encrypted_keys}, socket) do
    conversation_id = socket.assigns.conversation.id
    current_user_id = socket.assigns.current_scope.current_user.id

    # Only store if no keys exist yet (first sender wins)
    existing = Chat.list_conversation_keys(conversation_id)

    if existing == [] do
      for {user_id, entries} <- encrypted_keys do
        cond do
          is_list(entries) and entries != [] and is_map(hd(entries)) ->
            # New multi-key format: [%{"fingerprint" => fp, "encrypted_key" => b64}, ...]
            for %{"fingerprint" => fp, "encrypted_key" => key_b64} <- entries do
              Chat.store_conversation_key(conversation_id, user_id, key_b64, fp)
            end

          is_binary(entries) ->
            # Legacy single-key format: "base64_key"
            Chat.store_conversation_key(conversation_id, user_id, entries)

          true ->
            :ok
        end
      end
    end

    # Reply with current user's key in both formats
    keys = Chat.get_conversation_keys(conversation_id, current_user_id)

    if keys != [] do
      encrypted_key = Base.encode64(hd(keys).encrypted_key)

      encrypted_keys_v2 =
        Enum.map(keys, fn ck ->
          %{
            fingerprint: ck.key_fingerprint || "legacy",
            key: Base.encode64(ck.encrypted_key)
          }
        end)

      {:noreply,
       push_event(socket, "conversation_key", %{
         encrypted_key: encrypted_key,
         encrypted_keys_v2: encrypted_keys_v2
       })}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("send_plaintext_message", %{"content" => content}, socket) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user
    trimmed = String.trim(content)

    if trimmed != "" do
      reply_to = socket.assigns.reply_to
      opts = if reply_to, do: [reply_to_message_id: reply_to.id], else: []

      case Chat.store_plaintext_message(conversation.id, current_user.id, trimmed, opts) do
        {:ok, _message} ->
          {:noreply,
           socket
           |> assign(:reply_to, nil)
           |> assign(:preview_message, nil)}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, gettext("Failed to send message."))}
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

    # Determine extension from mime type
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
        %{"image_base64" => img_b64, "mime_type" => mime_type} = params,
        socket
      ) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user
    reply_to = socket.assigns.reply_to

    # Validate MIME type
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

        # 5MB limit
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

          result =
            if conversation.classroom_id do
              Chat.store_plaintext_message(conversation.id, current_user.id, "📷 Image", opts)
            else
              ct = params["ciphertext"]
              iv = params["iv"]
              Chat.store_message(conversation.id, current_user.id, ct, iv, opts)
            end

          case result do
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

    result =
      if conversation.classroom_id do
        Chat.store_plaintext_message(conversation.id, current_user.id, content, opts)
      else
        ct = params["ciphertext"]
        iv = params["iv"]
        Chat.store_message(conversation.id, current_user.id, ct, iv, opts)
      end

    case result do
      {:ok, _message} ->
        {:noreply,
         socket
         |> assign(:reply_to, nil)
         |> assign(:preview_message, nil)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to send file."))}
    end
  end

  @impl true
  def handle_event("load_more_messages", _params, socket) do
    conversation = socket.assigns.conversation
    current_offset = socket.assigns.message_offset
    current_user = socket.assigns.current_scope.current_user

    new_offset = current_offset + @per_page
    older_messages = Chat.list_messages(conversation.id, limit: @per_page, offset: new_offset)

    # For classroom chats, filter out messages from deleted or removed users
    older_messages =
      if conversation.classroom_id do
        Enum.filter(older_messages, &Chat.sender_visible_in_classroom?(&1, conversation))
      else
        older_messages
      end

    has_more = length(older_messages) == @per_page

    older_ids = Enum.map(older_messages, & &1.id)
    older_reactions = Chat.list_reactions_for_messages(older_ids, current_user.id)

    # Prepend older messages so the list stays in chronological order
    # (oldest first, newest last). list_messages returns each batch in
    # oldest-to-newest order, so older_messages belongs before messages.
    all_messages = older_messages ++ socket.assigns.messages

    socket =
      socket
      |> assign(:messages, all_messages)
      |> assign(:has_more_messages, has_more)
      |> assign(:message_offset, new_offset)
      |> assign(:message_reactions, Map.merge(socket.assigns.message_reactions, older_reactions))

    socket =
      LinkPreviewSubscribers.subscribe_for_texts(socket, Enum.map(all_messages, & &1.content))

    {:noreply, socket}
  end

  @impl true
  def handle_event("cancel_reply", _params, socket) do
    {:noreply, socket |> assign(:reply_to, nil) |> assign(:reaction_picker_message_id, nil)}
  end

  @impl true
  def handle_event("set_reply", %{"id" => message_id}, socket) do
    message = Enum.find(socket.assigns.messages, &(&1.id == message_id))
    {:noreply, assign(socket, :reply_to, message)}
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
        # Broadcast removal first (if replacing) — exclude self to avoid double-count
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

        # Broadcast addition (if adding) — exclude self to avoid double-count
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

        # Optimistic local update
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
  def handle_event("preview_message", %{"id" => message_id}, socket) do
    message = Enum.find(socket.assigns.messages, &(&1.id == message_id))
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
  def handle_event("delete_message", %{"id" => message_id}, socket) do
    current_user = socket.assigns.current_scope.current_user

    case Chat.delete_message(message_id, current_user.id) do
      {:ok, _} ->
        {:noreply, socket}

      {:error, :unauthorized} ->
        {:noreply, put_flash(socket, :error, gettext("You can only delete your own messages."))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed to delete message."))}
    end
  end

  @impl true
  def handle_event("archive_conversation", _params, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    Chat.archive_conversation(conversation.id, current_user.id)

    {:noreply, push_navigate(socket, to: ~p"/messages")}
  end

  @impl true
  def handle_event("leave_conversation", _params, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    if conversation.is_group do
      Chat.leave_conversation(conversation.id, current_user.id)
      {:noreply, push_navigate(socket, to: ~p"/messages")}
    else
      {:noreply, put_flash(socket, :error, gettext("You can only leave group conversations."))}
    end
  end

  @impl true
  def handle_event("start_edit", %{"id" => message_id}, socket) do
    message = Enum.find(socket.assigns.messages, &(&1.id == message_id))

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
      socket.assigns.messages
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
  def handle_event(
        "edit_message",
        %{"ciphertext" => ct, "iv" => iv, "message_id" => message_id},
        socket
      ) do
    current_user = socket.assigns.current_scope.current_user

    case Chat.edit_message(message_id, current_user.id, %{
           "ciphertext" => Base.decode64!(ct),
           "iv" => Base.decode64!(iv)
         }) do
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
  def handle_event("request_key_reencryption", _params, socket) do
    conversation = socket.assigns.conversation
    current_user = socket.assigns.current_scope.current_user

    Chat.broadcast_key_reencryption_request(conversation.id, current_user.id)

    {:noreply, socket}
  end

  @impl true
  def handle_event("reset_conversation_keys", _params, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    require Logger

    Logger.info(
      "[ChatRekey] User #{current_user.id} reset conversation keys for #{conversation.id}"
    )

    Chat.delete_conversation_keys(conversation.id)
    Chat.broadcast_encryption_reset(conversation.id)

    {:noreply,
     socket
     |> assign(:key_mismatch, false)
     |> assign(:encrypted_key, nil)
     |> put_flash(
       :warning,
       gettext(
         "Encryption has been reset. Old messages cannot be decrypted, but you can now send new messages."
       )
     )
     |> push_event("encryption_reset", %{})}
  end

  @impl true
  def handle_event("submit_re_encrypted_key", params, socket) do
    conversation = socket.assigns.conversation
    target_id = params["target_user_id"]
    require Logger

    Logger.debug(
      "[ChatRekey] Received submit_re_encrypted_key from user #{socket.assigns.current_scope.current_user.id} for target #{target_id}"
    )

    # Handle both legacy single-key and new multi-key formats
    stored =
      cond do
        encrypted_keys = params["encrypted_keys"] ->
          # New multi-key format: [%{"fingerprint" => fp, "encrypted_key" => b64}, ...]
          for %{"fingerprint" => fp, "encrypted_key" => key_b64} <- encrypted_keys do
            Chat.upsert_conversation_key(conversation.id, target_id, key_b64, fp)
          end

        key_b64 = params["encrypted_key"] ->
          # Legacy single-key format
          [Chat.upsert_conversation_key(conversation.id, target_id, key_b64)]

        true ->
          []
      end

    if Enum.any?(stored, &match?({:ok, _}, &1)) do
      Logger.debug(
        "[ChatRekey] Stored re-encrypted key(s), broadcasting to conversation #{conversation.id}"
      )

      # Broadcast ALL keys for the target user so every device gets its copy
      target_keys = Chat.get_conversation_keys(conversation.id, target_id)

      encrypted_keys_v2 =
        Enum.map(target_keys, fn ck ->
          %{
            fingerprint: ck.key_fingerprint || "legacy",
            key: Base.encode64(ck.encrypted_key)
          }
        end)

      encrypted_key =
        case target_keys do
          [first | _] -> Base.encode64(first.encrypted_key)
          _ -> nil
        end

      Phoenix.PubSub.broadcast(
        Medoru.PubSub,
        "chat:#{conversation.id}",
        {:reencrypted_key, target_id, encrypted_key, encrypted_keys_v2}
      )

      {:noreply, socket}
    else
      Logger.warning("[ChatRekey] Failed to store re-encrypted key(s)")
      {:noreply, put_flash(socket, :error, gettext("Failed to store re-encrypted key."))}
    end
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
  def handle_info({:participant_key_registered, user_id}, socket) do
    missing_keys = Enum.reject(socket.assigns.missing_keys, &(&1 == user_id))

    # Refresh public keys for this user in case they added a new device key
    refreshed_keys = Encryption.get_public_keys_for_user(user_id)

    participant_public_keys =
      Map.update(socket.assigns.participant_public_keys, to_string(user_id), nil, fn _ ->
        case refreshed_keys do
          [first | _] -> Base.encode64(first.public_key_spki)
          _ -> nil
        end
      end)

    participant_public_keys_v2 =
      Map.update(socket.assigns.participant_public_keys_v2, to_string(user_id), [], fn _ ->
        Enum.map(refreshed_keys, &Base.encode64(&1.public_key_spki))
      end)

    {:noreply,
     socket
     |> assign(:missing_keys, missing_keys)
     |> assign(:participant_public_keys, participant_public_keys)
     |> assign(:participant_public_keys_v2, participant_public_keys_v2)}
  end

  @impl true
  def handle_info({:request_key_reencryption, target_user_id, preferred_key_b64}, socket) do
    current_user = socket.assigns.current_scope.current_user

    # Ask ALL online participants (including the target user's other devices)
    # to re-encrypt. The client-side ChatCrypto hook will silently bail out
    # if it doesn't have the conversation key cached, so this is safe.
    # This enables same-user multi-device recovery: Device 1 can re-encrypt
    # for Device 2 when both are online.
    target_keys = Encryption.get_public_keys_for_user(target_user_id)

    if target_keys != [] do
      require Logger

      Logger.debug(
        "[ChatRekey] Pushing re_encrypt_for_user to user #{current_user.id} for target #{target_user_id}"
      )

      public_keys = Enum.map(target_keys, &Base.encode64(&1.public_key_spki))

      # Backward compat: old clients only re-encrypt for one key.
      # Use the preferred key (the one the target client just registered)
      # instead of blindly picking the most recent key, which might belong
      # to a different device.
      backward_compat_key =
        if preferred_key_b64 && preferred_key_b64 in public_keys do
          preferred_key_b64
        else
          List.first(public_keys)
        end

      {:noreply,
       push_event(socket, "re_encrypt_for_user", %{
         target_user_id: target_user_id,
         public_keys: public_keys,
         public_key: backward_compat_key
       })}
    else
      require Logger
      Logger.warning("[ChatRekey] No active public key found for target user #{target_user_id}")
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info(
        {:reencrypted_key, target_user_id, encrypted_key_b64, encrypted_keys_v2},
        socket
      ) do
    current_user = socket.assigns.current_scope.current_user

    # Only the target user should process this
    if current_user.id == target_user_id do
      # Do NOT set key_mismatch = false here — the banner would hide before
      # the client confirms it can actually decrypt. The client sends
      # "acknowledge_conversation_key" after successful decryption.
      #
      # Send both formats: old clients use encrypted_key string,
      # new clients use encrypted_keys_v2 array.
      {:noreply,
       push_event(socket, "conversation_key", %{
         encrypted_key: encrypted_key_b64,
         encrypted_keys_v2: encrypted_keys_v2
       })}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:encryption_reset, _conversation_id}, socket) do
    {:noreply, push_event(socket, "encryption_reset", %{})}
  end

  @impl true
  def handle_info({:link_preview_ready, preview}, socket) do
    Logger.debug(
      "MessagesLive.Show: received :link_preview_ready for preview #{preview.id} (status: #{preview.status})"
    )

    {:noreply, LinkPreviewSubscribers.handle_preview_ready(socket)}
  end

  @impl true
  def handle_info({:new_message, message}, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation = socket.assigns.conversation

    if connected?(socket) do
      Chat.mark_read(current_user.id, message.conversation_id)

      # Safety net: clear any chat notifications that may have been created
      # due to a race condition while the user is actively in the chat.
      {:ok, _} =
        Notifications.mark_chat_notifications_as_read(
          current_user.id,
          message.conversation_id
        )
    end

    message = Medoru.Repo.preload(message, [:sender, :reply_to_message])

    # For classroom chats, skip messages from deleted or removed users
    if is_nil(conversation.classroom_id) ||
         Chat.sender_visible_in_classroom?(message, conversation) do
      messages = socket.assigns.messages ++ [message]

      socket =
        socket
        |> assign(:messages, messages)
        |> then(fn s ->
          if message.sender_id == current_user.id do
            push_event(s, "scroll_to_bottom", %{})
          else
            s
          end
        end)

      socket =
        LinkPreviewSubscribers.subscribe_for_texts(socket, Enum.map(messages, & &1.content))

      # Only decrypt if this is an encrypted message (not a classroom chat)
      socket =
        if is_nil(conversation.classroom_id) && message.ciphertext do
          push_event(socket, "decrypt_message", %{
            id: message.id,
            ciphertext: Base.encode64(message.ciphertext),
            iv: Base.encode64(message.iv)
          })
        else
          socket
        end

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:conversation_updated, _conversation}, socket) do
    current_user = socket.assigns.current_scope.current_user
    conversation_id = socket.assigns.conversation.id

    conversation = Chat.get_conversation(current_user.id, conversation_id)

    if conversation do
      {:noreply, assign(socket, :conversation, conversation)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:message_deleted, message_id}, socket) do
    messages =
      Enum.map(socket.assigns.messages, fn msg ->
        if msg.id == message_id do
          %{msg | is_deleted: true}
        else
          msg
        end
      end)

    {:noreply, assign(socket, :messages, messages)}
  end

  @impl true
  def handle_info({:message_edited, message}, socket) do
    message = Medoru.Repo.preload(message, [:sender, :reply_to_message])

    messages =
      Enum.map(socket.assigns.messages, fn msg ->
        if msg.id == message.id do
          message
        else
          msg
        end
      end)

    socket =
      socket
      |> assign(:messages, messages)
      |> push_event("decrypt_message", %{
        id: message.id,
        ciphertext: Base.encode64(message.ciphertext),
        iv: Base.encode64(message.iv)
      })

    {:noreply, socket}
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
          [user_id | socket.assigns.typing_users] |> Enum.uniq()
        else
          Enum.reject(socket.assigns.typing_users, &(&1 == user_id))
        end
      else
        socket.assigns.typing_users
      end

    {:noreply, assign(socket, :typing_users, typing_users)}
  end

  @impl true
  def handle_info({:read_receipt, user_id, read_at}, socket) do
    conversation = socket.assigns.conversation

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
  end

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    online_user_ids = get_online_user_ids(socket.assigns.conversation.id)
    {:noreply, assign(socket, :online_user_ids, online_user_ids)}
  end

  # Presence helpers
  defp get_online_user_ids(conversation_id) do
    Presence.list("chat_presence:#{conversation_id}")
    |> Enum.map(fn {user_id, _} -> user_id end)
  end

  def user_online?(user_id, online_user_ids) do
    user_id in online_user_ids
  end

  defp begin_edit(socket, message) do
    socket
    |> assign(:editing_message, message)
    |> push_event("start_edit", %{
      message_id: message.id,
      ciphertext: Base.encode64(message.ciphertext),
      iv: Base.encode64(message.iv)
    })
  end

  def can_edit_message?(message, current_user_id) do
    Chat.can_edit_message?(message, current_user_id)
  end

  def can_delete_message?(message, current_user_id) do
    Chat.can_delete_message?(message, current_user_id)
  end

  def can_explain_message?(message) do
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
    message = Enum.find(socket.assigns.messages, &(&1.id == message_id))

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

  @doc """
  Checks if a message consists only of emojis (for large rendering without bubble).
  """
  def emoji_only?(nil), do: false

  def emoji_only?(text) do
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

  @doc """
  Renders message content, replacing `:medoru:` with the favicon image.
  """
  def render_message_content(text, convert_emoticons, viewer \\ nil, link_preview_tick \\ nil)
  def render_message_content(nil, _convert, _viewer, _link_preview_tick), do: ""

  def render_message_content(text, convert_emoticons, viewer, link_preview_tick) do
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
                  [Phoenix.HTML.html_escape(word_text)]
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

  @doc """
  Formats audio duration as M:SS.
  """
  def format_audio_duration(nil), do: "0:00"

  def format_audio_duration(seconds) when seconds < 60,
    do: "0:#{String.pad_leading("#{seconds}", 2, "0")}"

  def format_audio_duration(seconds) do
    m = div(seconds, 60)
    s = rem(seconds, 60)
    "#{m}:#{String.pad_leading("#{s}", 2, "0")}"
  end

  @doc """
  Checks if a message sent by the current user has been read by other participants.
  """
  def message_read_by_others?(message, conversation, current_user_id) do
    other_participants = Enum.reject(conversation.participants, &(&1.user_id == current_user_id))

    Enum.any?(other_participants, fn participant ->
      participant.last_read_at &&
        DateTime.compare(participant.last_read_at, message.inserted_at) != :lt
    end)
  end

  # Helpers
  def participant_name(participant, viewer_id) do
    user = participant && participant.user

    if user do
      Social.display_name_for_viewer(user, viewer_id)
    else
      gettext("Unknown")
    end
  end

  def participant_avatar(participant) do
    user = participant && participant.user

    if user do
      (user.profile && user.profile.avatar) || user.avatar_url
    end
  end

  def message_ciphertext_b64(%{ciphertext: nil}), do: ""

  def message_ciphertext_b64(message) do
    Base.encode64(message.ciphertext)
  end

  def message_iv_b64(%{iv: nil}), do: ""
  def message_iv_b64(message), do: Base.encode64(message.iv)

  def format_message_time(%DateTime{} = dt) do
    Calendar.strftime(dt, "%H:%M")
  end

  def format_message_date(%DateTime{} = dt) do
    Calendar.strftime(dt, "%B %d, %Y")
  end

  def same_day?(%DateTime{} = a, %DateTime{} = b) do
    DateTime.to_date(a) == DateTime.to_date(b)
  end

  def show_date_separator?(messages, index) do
    if index == 0 do
      true
    else
      current = Enum.at(messages, index)
      prev = Enum.at(messages, index - 1)

      current && prev && not same_day?(current.inserted_at, prev.inserted_at)
    end
  end

  attr :message, :map, required: true
  attr :current_user_id, :string, required: true
  attr :current_user, :map, required: true
  attr :conversation, :map, required: true
  attr :link_preview_tick, :any, required: true

  def message_preview_panel(assigns) do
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
        <% sender_avatar =
          (@message.sender.profile && @message.sender.profile.avatar) || @message.sender.avatar_url %>
        <a
          href={~p"/users/#{@message.sender.id}"}
          target="_blank"
          rel="noopener noreferrer"
          class="shrink-0"
        >
          <%= if sender_avatar do %>
            <img
              src={sender_avatar}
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
            {sender_name(@message, @current_user_id)}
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
            <p
              id={"preview-content-#{@message.id}"}
              class="text-[15px] leading-snug whitespace-pre-wrap break-words text-base-content"
              phx-update="ignore"
              data-msg-id={@message.id}
              data-encrypted="true"
              data-ciphertext={message_ciphertext_b64(@message)}
              data-iv={message_iv_b64(@message)}
            >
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

  def sender_name(message, current_user_id) do
    if message.sender_id == current_user_id do
      gettext("You")
    else
      participant_name(%{user: message.sender}, current_user_id)
    end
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

  defp assign_dictionary_state(socket, current_user, conversation) do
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
end
